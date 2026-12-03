@testable import RecallCore
import XCTest

final class AnkiMarkupTests: XCTestCase {
    func testTypingTemplateShowsAnswerOnlyOnBackAndKeepsAttachments() throws {
        let common = """
            <div>{{Deck}}</div>
            <script>document.title = "{{Deck}}";</script>
            {{IMG}}
            {{type:English}}
            """
        let template = AnkiTemplate(question: common, answer: common + "\n{{Audio}}")
        let type = AnkiNoteType(
            name: "Vocabulário", cloze: false,
            fields: [0: "IMG", 1: "English", 2: "Audio"],
            templates: [0: template]
        )
        let card = try XCTUnwrap(type.render(
            fields: ["<img src=\"tree.png\">", "oak &amp; elm", "[sound:tree.mp3]"],
            ordinal: 0, deck: "Inglês <1>"
        ))
        XCTAssertEqual(CardContent.text(card.front), "Inglês <1>")
        XCTAssertTrue(CardContent.text(card.back).contains("oak & elm"))
        XCTAssertTrue(card.front.contains { $0.kind == .image && $0.value == "tree.png" })
        XCTAssertTrue(card.back.contains { $0.kind == .audio && $0.value == "tree.mp3" })
    }
}
