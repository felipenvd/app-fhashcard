import Foundation
import RecallCore
import XCTest

final class DashboardMetricsTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Belem")!
        return calendar
    }

    private var day: Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: 2))!
    }

    private func record(_ deck: String, _ stage: StudyStage, due: Date? = nil,
                        suspended: Bool = false, history: [ReviewEvent] = []) -> CardRecord {
        CardRecord(deck: deck, content: .empty,
                   schedule: Schedule(stage: stage, due: due, suspended: suspended), history: history)
    }

    private func event(at date: Date, rating: Int = 3, ankiKind: Int? = nil) -> ReviewEvent {
        ReviewEvent(date: date, rating: rating, interval: 1, previousInterval: 0, ankiKind: ankiKind)
    }

    func testActivityCombinesSourcesOnOriginalDatesAndExcludesNonReviews() {
        let now = day.addingTimeInterval(12 * 3_600)
        let yesterday = day.addingTimeInterval(-60)
        let oldest = calendar.date(byAdding: .day, value: -29, to: day)!
        let events = [
            event(at: yesterday, ankiKind: 0), event(at: yesterday, ankiKind: 3),
            event(at: day, ankiKind: 1), event(at: day.addingTimeInterval(3_600)),
            event(at: day, rating: 0), event(at: day, ankiKind: 4), event(at: day, ankiKind: 5),
            event(at: oldest), event(at: oldest.addingTimeInterval(-1)), event(at: now.addingTimeInterval(1))
        ]
        let card = record("Inglês", .review, suspended: true, history: events)

        let metrics = DashboardMetrics(cards: [card], deckNames: [], now: now, calendar: calendar)
        XCTAssertEqual(metrics.activity.count, 30)
        XCTAssertEqual(metrics.activity.first?.date, oldest)
        XCTAssertEqual(metrics.activity.first?.count, 1)
        XCTAssertEqual(metrics.activity[28].count, 2)
        XCTAssertEqual(metrics.activity.last?.date, day)
        XCTAssertEqual(metrics.activity.last?.count, 2)
        XCTAssertEqual(metrics.activity.filter { $0.count == 0 }.count, 27)
    }

    func testDashboardAggregatesEachCardOnceAndMatchesQueueAndForecast() throws {
        let now = day.addingTimeInterval(12 * 3_600)
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: day)!
        let seventh = calendar.date(byAdding: .day, value: 7, to: day)!
        let eighth = calendar.date(byAdding: .day, value: 8, to: day)!
        let cards = [
            record("Inglês", .new),
            record("Inglês::Livro 1", .new),
            record("Inglês::Livro 1::Unidade 2", .relearning, due: now),
            record("Inglês::Livro 2", .review, due: now.addingTimeInterval(1)),
            record("Inglês::Livro 2", .review, due: tomorrow),
            record("Inglês::Livro 3", .review, due: seventh.addingTimeInterval(3_600)),
            record("Inglês::Livro 3", .review, due: tomorrow, suspended: true),
            record("Python::Módulo 1", .review, due: day.addingTimeInterval(-1)),
            record("Python::Módulo 1", .review, due: eighth)
        ]

        let snapshot = DashboardMetrics(cards: cards, deckNames: ["Inglês", "Inglês::Livro 1", "Python", "Vazio"], now: now, calendar: calendar)
        let english = try XCTUnwrap(snapshot.decks.first { $0.name == "Inglês" })
        XCTAssertEqual(snapshot.decks.map(\.name), ["Inglês", "Python", "Vazio"])
        XCTAssertEqual(english.total, 7)
        XCTAssertEqual(english.new, 2)
        XCTAssertEqual(english.learning, 1)
        XCTAssertEqual(english.reviewing, 3)
        XCTAssertEqual(english.suspended, 1)
        XCTAssertEqual(english.pending, 1)
        XCTAssertEqual(snapshot.decks.reduce(0) { $0 + $1.pending },
                       StudyPlanner.queue(cards, now: now, calendar: calendar).due.count)
        XCTAssertEqual(snapshot.forecast.map(\.count), [1, 0, 0, 0, 0, 0, 1])
        XCTAssertEqual(snapshot.forecast.first?.date, tomorrow)
        XCTAssertEqual(snapshot.forecast.last?.date, seventh)
    }

    func testForecastUsesCalendarDaysAcrossDST() throws {
        var eastern = Calendar(identifier: .gregorian)
        eastern.timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let now = try XCTUnwrap(eastern.date(from: DateComponents(year: 2026, month: 3, day: 7, hour: 22)))
        let monday = try XCTUnwrap(eastern.date(from: DateComponents(year: 2026, month: 3, day: 9)))
        let card = record("Inglês", .review, due: monday)
        let snapshot = DashboardMetrics(cards: [card], deckNames: [], now: now, calendar: eastern)
        XCTAssertEqual(snapshot.forecast[1].date, monday)
        XCTAssertEqual(snapshot.forecast[1].count, 1)
        XCTAssertEqual(monday.timeIntervalSince(snapshot.forecast[0].date), 23 * 3_600)
    }

    func testSidebarShowsOnlyExpandedBranchesAndRestoresNestedPaths() {
        let descendants = ["Inglês::Livro 2::Unidade 3", "Inglês::Livro 10", "Python::Módulo"]
        let outline = DeckOutline(descendants + ["Inglês", "Inglês::Livro 2", ""])
        XCTAssertEqual(outline.visibleRows(expanded: []).map(\.path), ["Inglês", "Python"])
        XCTAssertEqual(DeckOutline.ancestors(of: descendants[0]), ["Inglês", "Inglês::Livro 2"])
        let expanded: Set<String> = ["Inglês", "Inglês::Livro 2"]
        XCTAssertEqual(outline.visibleRows(expanded: expanded).map(\.path),
                       ["Inglês", "Inglês::Livro 2", "Inglês::Livro 2::Unidade 3", "Inglês::Livro 10", "Python"])
        XCTAssertEqual(outline.visibleRows(expanded: expanded).map(\.depth), [0, 1, 2, 1, 0])
    }
}
