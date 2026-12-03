import CryptoKit
import Foundation
import SwiftData
import ZIPFoundation

public struct MediaStorage: Sendable {
    let directory: URL

    public init(directory: URL) throws {
        self.directory = directory
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    public static func key(for data: Data, name: String) -> String {
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let ext = (name as NSString).pathExtension.lowercased()
        let valid = ext.range(of: #"^[a-z0-9]{1,12}$"#, options: .regularExpression) != nil
        return valid ? "\(hash).\(ext)" : hash
    }

    public func url(for part: CardPart) -> URL? {
        guard Self.valid(part.value) else { return nil }
        let file = directory.appendingPathComponent(part.value)
        return FileManager.default.fileExists(atPath: file.path) ? file : nil
    }

    public func save(_ data: Data, as name: String, kind: PartKind) throws -> CardPart {
        guard kind != .text, !data.isEmpty, data.count <= 150 * 1_024 * 1_024 else {
            throw LibraryError("Choose a media file no larger than 150 MB.")
        }
        let key = Self.key(for: data, name: name)
        let file = directory.appendingPathComponent(key)
        if !FileManager.default.fileExists(atPath: file.path) {
            try data.write(to: file, options: .atomic)
        }
        return CardPart(kind, key, label: name)
    }

    func install(_ files: [String: URL], created: inout [URL]) throws {
        let manager = FileManager.default
        for (key, source) in files {
            guard Self.valid(key) else { throw LibraryError("The file contains an invalid media reference.") }
            let destination = directory.appendingPathComponent(key)
            if !manager.fileExists(atPath: destination.path) {
                try manager.copyItem(at: source, to: destination)
                created.append(destination)
            }
        }
    }

    public func discardTemporaryFiles() {
        try? FileManager.default.removeItem(at: directory)
    }

    static func valid(_ key: String) -> Bool {
        key.utf8.count <= 77 && key.range(of: #"^[a-f0-9]{64}(\.[a-z0-9]{1,12})?$"#, options: .regularExpression) != nil
    }
}

@MainActor
public final class LibraryStore {
    public let container: ModelContainer
    public let media: MediaStorage
    private let context: ModelContext

    public init(directory: URL, inMemory: Bool = false) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        media = try MediaStorage(directory: directory.appendingPathComponent("Media", isDirectory: true))
        let schema = Schema([StoredCard.self, StoredDeck.self])
        let config = inMemory
            ? ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
            : ModelConfiguration(schema: schema, url: directory.appendingPathComponent("Biblioteca.store"), cloudKitDatabase: .none)
        container = try ModelContainer(for: schema, configurations: [config])
        context = container.mainContext
        context.autosaveEnabled = false
    }

    public func records() throws -> [CardRecord] {
        try context.fetch(FetchDescriptor<StoredCard>(sortBy: [SortDescriptor(\StoredCard.added)])).map { try $0.record() }
    }

    public func decks() throws -> [String] {
        try context.fetch(FetchDescriptor<StoredDeck>()).map(\.name).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    public func insert(_ cards: [CardRecord], decks: Set<String>, media files: [String: URL] = [:]) throws -> Int {
        let stored = try context.fetch(FetchDescriptor<StoredCard>())
        var ids = Set(stored.map(\.id))
        var sources = Set(stored.compactMap(\.source))
        var existingDecks = Set(try self.decks())
        var count = 0
        var createdFiles: [URL] = []
        do {
            for name in decks.sorted() { addDecks(name, existing: &existingDecks) }
            var referenced = Set<String>()
            for record in cards {
                guard !ids.contains(record.id), record.source.map({ !sources.contains($0) }) ?? true else { continue }
                ids.insert(record.id)
                if let source = record.source { sources.insert(source) }
                addDecks(record.deck, existing: &existingDecks)
                context.insert(try StoredCard(record))
                referenced.formUnion((record.content.front + record.content.back).filter { $0.kind != .text }.map(\.value))
                count += 1
            }
            try media.install(files.filter { referenced.contains($0.key) }, created: &createdFiles)
            try context.save()
            return count
        } catch {
            context.rollback()
            for url in createdFiles { try? FileManager.default.removeItem(at: url) }
            throw error
        }
    }

    public func change(_ record: CardRecord, media files: [String: URL] = [:]) throws {
        guard let card = try find(record.id) else { throw LibraryError("This card is no longer in the library.") }
        var createdFiles: [URL] = []
        do {
            var existing = Set(try decks())
            addDecks(record.deck, existing: &existing)
            try card.edit(deck: record.deck, content: record.content)
            try media.install(files, created: &createdFiles)
            try context.save()
        } catch {
            context.rollback()
            for url in createdFiles { try? FileManager.default.removeItem(at: url) }
            throw error
        }
    }

    public func update(_ id: UUID, schedule: Schedule, history: [ReviewEvent]) throws {
        guard let card = try find(id) else { throw LibraryError("This card is no longer in the library.") }
        do {
            try card.update(schedule: schedule, history: history)
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
    }

    public func resetStudySchedule(in deck: String) throws -> Int {
        let prefix = deck + "::"
        let cards = try context.fetch(FetchDescriptor<StoredCard>())
        var count = 0
        do {
            for card in cards where card.deck == deck || card.deck.hasPrefix(prefix) {
                if try card.resetStudySchedule() { count += 1 }
            }
            if count > 0 { try context.save() }
            return count
        } catch {
            context.rollback()
            throw error
        }
    }

    public func remove(_ id: UUID) throws {
        guard let card = try find(id) else { return }
        context.delete(card)
        do { try context.save() } catch {
            context.rollback()
            throw error
        }
    }

    private func find(_ id: UUID) throws -> StoredCard? {
        var descriptor = FetchDescriptor<StoredCard>(predicate: #Predicate<StoredCard> { $0.id == id })
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    private func addDecks(_ path: String, existing: inout Set<String>) {
        let parts = path.components(separatedBy: "::")
        for count in 1...parts.count {
            let name = parts.prefix(count).joined(separator: "::")
            if existing.insert(name).inserted { context.insert(StoredDeck(name: name)) }
        }
    }
}

public enum LibraryBackup {
    private struct Manifest: Codable {
        var version: Int
        var decks: [String]
        var cards: [CardRecord]
        var mediaKeys: [String]
    }

    public static func save(cards: [CardRecord], decks: [String], media: MediaStorage, to url: URL) throws {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        let manager = FileManager.default
        let temporary = manager.temporaryDirectory.appendingPathComponent("recall-backup-\(UUID()).zip")
        defer { try? manager.removeItem(at: temporary) }
        let archive = try Archive(url: temporary, accessMode: .create, pathEncoding: nil)
        var files: [String: URL] = [:]
        for card in cards {
            for part in card.content.front + card.content.back where part.kind != .text {
                if let url = media.url(for: part) { files[part.value] = url }
            }
        }
        let manifest = Manifest(version: 1, decks: decks, cards: cards, mediaKeys: files.keys.sorted())
        let json = try JSONEncoder().encode(manifest)
        try archive.addEntry(with: "biblioteca.json", type: .file, uncompressedSize: Int64(json.count), compressionMethod: .deflate) { position, size in
            json.subdata(in: Int(position)..<(Int(position) + size))
        }
        for (key, file) in files {
            try Task.checkCancellation()
            try archive.addEntry(with: "media/\(key)", fileURL: file)
        }
        let sibling = url.deletingLastPathComponent().appendingPathComponent(".recall-backup-\(UUID()).tmp")
        defer { try? manager.removeItem(at: sibling) }
        try manager.copyItem(at: temporary, to: sibling)
        if manager.fileExists(atPath: url.path) {
            _ = try manager.replaceItemAt(url, withItemAt: sibling)
        } else {
            try manager.moveItem(at: sibling, to: url)
        }
    }

    public static func read(_ url: URL) throws -> ImportPreview {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        let invalid = LibraryError("Choose a valid Recall backup.")
        guard let archive = try? Archive(url: url, accessMode: .read, pathEncoding: nil), let entry = archive["biblioteca.json"] else { throw invalid }
        let json = try AnkiBinary.read(entry, from: archive, limit: 512 * 1_024 * 1_024)
        let manifest = try JSONDecoder().decode(Manifest.self, from: json)
        guard manifest.version == 1 else { throw invalid }
        guard manifest.cards.allSatisfy({ card in
            !card.deck.isEmpty && (card.content.front + card.content.back).allSatisfy {
                $0.kind == .text || $0.value.isEmpty || MediaStorage.valid($0.value)
            }
        }) else { throw invalid }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("Recall-restore-\(UUID())", isDirectory: true)
        let manager = FileManager.default
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        do {
            var files: [String: URL] = [:]
            var total = 0
            for key in Set(manifest.mediaKeys) {
                guard MediaStorage.valid(key), let file = archive["media/\(key)"] else { throw invalid }
                let data = try AnkiBinary.read(file, from: archive, limit: min(150 * 1_024 * 1_024, 4_096 * 1_024 * 1_024 - total))
                guard MediaStorage.key(for: data, name: key) == key else { throw invalid }
                let path = directory.appendingPathComponent(key)
                try data.write(to: path, options: .atomic)
                files[key] = path
                total += data.count
            }
            let missing = Set(manifest.cards.flatMap {
                ($0.content.front + $0.content.back).filter { $0.kind != .text && files[$0.value] == nil }.map { $0.label ?? "Anexo" }
            })
            return ImportPreview(
                cards: manifest.cards, decks: Set(manifest.decks), unsupported: [:],
                missingMedia: missing, mediaFiles: files, staging: directory
            )
        } catch {
            try? manager.removeItem(at: directory)
            throw error
        }
    }
}
