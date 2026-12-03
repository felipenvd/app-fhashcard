import Foundation
import SwiftData

public enum PartKind: String, Codable, Sendable {
    case text, image, audio
}

public struct CardPart: Codable, Hashable, Sendable {
    public var kind: PartKind
    public var value: String
    public var label: String?

    public init(_ kind: PartKind, _ value: String, label: String? = nil) {
        self.kind = kind
        self.value = value
        self.label = label
    }
}

public struct CardContent: Codable, Sendable {
    public var front: [CardPart]
    public var back: [CardPart]
    public var tags: [String]

    public init(front: [CardPart], back: [CardPart], tags: [String] = []) {
        self.front = front
        self.back = back
        self.tags = tags
    }

    public static func text(_ parts: [CardPart]) -> String {
        parts.filter { $0.kind == .text }.map(\.value).joined(separator: "\n")
    }

    public static let empty = CardContent(front: [], back: [])
}

public enum StudyStage: String, Codable, Sendable {
    case new, learning, review, relearning
}

public struct Schedule: Codable, Equatable, Sendable {
    public var stage: StudyStage
    public var due: Date?
    public var suspended: Bool
    public var interval: Int
    public var repetitions: Int
    public var lapses: Int
    public var lastReview: Date?
    public var stability: Double?
    public var difficulty: Double?
    public var step: Int

    public var hasStudySchedule: Bool { self != Schedule(suspended: suspended) }

    public init(
        stage: StudyStage = .new, due: Date? = nil, suspended: Bool = false,
        interval: Int = 0, repetitions: Int = 0, lapses: Int = 0, lastReview: Date? = nil,
        stability: Double? = nil, difficulty: Double? = nil, step: Int = 0
    ) {
        self.stage = stage
        self.due = due
        self.suspended = suspended
        self.interval = interval
        self.repetitions = repetitions
        self.lapses = lapses
        self.lastReview = lastReview
        self.stability = stability
        self.difficulty = difficulty
        self.step = step
    }
}

public struct ReviewEvent: Codable, Sendable {
    public var date: Date
    public var rating: Int
    public var interval: Int
    public var previousInterval: Int
    public var durationMilliseconds: Int?
    public var ankiKind: Int?
    public var firstStudy: Bool

    public init(
        date: Date, rating: Int, interval: Int, previousInterval: Int,
        durationMilliseconds: Int? = nil, ankiKind: Int? = nil, firstStudy: Bool = false
    ) {
        self.date = date
        self.rating = rating
        self.interval = interval
        self.previousInterval = previousInterval
        self.durationMilliseconds = durationMilliseconds
        self.ankiKind = ankiKind
        self.firstStudy = firstStudy
    }
}

public struct CardRecord: Codable, Identifiable, Sendable {
    public var id: UUID
    public var deck: String
    public var source: String?
    public var content: CardContent
    public var schedule: Schedule
    public var history: [ReviewEvent]
    public var added: Date

    public init(
        id: UUID = UUID(), deck: String, source: String? = nil, content: CardContent,
        schedule: Schedule = Schedule(), history: [ReviewEvent] = [], added: Date = .now
    ) {
        self.id = id
        self.deck = deck
        self.source = source
        self.content = content
        self.schedule = schedule
        self.history = history
        self.added = added
    }
}

@Model public final class StoredCard {
    @Attribute(.unique) public var id: UUID
    public var deck: String
    public var source: String?
    public var added: Date
    private var contentData: Data
    private var scheduleData: Data
    private var historyData: Data

    public init(_ record: CardRecord) throws {
        id = record.id
        deck = record.deck
        source = record.source
        added = record.added
        contentData = try JSONEncoder().encode(record.content)
        scheduleData = try JSONEncoder().encode(record.schedule)
        historyData = try JSONEncoder().encode(record.history)
    }

    public var content: CardContent {
        (try? JSONDecoder().decode(CardContent.self, from: contentData)) ?? .empty
    }

    public var schedule: Schedule {
        (try? JSONDecoder().decode(Schedule.self, from: scheduleData)) ?? Schedule()
    }

    public var history: [ReviewEvent] {
        (try? JSONDecoder().decode([ReviewEvent].self, from: historyData)) ?? []
    }

    public func edit(deck: String, content: CardContent) throws {
        let encoded = try JSONEncoder().encode(content)
        self.deck = deck
        contentData = encoded
    }

    public func update(schedule: Schedule, history: [ReviewEvent]) throws {
        let encodedSchedule = try JSONEncoder().encode(schedule)
        let encodedHistory = try JSONEncoder().encode(history)
        scheduleData = encodedSchedule
        historyData = encodedHistory
    }

    func resetStudySchedule() throws -> Bool {
        let current = try JSONDecoder().decode(Schedule.self, from: scheduleData)
        guard current.hasStudySchedule else { return false }
        scheduleData = try JSONEncoder().encode(Schedule(suspended: current.suspended))
        return true
    }

    public func record() throws -> CardRecord {
        let decoder = JSONDecoder()
        return CardRecord(
            id: id, deck: deck, source: source,
            content: try decoder.decode(CardContent.self, from: contentData),
            schedule: try decoder.decode(Schedule.self, from: scheduleData),
            history: try decoder.decode([ReviewEvent].self, from: historyData),
            added: added
        )
    }
}

@Model public final class StoredDeck {
    @Attribute(.unique) public var name: String

    public init(name: String) {
        self.name = name
    }
}

public struct LibraryError: LocalizedError, Sendable {
    public var errorDescription: String?

    public init(_ message: String) {
        errorDescription = message
    }
}
