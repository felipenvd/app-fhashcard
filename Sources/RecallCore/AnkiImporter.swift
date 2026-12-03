import CryptoKit
import Foundation
import ZIPFoundation

public struct ImportPreview: Sendable {
    public var cards: [CardRecord]
    public var decks: Set<String>
    public var unsupported: [String: Int]
    public var missingMedia: Set<String>
    public var mediaFiles: [String: URL]
    public var staging: URL

    public var historyCount: Int { cards.reduce(0) { $0 + $1.history.count } }
    public var scheduledCount: Int { cards.filter { $0.schedule.due != nil }.count }

    public func discard() { try? FileManager.default.removeItem(at: staging) }
}

public enum AnkiImporter {
    private static let databaseLimit = 512 * 1_024 * 1_024
    private static let itemLimit = 150 * 1_024 * 1_024
    private static let manifestLimit = 24 * 1_024 * 1_024
    private static let packageLimit = 4_096 * 1_024 * 1_024

    public static func prepare(_ package: URL, now: Date = .now, calendar: Calendar = .current) throws -> ImportPreview {
        if package.lastPathComponent.lowercased() == "collection.apkg" {
            throw LibraryError("This is an Anki collection backup. Export the deck from Anki as an .apkg package.")
        }
        let accessed = package.startAccessingSecurityScopedResource()
        defer { if accessed { package.stopAccessingSecurityScopedResource() } }
        guard let zip = try? Archive(url: package, accessMode: .read, pathEncoding: nil) else {
            throw LibraryError("The selected file isn't a valid .apkg package.")
        }
        let (modern, collection) = try databaseEntry(zip)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Recall-anki-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        do {
            let path = folder.appendingPathComponent("collection.sqlite")
            let extracted = try AnkiBinary.read(collection, from: zip, limit: databaseLimit)
            if modern {
                guard FileManager.default.createFile(atPath: path.path, contents: nil) else {
                    throw LibraryError("The database couldn't be prepared for import.")
                }
                let file = try FileHandle(forWritingTo: path)
                defer { try? file.close() }
                try AnkiBinary.decompress(extracted, limit: databaseLimit) { try file.write(contentsOf: $0) }
            } else {
                try extracted.write(to: path, options: .atomic)
            }
            let db = try AnkiDatabase(path)
            let collectionInfo = try info(db, modern: modern)
            let timing = AnkiTiming(creation: collectionInfo.created, config: collectionInfo.preferences, now: now, calendar: calendar)
            let history = try history(db)
            var cards: [CardRecord] = []
            var incompatible: [String: Int] = [:]

            try db.query("""
                SELECT c.id,c.did,c.ord,c.type,c.queue,c.due,c.ivl,c.reps,c.lapses,c.left,c.odue,c.odid,c.data,
                       n.guid,n.mid,n.tags,n.flds
                FROM cards c JOIN notes n ON c.nid=n.id ORDER BY c.id
                """) { row in
                let noteType = collectionInfo.types[row.integer(14)]
                let values = row.text(16).components(separatedBy: "\u{1f}")
                let ordinal = row.integer(2)
                let deck = collectionInfo.decks[row.integer(11)] ?? collectionInfo.decks[row.integer(1)] ?? "Importado do Anki"
                guard (0...65_535).contains(ordinal),
                      let rendered = noteType?.render(fields: values, ordinal: ordinal, deck: deck) else {
                    incompatible[noteType?.name ?? "Modelo desconhecido", default: 0] += 1
                    return
                }
                let id = row.integer(0)
                let past = history[id, default: []]
                let guid = row.text(13)
                let content = CardContent(front: rendered.front, back: rendered.back, tags: row.text(15).split(whereSeparator: \.isWhitespace).map(String.init))
                cards.append(CardRecord(
                    deck: deck, source: "anki:\(guid.isEmpty ? String(id) : guid):\(ordinal)", content: content,
                    schedule: schedule(row, timing: timing, history: past), history: past,
                    added: Date(timeIntervalSince1970: Double(id) / 1_000)
                ))
            }
            let referenced = Set(cards.flatMap { ($0.content.front + $0.content.back).filter { $0.kind != .text }.map(\.value) })
            let media = try extractMedia(in: referenced, zip: zip, modern: modern, directory: folder)
            for index in cards.indices {
                cards[index].content.front = canonicalMedia(cards[index].content.front, files: media.keysByName)
                cards[index].content.back = canonicalMedia(cards[index].content.back, files: media.keysByName)
            }
            return ImportPreview(
                cards: cards, decks: Set(cards.map(\.deck)), unsupported: incompatible,
                missingMedia: referenced.subtracting(media.keysByName.keys),
                mediaFiles: media.files, staging: folder
            )
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
    }

    private static func databaseEntry(_ zip: Archive) throws -> (Bool, Entry) {
        let version: Int
        if let meta = zip["meta"] {
            let data = try AnkiBinary.read(meta, from: zip, limit: 64 * 1_024)
            version = Int(exactly: try AnkiBinary.fields(data).first { $0.number == 1 }?.integer ?? 0) ?? 0
        } else {
            version = zip["collection.anki21"] == nil ? 1 : 2
        }
        let names = [1: "collection.anki2", 2: "collection.anki21", 3: "collection.anki21b"]
        guard let name = names[version], let item = zip[name] else {
            throw LibraryError("Unknown package version. Export the deck again from Anki.")
        }
        return (version == 3, item)
    }

    private struct CollectionInfo {
        var created: Date
        var preferences: [String: Int]
        var decks: [Int: String]
        var types: [Int: AnkiNoteType]
    }

    private static func info(_ db: AnkiDatabase, modern: Bool) throws -> CollectionInfo {
        var created: Date?
        var preferences: [String: Int] = [:]
        var decks: [Int: String] = [:]
        var types: [Int: AnkiNoteType] = [:]
        try db.query("SELECT crt,conf,models,decks FROM col") { row in
            created = Date(timeIntervalSince1970: Double(row.integer(0)))
            if !modern {
                let config = dictionary(row.bytes(1))
                preferences = config.compactMapValues { $0 as? Int }
                for (_, value) in dictionary(row.bytes(2)) {
                    guard let model = value as? [String: Any], let id = model["id"] as? Int else { continue }
                    let name = model["name"] as? String ?? "Modelo desconhecido"
                    var type = AnkiNoteType(name: name, cloze: model["type"] as? Int == 1, imageOcclusion: model["originalStockKind"] as? Int == 6)
                    for (index, field) in (model["flds"] as? [[String: Any]] ?? []).enumerated() {
                        if let name = field["name"] as? String { type.fields[field["ord"] as? Int ?? index] = name }
                    }
                    for (index, template) in (model["tmpls"] as? [[String: Any]] ?? []).enumerated() {
                        if let question = template["qfmt"] as? String, let answer = template["afmt"] as? String {
                            type.templates[template["ord"] as? Int ?? index] = AnkiTemplate(question: question, answer: answer)
                        }
                    }
                    types[id] = type
                }
                for (_, value) in dictionary(row.bytes(3)) {
                    guard let deck = value as? [String: Any], let id = deck["id"] as? Int,
                          let name = deck["name"] as? String else { continue }
                    decks[id] = name
                }
            }
        }
        if modern {
            try db.query("SELECT key,val FROM config WHERE key IN ('rollover','creationOffset')") {
                preferences[$0.text(0)] = Int($0.text(1))
            }
            try db.query("SELECT id,name FROM decks") {
                decks[$0.integer(0)] = $0.text(1).replacingOccurrences(of: "\u{1f}", with: "::")
            }
            try db.query("SELECT id,name,config FROM notetypes") { row in
                let config = try AnkiBinary.fields(row.bytes(2))
                types[row.integer(0)] = AnkiNoteType(
                    name: row.text(1), cloze: config.first { $0.number == 1 }?.integer == 1,
                    imageOcclusion: config.first { $0.number == 9 }?.integer == 6
                )
            }
            try db.query("SELECT ntid,ord,name FROM fields") {
                types[$0.integer(0)]?.fields[$0.integer(1)] = $0.text(2)
            }
            try db.query("SELECT ntid,ord,config FROM templates") { row in
                let config = try AnkiBinary.fields(row.bytes(2))
                guard let question = config.first(where: { $0.number == 1 }), let answer = config.first(where: { $0.number == 2 }) else { return }
                types[row.integer(0)]?.templates[row.integer(1)] = AnkiTemplate(
                    question: String(decoding: question.data, as: UTF8.self),
                    answer: String(decoding: answer.data, as: UTF8.self)
                )
            }
        }
        guard let created else { throw LibraryError("The package doesn't contain a valid collection.") }
        return CollectionInfo(created: created, preferences: preferences, decks: decks, types: types)
    }

    private static func dictionary(_ data: Data) -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    }

    private static func history(_ db: AnkiDatabase) throws -> [Int: [ReviewEvent]] {
        var rows: [Int: [ReviewEvent]] = [:]
        try db.query("SELECT cid,id,ease,ivl,lastIvl,time,type FROM revlog ORDER BY id") { row in
            rows[row.integer(0), default: []].append(
                ReviewEvent(
                    date: Date(timeIntervalSince1970: Double(row.integer(1)) / 1_000),
                    rating: row.integer(2), interval: row.integer(3), previousInterval: row.integer(4),
                    durationMilliseconds: row.integer(5), ankiKind: row.integer(6)
                )
            )
        }
        return rows
    }

    private static func schedule(_ row: SQLiteRow, timing: AnkiTiming, history: [ReviewEvent]) -> Schedule {
        let queue = row.integer(4)
        let type = row.integer(3)
        let filtered = row.integer(11) > 0
        let rawDue = filtered && row.integer(10) != 0 ? row.integer(10) : row.integer(5)
        let stage: StudyStage
        switch type {
        case 1: stage = .learning
        case 2: stage = .review
        case 3: stage = .relearning
        default: stage = .new
        }
        let due = timing.due(rawDue, stage: stage, queue: filtered ? nil : queue)
        let data = dictionary(row.bytes(12))
        let lastReview = (data["lrt"] as? Double).map { Date(timeIntervalSince1970: $0) }
            ?? history.last { (1...4).contains($0.rating) }?.date
        return Schedule(
            stage: stage, due: due, suspended: queue == -1,
            interval: max(0, row.integer(6)), repetitions: max(0, row.integer(7)), lapses: max(0, row.integer(8)),
            lastReview: lastReview, stability: data["s"] as? Double, difficulty: data["d"] as? Double,
            step: stage == .learning && row.integer(9) % 1_000 == 1 ? 1 : 0
        )
    }

    private struct MediaReference {
        var entry: String
        var size: Int?
        var hash: Data?
    }

    private static func extractMedia(
        in names: Set<String>, zip: Archive, modern: Bool, directory: URL
    ) throws -> (keysByName: [String: String], files: [String: URL]) {
        guard let manifest = zip["media"], !names.isEmpty else { return ([:], [:]) }
        let bytes = try AnkiBinary.read(manifest, from: zip, limit: manifestLimit)
        var references: [String: MediaReference] = [:]
        if modern {
            let metadata = try AnkiBinary.decompress(bytes, limit: manifestLimit)
            for (index, record) in try AnkiBinary.fields(metadata).filter({ $0.number == 1 }).enumerated() {
                let values = try AnkiBinary.fields(record.data)
                guard let nameBytes = values.first(where: { $0.number == 1 })?.data,
                      let name = String(data: nameBytes, encoding: .utf8)?.precomposedStringWithCanonicalMapping,
                      names.contains(name) else { continue }
                let size = values.first { $0.number == 2 }.flatMap { Int(exactly: $0.integer) }
                references[name] = MediaReference(entry: String(index), size: size, hash: values.first { $0.number == 3 }?.data)
            }
        } else {
            for (index, entry) in dictionary(bytes) {
                guard UInt64(index) != nil, let name = (entry as? String)?.precomposedStringWithCanonicalMapping, names.contains(name) else { continue }
                references[name] = MediaReference(entry: index)
            }
        }

        let filenames = Set(references.values.map(\.entry))
        var entries: [String: Entry] = [:]
        for entry in zip {
            try Task.checkCancellation()
            if filenames.contains(entry.path) { entries[entry.path] = entry }
        }
        var keys: [String: String] = [:]
        var files: [String: URL] = [:]
        var size = 0
        for (name, reference) in references {
            try Task.checkCancellation()
            guard let entry = entries[reference.entry] else { continue }
            let limit = min(itemLimit, packageLimit - size)
            let stored = try AnkiBinary.read(entry, from: zip, limit: itemLimit)
            let data = modern ? try AnkiBinary.decompress(stored, limit: limit) : stored
            guard data.count <= limit else { throw LibraryError("The package exceeds the media size limit.") }
            if let expected = reference.size, expected != data.count { continue }
            if let hash = reference.hash, hash != Data(Insecure.SHA1.hash(data: data)) { continue }
            let key = MediaStorage.key(for: data, name: name)
            let destination = directory.appendingPathComponent(key)
            if files[key] == nil {
                try data.write(to: destination, options: .atomic)
                files[key] = destination
            }
            keys[name] = key
            size += data.count
        }
        return (keys, files)
    }

    private static func canonicalMedia(_ parts: [CardPart], files: [String: String]) -> [CardPart] {
        parts.map { part in
            guard part.kind != .text else { return part }
            return CardPart(part.kind, files[part.value] ?? "", label: part.label)
        }
    }
}

struct AnkiTiming {
    let creationDay: Date
    let rollover: Int
    let calendar: Calendar

    init(creation: Date, config: [String: Int], now: Date, calendar: Calendar) {
        self.calendar = calendar
        let hour = config["rollover"] ?? 4
        rollover = (0...23).contains(hour) ? hour : 4
        if let minutesWest = config["creationOffset"], (-1_380...1_380).contains(minutesWest),
           let timeZone = TimeZone(secondsFromGMT: -minutesWest * 60) {
            var source = calendar
            source.timeZone = timeZone
            let components = source.dateComponents([.year, .month, .day], from: creation)
            creationDay = calendar.date(from: components) ?? calendar.startOfDay(for: now)
        } else {
            creationDay = calendar.startOfDay(for: creation)
        }
    }

    func due(_ value: Int, stage: StudyStage, queue: Int?) -> Date? {
        guard stage != .new else { return nil }
        if queue == 1 || ((stage == .learning || stage == .relearning) && value > 1_000_000_000) {
            return Date(timeIntervalSince1970: Double(value))
        }
        guard (-365_000...365_000).contains(value),
              let day = calendar.date(byAdding: .day, value: value, to: creationDay) else { return nil }
        return calendar.date(bySettingHour: rollover, minute: 0, second: 0, of: day)
    }
}
