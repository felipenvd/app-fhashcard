import AppKit
import AVFoundation
import Foundation
import RecallCore
import XCTest

final class LibraryFlowTests: XCTestCase {
    private struct Expected: Decodable {
        struct Timing: Decodable { var next_day_at: Int }
        var time: Timing
        var cards: [[Int]]
        var ratings: Int
    }

    private func package(_ name: String) throws -> URL {
        try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: "apkg", subdirectory: "Fixtures"))
    }

    private func expectations() throws -> Expected {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "expected", withExtension: "json", subdirectory: "Fixtures"))
        return try JSONDecoder().decode(Expected.self, from: Data(contentsOf: url))
    }

    private func nowAndCalendar(_ expected: Expected) -> (Date, Calendar) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: -10_800)!
        let firstCard = expected.cards.first?[0] ?? expected.time.next_day_at * 1_000
        return (Date(timeIntervalSince1970: Double(firstCard) / 1_000 + 1), calendar)
    }

    func testBothAnkiPackageVersionsKeepDatesRatingsAndMedia() throws {
        let expected = try expectations()
        let (now, calendar) = nowAndCalendar(expected)
        for name in ["modern", "legacy"] {
            let preview = try AnkiImporter.prepare(package(name), now: now, calendar: calendar)
            defer { preview.discard() }
            XCTAssertEqual(preview.cards.count, 7, name)
            XCTAssertEqual(preview.decks, ["Verificação", "Verificação::Português"], name)
            XCTAssertEqual(preview.historyCount, expected.ratings, name)
            XCTAssertTrue(preview.unsupported.isEmpty, name)
            XCTAssertTrue(preview.missingMedia.isEmpty, name)
            XCTAssertEqual(preview.mediaFiles.count, 2, name)

            let dated = try XCTUnwrap(preview.cards.first { CardContent.text($0.content.front).contains("Coração") })
            XCTAssertEqual(CardContent.text(dated.content.front), "Coração & imagem")
            XCTAssertEqual(dated.content.tags, ["referência"])
            XCTAssertEqual(dated.schedule.due?.timeIntervalSince1970, Double(expected.time.next_day_at - 86_400))

            let deferred = try XCTUnwrap(preview.cards.first { CardContent.text($0.content.front) == "Amanhã" })
            XCTAssertEqual(deferred.schedule.due?.timeIntervalSince1970, Double(expected.time.next_day_at + 2 * 86_400))
            let clozes = preview.cards.filter { CardContent.text($0.content.front).contains("Uma ") }
            XCTAssertEqual(clozes.count, 2)
            XCTAssertTrue(clozes.contains { CardContent.text($0.content.front) == "Uma [dica] e outra." })
            XCTAssertTrue(clozes.contains { CardContent.text($0.content.front) == "Uma lacuna e […]." })
            XCTAssertTrue(preview.cards.contains { $0.schedule.suspended && CardContent.text($0.content.front) == "Verso" })
            let relearning = try XCTUnwrap(preview.cards.first { $0.schedule.stage == .relearning })
            let due = try XCTUnwrap(expected.cards.first { $0[1] == 3 }?[3])
            XCTAssertEqual(relearning.schedule.due?.timeIntervalSince1970, Double(due))
            XCTAssertEqual(relearning.history.map(\.rating), [4, 1])

            let image = try XCTUnwrap(dated.content.front.first { $0.kind == .image })
            let audio = try XCTUnwrap(dated.content.back.first { $0.kind == .audio })
            XCTAssertNotNil(NSImage(contentsOf: try XCTUnwrap(preview.mediaFiles[image.value])))
            let player = try AVAudioPlayer(contentsOf: XCTUnwrap(preview.mediaFiles[audio.value]))
            XCTAssertGreaterThan(player.duration, 0)
        }
    }

    func testAnkiReportsMissingMediaAndProgress() throws {
        let missingMedia = try AnkiImporter.prepare(package("missing-media"))
        defer { missingMedia.discard() }
        XCTAssertEqual(missingMedia.missingMedia, ["sálvia.png", "exemplo.wav"])
        XCTAssertGreaterThan(missingMedia.historyCount, 0)

        let missingProgress = try AnkiImporter.prepare(package("no-progress"))
        defer { missingProgress.discard() }
        XCTAssertEqual(missingProgress.scheduledCount, 0)
        XCTAssertEqual(missingProgress.historyCount, 0)
        XCTAssertEqual(missingProgress.mediaFiles.count, 2)
    }

    @MainActor
    func testImportReviewReopenBackupAndRestore() throws {
        let expected = try expectations()
        let (now, calendar) = nowAndCalendar(expected)
        let stage = try AnkiImporter.prepare(package("modern"), now: now, calendar: calendar)
        defer { stage.discard() }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let original = root.appendingPathComponent("original")
        let backup = root.appendingPathComponent("same-progress.relembra")
        var studiedID: UUID?

        do {
            let library = try LibraryStore(directory: original)
            XCTAssertEqual(try library.insert(stage.cards, decks: stage.decks, media: stage.mediaFiles), 7)
            let queue = try StudyPlanner.queue(library.records(), now: now, calendar: calendar)
            XCTAssertEqual(queue.due.count, 1)
            XCTAssertEqual(queue.new.count, 3)
            var reviewed = try XCTUnwrap(queue.due.first)
            studiedID = reviewed.id
            let previous = reviewed.schedule.due
            let choice = try XCTUnwrap(StudyPlanner.choices(for: reviewed, now: now)[.good])
            XCTAssertGreaterThan(try XCTUnwrap(choice.schedule.due), now)
            try library.update(reviewed.id, schedule: choice.schedule, history: reviewed.history + [choice.event])
            XCTAssertEqual(try library.records().first { $0.id == reviewed.id }?.history.last?.rating, 3)
            try library.update(reviewed.id, schedule: reviewed.schedule, history: reviewed.history)
            XCTAssertEqual(try library.records().first { $0.id == reviewed.id }?.schedule.due, previous)
            try library.update(reviewed.id, schedule: choice.schedule, history: reviewed.history + [choice.event])
            reviewed.content.front.insert(CardPart(.text, "Edição local"), at: 0)
            try library.change(reviewed)
            let repeated = try AnkiImporter.prepare(package("legacy"), now: now, calendar: calendar)
            defer { repeated.discard() }
            XCTAssertEqual(try library.insert(repeated.cards, decks: repeated.decks, media: repeated.mediaFiles), 0)
            XCTAssertEqual(try library.records().first { $0.id == reviewed.id }?.content.front.first?.value, "Edição local")
        }

        do {
            let library = try LibraryStore(directory: original)
            XCTAssertEqual(try library.records().first { $0.id == studiedID }?.history.last?.rating, 3)
            try LibraryBackup.save(cards: library.records(), decks: library.decks(), media: library.media, to: backup)
            let restored = try LibraryBackup.read(backup)
            defer { restored.discard() }
            let destination = try LibraryStore(directory: root.appendingPathComponent("restore"))
            XCTAssertEqual(try destination.insert(restored.cards, decks: restored.decks, media: restored.mediaFiles), 7)
            let card = try XCTUnwrap(destination.records().first { $0.id == studiedID })
            let media = (card.content.front + card.content.back).filter { $0.kind != .text }
            XCTAssertEqual(media.count, 2)
            XCTAssertTrue(media.allSatisfy { destination.media.url(for: $0) != nil })
            XCTAssertEqual(card.content.front.first?.value, "Edição local")
            XCTAssertEqual(card.history.last?.rating, 3)
        }
    }

    @MainActor
    func testDeckResetStartsSchedulingOverWithoutLosingHistoryOrMedia() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = try LibraryStore(directory: directory)
        let now = Date(timeIntervalSince1970: 1_800_036_000)
        let event = ReviewEvent(date: now.addingTimeInterval(-60), rating: 3, interval: 10, previousInterval: 5)
        let attachment = try library.media.save(Data([1]), as: "example.png", kind: .image)
        let content = CardContent(front: [.init(.text, "Question"), attachment], back: [.init(.text, "Answer")], tags: ["tag"])
        let schedule = Schedule(stage: .review, due: now, interval: 10, repetitions: 4, lapses: 1,
                                lastReview: event.date, stability: 9, difficulty: 4)
        let root = CardRecord(deck: "English", source: "anki:test", content: content, schedule: schedule, history: [event])
        var suspendedSchedule = schedule
        suspendedSchedule.suspended = true
        let suspended = CardRecord(deck: "English::Book 1", content: content, schedule: suspendedSchedule, history: [event])
        let new = CardRecord(deck: "English::Book 2", content: content)
        let unrelated = CardRecord(deck: "English Vocabulary", content: content, schedule: schedule, history: [event])
        XCTAssertEqual(try library.insert([root, suspended, new, unrelated], decks: []), 4)

        XCTAssertEqual(try library.resetStudySchedule(in: "English"), 2)
        XCTAssertEqual(try library.resetStudySchedule(in: "English"), 0)
        let persisted = try LibraryStore(directory: directory)
        let cards = try persisted.records()
        let restarted = try XCTUnwrap(cards.first { $0.id == root.id })
        XCTAssertEqual(restarted.schedule, Schedule())
        XCTAssertEqual(restarted.history.map(\.date), [event.date])
        XCTAssertEqual(restarted.history.map(\.rating), [event.rating])
        XCTAssertEqual(restarted.source, root.source)
        XCTAssertEqual(restarted.content.front, content.front)
        XCTAssertEqual(restarted.content.back, content.back)
        XCTAssertEqual(restarted.content.tags, content.tags)
        XCTAssertNotNil(persisted.media.url(for: attachment))
        XCTAssertEqual(cards.first { $0.id == suspended.id }?.schedule, Schedule(suspended: true))
        XCTAssertEqual(cards.first { $0.id == unrelated.id }?.schedule, schedule)

        let queue = StudyPlanner.queue(cards, now: now, deck: "English")
        XCTAssertTrue(queue.due.isEmpty)
        XCTAssertEqual(Set(queue.new.map(\.id)), [root.id, new.id])
        let fresh = try XCTUnwrap(StudyPlanner.choices(for: new, now: now)[.good])
        let afterReset = try XCTUnwrap(StudyPlanner.choices(for: restarted, now: now)[.good])
        XCTAssertEqual(afterReset.schedule, fresh.schedule)
        XCTAssertTrue(afterReset.event.firstStudy)
    }

    @MainActor
    func testFailedImportDoesNotAlterTheLibrary() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try LibraryStore(directory: root)
        let existing = CardRecord(deck: "Original", content: .init(front: [.init(.text, "Pergunta")], back: [.init(.text, "Resposta")]))
        XCTAssertEqual(try library.insert([existing], decks: [existing.deck]), 1)
        let missing = root.appendingPathComponent("missing.apkg")
        XCTAssertThrowsError(try AnkiImporter.prepare(missing))
        let key = MediaStorage.key(for: Data([0, 1]), name: "a.png")
        let failing = CardRecord(deck: "Falha", content: .init(front: [.init(.image, key)], back: [.init(.text, "Resposta")]))
        XCTAssertThrowsError(try library.insert([failing], decks: [failing.deck], media: [key: missing]))
        XCTAssertEqual(try library.records().map(\.id), [existing.id])
        XCTAssertEqual(try library.decks(), ["Original"])
    }
}
