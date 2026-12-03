import Foundation
import SQLite3
import ZIPFoundation
import libzstd

struct SQLiteRow {
    fileprivate let statement: OpaquePointer

    func integer(_ index: Int32) -> Int { Int(sqlite3_column_int64(statement, index)) }

    func text(_ index: Int32) -> String {
        String(decoding: bytes(index), as: UTF8.self)
    }

    func bytes(_ index: Int32) -> Data {
        guard let pointer = sqlite3_column_blob(statement, index) else { return Data() }
        return Data(bytes: pointer, count: Int(sqlite3_column_bytes(statement, index)))
    }
}

final class AnkiDatabase {
    private let handle: OpaquePointer

    init(_ url: URL) throws {
        var database: OpaquePointer?
        let uri = url.resolvingSymlinksInPath().absoluteString + "?immutable=1"
        let result = sqlite3_open_v2(uri, &database, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil)
        guard result == SQLITE_OK, let database else {
            sqlite3_close(database)
            throw LibraryError("The Anki database couldn't be opened.")
        }
        handle = database
        do {
            let collation = sqlite3_create_collation_v2(database, "unicase", SQLITE_UTF8, nil, { _, leftCount, left, rightCount, right in
                guard let left, let right else { return 0 }
                let a = String(decoding: UnsafeRawBufferPointer(start: left, count: Int(leftCount)), as: UTF8.self)
                let b = String(decoding: UnsafeRawBufferPointer(start: right, count: Int(rightCount)), as: UTF8.self)
                return Int32(a.compare(b, options: [.caseInsensitive]).rawValue)
            }, nil)
            guard collation == SQLITE_OK else {
                throw LibraryError("The Anki field names couldn't be read.")
            }
            try query("PRAGMA trusted_schema = OFF") { _ in }
        } catch {
            sqlite3_close(database)
            throw error
        }
    }

    deinit { sqlite3_close(handle) }

    func query(_ sql: String, _ read: (SQLiteRow) throws -> Void) throws {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            sqlite3_finalize(statement)
            throw LibraryError("The Anki database format wasn't recognized.")
        }
        defer { sqlite3_finalize(statement) }

        var status = sqlite3_step(statement)
        while status == SQLITE_ROW {
            try Task.checkCancellation()
            try read(SQLiteRow(statement: statement))
            status = sqlite3_step(statement)
        }
        guard status == SQLITE_DONE else {
            throw LibraryError("The Anki database is incomplete or damaged.")
        }
    }
}

struct ProtoField {
    let number: Int
    var integer: UInt64 = 0
    var data: Data = Data()
}

enum AnkiBinary {
    static func fields(_ data: Data) throws -> [ProtoField] {
        let bytes = Array(data)
        var index = 0
        var result: [ProtoField] = []

        func varint() throws -> UInt64 {
            var value: UInt64 = 0
            for shift in stride(from: 0, through: 63, by: 7) {
                guard index < bytes.count else { throw invalid }
                let byte = bytes[index]
                index += 1
                guard shift < 63 || byte <= 1 else { throw invalid }
                value |= UInt64(byte & 0x7f) << shift
                if byte & 0x80 == 0 { return value }
            }
            throw invalid
        }

        func consume(_ count: Int) throws -> Range<Int> {
            guard count <= bytes.count - index else { throw invalid }
            let range = index..<(index + count)
            index += count
            return range
        }

        while index < bytes.count {
            let header = try varint()
            guard header >> 3 > 0, header >> 3 <= 536_870_911 else { throw invalid }
            var field = ProtoField(number: Int(header >> 3))
            switch header & 7 {
            case 0: field.integer = try varint()
            case 1: _ = try consume(8)
            case 2:
                let length = try varint()
                guard length <= UInt64(bytes.count - index) else { throw invalid }
                field.data = Data(bytes[try consume(Int(length))])
            case 5: _ = try consume(4)
            default: throw invalid
            }
            result.append(field)
        }
        return result
    }

    static func read(_ entry: Entry, from zip: Archive, limit: Int) throws -> Data {
        guard entry.type == .file, entry.uncompressedSize <= UInt64(limit) else {
            throw LibraryError("A file inside the package exceeds the size limit.")
        }
        var result = Data()
        _ = try zip.extract(entry) { chunk in
            try Task.checkCancellation()
            guard chunk.count <= limit - result.count else {
                throw LibraryError("A file inside the package exceeds the size limit.")
            }
            result.append(chunk)
        }
        return result
    }

    static func decompress(_ data: Data, limit: Int) throws -> Data {
        var result = Data()
        try decompress(data, limit: limit) { result.append($0) }
        return result
    }

    static func decompress(_ data: Data, limit: Int, consume: (Data) throws -> Void) throws {
        guard let stream = ZSTD_createDCtx() else { throw invalid }
        defer { ZSTD_freeDCtx(stream) }
        guard ZSTD_isError(ZSTD_DCtx_setParameter(stream, ZSTD_d_windowLogMax, 27)) == 0 else {
            throw invalid
        }
        var output = [UInt8](repeating: 0, count: Int(ZSTD_DStreamOutSize()))
        var written = 0
        try data.withUnsafeBytes { raw in
            var input = ZSTD_inBuffer(src: raw.baseAddress, size: raw.count, pos: 0)
            while true {
                try Task.checkCancellation()
                let before = input.pos
                var produced = 0
                let code = output.withUnsafeMutableBytes { buffer in
                    var chunk = ZSTD_outBuffer(dst: buffer.baseAddress, size: buffer.count, pos: 0)
                    let code = ZSTD_decompressStream(stream, &chunk, &input)
                    produced = chunk.pos
                    return code
                }
                guard ZSTD_isError(code) == 0, produced <= limit - written else { throw invalid }
                if produced > 0 {
                    try consume(Data(output.prefix(produced)))
                    written += produced
                }
                if input.pos == input.size, code == 0 { return }
                guard input.pos != before || produced > 0 else { throw invalid }
            }
        }
    }

    private static let invalid = LibraryError("The package contains invalid compressed data or metadata.")
}
