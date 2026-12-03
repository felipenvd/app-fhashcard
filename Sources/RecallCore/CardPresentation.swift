import Foundation

public enum CardPresentation {
    public struct VocabularyAnswer: Equatable, Sendable {
        public var meaning: String
        public var example: String
        public var images: [CardPart]
        public var meaningAudio: [CardPart] = []
        public var exampleAudio: [CardPart] = []
        public var otherAudio: [CardPart] = []
    }

    public static func front(of card: CardRecord) -> [CardPart] {
        withoutDeckHeading(card.content.front, deck: card.deck)
    }

    public static func back(of card: CardRecord) -> [CardPart] {
        let parts = withoutDeckHeading(card.content.back, deck: card.deck)
        guard let prompt = firstTextLine(front(of: card)), let first = parts.first, first.kind == .text,
              first.value.split(whereSeparator: \.isNewline).first.map(String.init) == prompt else { return parts }
        return removingFirstLine(from: parts) ?? parts
    }

    public static func title(of card: CardRecord) -> String {
        if let text = firstTextLine(front(of: card)) ?? firstTextLine(withoutDeckHeading(card.content.back, deck: card.deck)) {
            return text
        }
        let media = card.content.front + card.content.back
        if media.contains(where: { $0.kind == .image }) { return "Image Card" }
        if media.contains(where: { $0.kind == .audio }) { return "Audio Card" }
        return "Card"
    }

    public static func vocabulary(in parts: [CardPart]) -> (word: String, pronunciation: String)? {
        let text = parts.filter { $0.kind == .text }.map(\.value)
        let phonetic = CharacterSet(charactersIn: "əɪʊɑɔɛæɒɜʌɚɝθðʃʒŋɹɡˈˌː")
        guard text.count == 2, text.allSatisfy({ $0.count <= 60 && !$0.contains(where: \.isNewline) }),
              parts.contains(where: { $0.kind == .audio }),
              text[1].unicodeScalars.contains(where: phonetic.contains) else { return nil }
        return (text[0], text[1])
    }

    public static func vocabularyAnswer(in parts: [CardPart]) -> VocabularyAnswer? {
        let text = CardContent.text(parts).trimmingCharacters(in: .whitespacesAndNewlines)
        let heading = "Meaning:"
        guard text.hasPrefix(heading),
              let exampleLabel = text.range(of: #"(?m)^[ \t]*(?:→[ \t]*)?Example:[ \t]*"#, options: .regularExpression) else {
            return nil
        }

        let meaning = text[text.index(text.startIndex, offsetBy: heading.count)..<exampleLabel.lowerBound]
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let example = text[exampleLabel.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !meaning.isEmpty, !example.isEmpty else { return nil }

        var answer = VocabularyAnswer(meaning: meaning, example: example, images: parts.filter { $0.kind == .image })
        let clips = parts.filter { $0.kind == .audio }
        for (index, clip) in clips.enumerated() {
            switch clipRole(clip) {
            case .meaning: answer.meaningAudio.append(clip)
            case .example: answer.exampleAudio.append(clip)
            case .other:
                // The Anki template uses this file as a pause between its two recordings.
                if clip.label == "_1sec.mp3", index > 0, index + 1 < clips.count,
                   clipRole(clips[index - 1]) == .meaning, clipRole(clips[index + 1]) == .example { continue }
                answer.otherAudio.append(clip)
            }
        }
        return answer
    }

    private enum ClipRole {
        case meaning, example, other
    }

    private static func clipRole(_ clip: CardPart) -> ClipRole {
        let filename = ((clip.label ?? "") as NSString).deletingPathExtension.lowercased()
        if filename.hasSuffix("_meaning") { return .meaning }
        if filename.hasSuffix("_example") { return .example }
        return .other
    }

    private static func firstTextLine(_ parts: [CardPart]) -> String? {
        for part in parts where part.kind == .text {
            if let line = part.value.components(separatedBy: .newlines).lazy
                .map({ $0.trimmingCharacters(in: .whitespaces) }).first(where: { !$0.isEmpty }) { return line }
        }
        return nil
    }

    private static func withoutDeckHeading(_ parts: [CardPart], deck: String) -> [CardPart] {
        let components = deck.components(separatedBy: "::")
        let headings = Set((1...components.count).flatMap { length in
            let path = components.prefix(length)
            return [path.joined(separator: "::"), path.joined(separator: " › ")]
        })
        var content = parts
        while let first = content.first, first.kind == .text,
              let line = first.value.components(separatedBy: .newlines).first?.trimmingCharacters(in: .whitespaces),
              headings.contains(line), let remainder = removingFirstLine(from: content) {
            content = remainder
        }
        return content
    }

    private static func removingFirstLine(from parts: [CardPart]) -> [CardPart]? {
        guard var text = parts.first, text.kind == .text else { return nil }
        var result = Array(parts.dropFirst())
        text.value = text.value.components(separatedBy: .newlines).dropFirst().joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.value.isEmpty { result.insert(text, at: 0) }
        return result.isEmpty ? nil : result
    }
}
