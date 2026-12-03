import Foundation
import RecallCore
import XCTest

final class StudyOrderingTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_036_000)
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    private func card(_ deck: String, position: Int, due: Date? = nil, suspended: Bool = false) -> CardRecord {
        CardRecord(
            deck: deck, content: .empty,
            schedule: Schedule(stage: due == nil ? .new : .review, due: due, suspended: suspended),
            added: now.addingTimeInterval(Double(position))
        )
    }

    func testReviewOrderPrioritizesEarlierDaysAndShufflesWithinEachDay() throws {
        let older = card("Inglês", position: 0, due: now.addingTimeInterval(-86_400))
        let today = (1...5).map { position in
            card("Inglês", position: position, due: now.addingTimeInterval(Double(-position * 60)))
        }
        let future = card("Inglês", position: 6, due: now.addingTimeInterval(60))
        let suspended = card("Inglês", position: 7, due: now.addingTimeInterval(-86_400), suspended: true)
        let cards = today + [older, future, suspended]
        let orders = (1...12).map { seed in
            StudyPlanner.queue(cards, now: now, calendar: calendar, shuffleSeed: UInt64(seed)).due.map(\.id)
        }
        for order in orders {
            XCTAssertEqual(order.first, older.id)
            XCTAssertEqual(Set(order.dropFirst()), Set(today.map(\.id)))
        }
        XCTAssertGreaterThan(Set(orders).count, 1)
        XCTAssertEqual(
            StudyPlanner.queue(cards, now: now.addingTimeInterval(1), calendar: calendar, shuffleSeed: 1).due.map(\.id),
            orders.first
        )
    }

    func testNewCardsFollowCreationOrderUnlessTheirDeckIsShuffled() {
        let english = (0..<8).map { card("Inglês::Livro \($0 % 2 + 1)", position: $0) }
        let python = (8..<12).map { card("Python", position: $0) }
        let cards = (english + python).reversed()
        let sequential = StudyPlanner.queue(Array(cards), now: now, calendar: calendar)
        XCTAssertEqual(sequential.new.map(\.id), (english + python).map(\.id))

        let preferences = ["Inglês": true, "Inglês::Livro 2": false]
        XCTAssertTrue(StudyPlanner.shuffledNewCards(in: "Inglês::Livro 1", preferences: preferences))
        XCTAssertFalse(StudyPlanner.shuffledNewCards(in: "Inglês::Livro 2", preferences: preferences))
        let orders = (1...12).map { seed in
            StudyPlanner.queue(Array(cards), now: now, calendar: calendar,
                               newCardOrder: preferences, shuffleSeed: UInt64(seed)).new.map(\.id)
        }
        for order in orders {
            XCTAssertEqual(Array(order.suffix(4)), python.map(\.id))
            XCTAssertEqual(order[1], english[1].id)
            XCTAssertEqual(order[3], english[3].id)
            XCTAssertEqual(order[5], english[5].id)
            XCTAssertEqual(order[7], english[7].id)
        }
        XCTAssertGreaterThan(Set(orders).count, 1)
    }

    func testShuffleRespectsEligibleDecksAndDailyLimit() {
        let learningEvent = ReviewEvent(date: now, rating: 3, interval: 1, previousInterval: 0, firstStudy: true)
        var alreadyStudied = card("Python", position: 0, due: now.addingTimeInterval(86_400))
        alreadyStudied.history = [learningEvent]
        let newCards = (1...20).map { card("Inglês::Livro 1", position: $0) }
        let queue = StudyPlanner.queue(
            newCards + [alreadyStudied], now: now, calendar: calendar, deck: "Inglês",
            newCardOrder: ["Inglês": true], shuffleSeed: 42
        )
        XCTAssertTrue(queue.due.isEmpty)
        XCTAssertEqual(queue.new.count, StudyPlanner.dailyNewLimit - 1)
        XCTAssertEqual(Set(queue.new.map(\.id)).count, queue.new.count)
        XCTAssertTrue(queue.new.allSatisfy { $0.deck == "Inglês::Livro 1" })
    }
}

final class CardPresentationTests: XCTestCase {
    func testVocabularyAnswerSeparatesTextAndMatchingAudioFromAnki() throws {
        let meaning = CardPart(.audio, "meaning-id.mp3", label: "01_0003_meaning.mp3")
        let example = CardPart(.audio, "example-id.mp3", label: "01_0003_example.mp3")
        let pause = CardPart(.audio, "separator-id.mp3", label: "_1sec.mp3")
        let extra = CardPart(.audio, "extra-id.mp3", label: "extra.mp3")
        let image = CardPart(.image, "photo-id.jpg", label: "01_0003.jpg")
        let parts = [
            image,
            CardPart(.text, "Meaning: To arrive is to get somewhere.\n\n→ Example: They arrived at school at 7 a.m."),
            meaning, pause, example, extra
        ]
        let answer = try XCTUnwrap(CardPresentation.vocabularyAnswer(in: parts))

        XCTAssertEqual(answer.meaning, "To arrive is to get somewhere.")
        XCTAssertEqual(answer.example, "They arrived at school at 7 a.m.")
        XCTAssertEqual(answer.images, [image])
        XCTAssertEqual(answer.meaningAudio, [meaning])
        XCTAssertEqual(answer.exampleAudio, [example])
        XCTAssertEqual(answer.otherAudio, [extra])
    }

    func testOrdinaryAnswersKeepTheirPresentationAndUnknownClips() throws {
        XCTAssertNil(CardPresentation.vocabularyAnswer(in: [CardPart(.text, "Use a context manager.")]))
        let pause = CardPart(.audio, "one-second.mp3", label: "_1sec.mp3")
        let parts = [CardPart(.text, "Meaning: Go\nExample: Go now."), pause]
        let vocabulary = try XCTUnwrap(CardPresentation.vocabularyAnswer(in: parts))
        XCTAssertEqual(vocabulary.otherAudio, [pause])
    }

    func testImportedVocabularyPromotesTheWordAndKeepsTheOriginalCard() throws {
        let record = CardRecord(
            deck: "4000 Essential English Words::1.Book",
            content: .init(
                front: [.init(.text, "4000 Essential English Words\n\narrive"), .init(.audio, "voice.mp3"), .init(.text, "əˈraɪv")],
                back: [.init(.text, "arrive"), .init(.image, "picture.jpg"), .init(.text, "To reach a place.")]
            )
        )
        let front = CardPresentation.front(of: record)
        let vocabulary = try XCTUnwrap(CardPresentation.vocabulary(in: front))
        XCTAssertEqual(vocabulary.word, "arrive")
        XCTAssertEqual(vocabulary.pronunciation, "əˈraɪv")
        XCTAssertEqual(CardPresentation.title(of: record), "arrive")
        XCTAssertEqual(CardPresentation.back(of: record).map(\.value), ["picture.jpg", "To reach a place."])
        XCTAssertEqual(record.content.front.first?.value, "4000 Essential English Words\n\narrive")
    }

    func testMediaOnlyPromptCanUseAnAnswerTitleInTheLibrary() {
        let record = CardRecord(
            deck: "Inglês::Extra",
            content: .init(
                front: [.init(.text, "Inglês::Extra"), .init(.image, "house.jpg")],
                back: [.init(.text, "Inglês::Extra\nhouse")]
            )
        )
        XCTAssertEqual(CardPresentation.front(of: record).map(\.value), ["house.jpg"])
        XCTAssertEqual(CardPresentation.title(of: record), "house")
        let matching = CardRecord(deck: "Python", content: .init(front: [.init(.text, "Python")], back: [.init(.text, "Linguagem")]))
        XCTAssertEqual(CardPresentation.front(of: matching).map(\.value), ["Python"])
    }
}
