import Foundation

public struct StudyDay: Equatable, Identifiable, Sendable {
    public let date: Date
    public let count: Int

    public var id: Date { date }
}

public struct DeckStudySummary: Equatable, Identifiable, Sendable {
    public let name: String
    public fileprivate(set) var pending = 0
    public fileprivate(set) var new = 0
    public fileprivate(set) var learning = 0
    public fileprivate(set) var reviewing = 0
    public fileprivate(set) var suspended = 0

    public var id: String { name }
    public var total: Int { new + learning + reviewing + suspended }
}

public struct DashboardMetrics: Sendable {
    public let decks: [DeckStudySummary]
    public let activity: [StudyDay]
    public let forecast: [StudyDay]

    public init(cards: [CardRecord], deckNames: [String], now: Date, calendar: Calendar = .current) {
        let today = calendar.startOfDay(for: now)
        let activityDays = (-29...0).compactMap { calendar.date(byAdding: .day, value: $0, to: today) }
        let forecastDays = (1...7).compactMap { calendar.date(byAdding: .day, value: $0, to: today) }
        let activityStart = activityDays.first ?? today
        let forecastEnd = calendar.date(byAdding: .day, value: 8, to: today) ?? today

        var decks: [String: DeckStudySummary] = [:]
        var activityByDay: [Date: Int] = [:]
        var forecastByDay: [Date: Int] = [:]

        for name in deckNames {
            let root = Self.rootDeck(of: name)
            if decks[root] == nil { decks[root] = DeckStudySummary(name: root) }
        }

        for card in cards {
            for event in card.history where event.date >= activityStart && event.date <= now
                && (1...4).contains(event.rating) && event.ankiKind != 4 && event.ankiKind != 5 {
                activityByDay[calendar.startOfDay(for: event.date), default: 0] += 1
            }

            let root = Self.rootDeck(of: card.deck)
            var summary = decks[root, default: DeckStudySummary(name: root)]
            if card.schedule.suspended {
                summary.suspended += 1
            } else {
                switch card.schedule.stage {
                case .new: summary.new += 1
                case .learning, .relearning: summary.learning += 1
                case .review: summary.reviewing += 1
                }
                if StudyPlanner.isDue(card.schedule, at: now) {
                    summary.pending += 1
                } else if card.schedule.stage != .new, let due = card.schedule.due, due < forecastEnd {
                    let day = calendar.startOfDay(for: due)
                    if day > today { forecastByDay[day, default: 0] += 1 }
                }
            }
            decks[root] = summary
        }

        self.decks = decks.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        activity = activityDays.map { StudyDay(date: $0, count: activityByDay[$0, default: 0]) }
        forecast = forecastDays.map { StudyDay(date: $0, count: forecastByDay[$0, default: 0]) }
    }

    private static func rootDeck(of path: String) -> String {
        path.components(separatedBy: "::").first ?? path
    }
}

public struct DeckOutline: Sendable {
    public struct Row: Identifiable, Equatable, Sendable {
        public let path: String
        public let title: String
        public let depth: Int
        public let hasChildren: Bool

        public var id: String { path }
    }

    private let children: [String: [Row]]

    public init(_ paths: [String]) {
        let nodes = Set(paths.filter { !$0.components(separatedBy: "::").contains("") }
            .flatMap { Self.ancestors(of: $0) + [$0] })
        let grouped = Dictionary(grouping: nodes) { Self.ancestors(of: $0).last ?? "" }
        children = grouped.mapValues { siblings in
            siblings.sorted { $0.localizedStandardCompare($1) == .orderedAscending }.map { path in
                let parts = path.components(separatedBy: "::")
                return Row(path: path, title: parts.last ?? path, depth: parts.count - 1, hasChildren: grouped[path] != nil)
            }
        }
    }

    public func visibleRows(expanded: Set<String>) -> [Row] {
        var rows: [Row] = []

        func appendChildren(of path: String) {
            for row in children[path, default: []] {
                rows.append(row)
                if expanded.contains(row.path) { appendChildren(of: row.path) }
            }
        }

        appendChildren(of: "")
        return rows
    }

    public func hasChildren(in path: String) -> Bool { children[path] != nil }

    public static func ancestors(of path: String) -> [String] {
        let parts = path.components(separatedBy: "::")
        return parts.indices.dropFirst().map { parts.prefix($0).joined(separator: "::") }
    }
}
