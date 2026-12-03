import Foundation
import FSRS

public enum CardRating: Int, CaseIterable, Identifiable, Sendable {
    case again = 1, hard, good, easy
    public var id: Int { rawValue }

    public var label: String {
        switch self {
        case .again: return "Again"
        case .hard: return "Hard"
        case .good: return "Good"
        case .easy: return "Easy"
        }
    }
}

public struct StudyChoice: Sendable {
    public let schedule: Schedule
    public let event: ReviewEvent
}

public enum StudyPlanner {
    public static let dailyNewLimit = 15

    private static let engine = FSRS(parameters: .init(
        requestRetention: 0.90, w: FSRSDefaults.defaultWv6,
        enableFuzz: false, learningSteps: ["1m", "10m"], relearningSteps: ["10m"]
    ))

    public static func choices(for record: CardRecord, now: Date = .now) throws -> [CardRating: StudyChoice] {
        let state = record.schedule
        let card = prepare(state, history: record.history, now: now)
        let results = try engine.repeat(card: card, now: now)
        var choices: [CardRating: StudyChoice] = [:]
        for rating in CardRating.allCases {
            guard let raw = Rating(rawValue: rating.rawValue), let next = results[raw]?.card else { continue }
            let schedule = Schedule(
                stage: stage(next.state), due: next.due, suspended: state.suspended,
                interval: Int(next.scheduledDays), repetitions: next.reps, lapses: next.lapses,
                lastReview: now, stability: next.stability, difficulty: next.difficulty,
                step: next.learningSteps
            )
            choices[rating] = StudyChoice(
                schedule: schedule,
                event: ReviewEvent(
                    date: now, rating: rating.rawValue, interval: eventInterval(schedule, at: now),
                    previousInterval: state.interval, firstStudy: state.stage == .new
                )
            )
        }
        return choices
    }

    private static func eventInterval(_ schedule: Schedule, at now: Date) -> Int {
        if schedule.interval > 0 { return schedule.interval }
        return -max(1, Int(schedule.due?.timeIntervalSince(now) ?? 0))
    }

    private static func prepare(_ state: Schedule, history: [ReviewEvent], now: Date) -> Card {
        let stage = CardState(rawValue: stageValue(state.stage)) ?? .new
        guard stage != .new else { return FSRSDefaults().createEmptyCard(now: now) }
        let lastReview = state.lastReview ?? now.addingTimeInterval(-Double(max(1, state.interval)) * 86_400)
        let memory = state.stability == nil || state.difficulty == nil ? replay(history) : nil
        let stability = state.stability ?? memory?.stability ?? Double(max(1, state.interval))
        let difficulty = state.difficulty ?? memory?.difficulty ?? 5
        let learnStep = stage == .learning ? min(1, max(0, state.step)) : 0
        return Card(
            due: state.due ?? now, stability: stability.isFinite ? max(0.001, stability) : 1,
            difficulty: difficulty.isFinite ? min(10, max(1, difficulty)) : 5,
            scheduledDays: Double(state.interval), learningSteps: learnStep,
            reps: state.repetitions, lapses: state.lapses, state: stage, lastReview: min(lastReview, now)
        )
    }

    private static func replay(_ history: [ReviewEvent]) -> Card? {
        var card: Card?
        for event in history where (1...4).contains(event.rating) {
            let previous = card ?? FSRSDefaults().createEmptyCard(now: event.date)
            if let rating = Rating(rawValue: event.rating),
               let result = try? engine.next(card: previous, now: event.date, grade: rating) {
                card = result.card
            }
        }
        return card
    }

    private static func stageValue(_ stage: StudyStage) -> Int {
        switch stage {
        case .new: return 0
        case .learning: return 1
        case .review: return 2
        case .relearning: return 3
        }
    }

    private static func stage(_ state: CardState) -> StudyStage {
        switch state {
        case .new: return .new
        case .learning: return .learning
        case .review: return .review
        case .relearning: return .relearning
        }
    }

    public static func queue(
        _ cards: [CardRecord], now: Date = .now, calendar: Calendar = .current, deck: String? = nil,
        newCardOrder: [String: Bool] = [:], shuffleSeed: UInt64 = 0
    ) -> (due: [CardRecord], new: [CardRecord]) {
        let active = cards.filter { card in
            guard !card.schedule.suspended else { return false }
            guard let deck else { return true }
            return card.deck == deck || card.deck.hasPrefix(deck + "::")
        }
        let due = active.compactMap { card -> (card: CardRecord, day: Date, rank: Int)? in
            guard Self.isDue(card.schedule, at: now), let date = card.schedule.due else { return nil }
            return (card, calendar.startOfDay(for: date), shuffleRank(card.id, seed: shuffleSeed))
        }
        .sorted { ($0.day, $0.rank, $0.card.id) < ($1.day, $1.rank, $1.card.id) }
        .map(\.card)
        let sequential = active.filter { $0.schedule.stage == .new }
            .sorted { ($0.added, $0.id) < ($1.added, $1.id) }
        let new = orderNewCards(sequential, preferences: newCardOrder, seed: shuffleSeed)
        let introducedToday = cards.reduce(into: 0) { total, card in
            if card.history.contains(where: { $0.firstStudy && calendar.isDate($0.date, inSameDayAs: now) }) { total += 1 }
        }
        return (due: due, new: Array(new.prefix(max(0, dailyNewLimit - introducedToday))))
    }

    static func isDue(_ schedule: Schedule, at now: Date) -> Bool {
        guard !schedule.suspended, schedule.stage != .new, let due = schedule.due else { return false }
        return due <= now
    }

    public static func shuffledNewCards(in deck: String, preferences: [String: Bool]) -> Bool {
        shuffleGroup(for: deck, preferences: preferences) != nil
    }

    private static func orderNewCards(_ cards: [CardRecord], preferences: [String: Bool], seed: UInt64) -> [CardRecord] {
        guard preferences.values.contains(true) else { return cards }
        let groupsByDeck = Set(cards.map(\.deck)).reduce(into: [String: String]()) { groups, name in
            groups[name] = shuffleGroup(for: name, preferences: preferences)
        }
        var groups: [String: [(card: CardRecord, rank: Int)]] = [:]
        for card in cards {
            if let group = groupsByDeck[card.deck] {
                groups[group, default: []].append((card, shuffleRank(card.id, seed: seed)))
            }
        }
        var shuffled = groups.mapValues { group in
            group.sorted { ($0.rank, $0.card.id) < ($1.rank, $1.card.id) }.map(\.card).makeIterator()
        }
        return cards.map { card in
            guard let group = groupsByDeck[card.deck] else { return card }
            return shuffled[group]?.next() ?? card
        }
    }

    private static func shuffleGroup(for deck: String, preferences: [String: Bool]) -> String? {
        var components = deck.components(separatedBy: "::")
        while !components.isEmpty {
            let parent = components.joined(separator: "::")
            if let enabled = preferences[parent] { return enabled ? parent : nil }
            components.removeLast()
        }
        return nil
    }

    private static func shuffleRank(_ id: UUID, seed: UInt64) -> Int {
        var hasher = Hasher()
        hasher.combine(seed)
        hasher.combine(id)
        return hasher.finalize()
    }
}
