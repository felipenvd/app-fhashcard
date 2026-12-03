import Foundation

struct AnkiTemplate {
    let question: String
    let answer: String
}

struct AnkiNoteType {
    var name: String
    var cloze: Bool
    var imageOcclusion: Bool = false
    var fields: [Int: String] = [:]
    var templates: [Int: AnkiTemplate] = [:]

    func render(fields values: [String], ordinal: Int, deck: String) -> (front: [CardPart], back: [CardPart])? {
        guard !imageOcclusion, let template = templates[cloze ? 0 : ordinal] else { return nil }
        var namedValues = [
            "Deck": AnkiMarkup.escape(deck),
            "Subdeck": AnkiMarkup.escape(deck.components(separatedBy: "::").last ?? deck)
        ]
        for (index, name) in fields where values.indices.contains(index) {
            namedValues[name] = values[index]
        }
        guard let front = AnkiMarkup.render(template.question, values: namedValues, clozeIndex: ordinal + 1, answer: false),
              let back = AnkiMarkup.render(template.answer, values: namedValues, clozeIndex: ordinal + 1, answer: true),
              !front.isEmpty, !back.isEmpty else { return nil }
        return (front, back)
    }
}

enum AnkiMarkup {
    private static let sections = try! NSRegularExpression(pattern: #"\{\{([#^])([^{}]+)\}\}((?:(?!\{\{[#^/]).)*)\{\{/\s*\2\s*\}\}"#, options: [.dotMatchesLineSeparators])
    private static let fields = try! NSRegularExpression(pattern: #"\{\{([^{}]+)\}\}"#)
    private static let clozes = try! NSRegularExpression(pattern: #"\{\{c(\d+)::((?:(?!::|\}\}).)*)(?:::((?:(?!\}\}).)*))?\}\}"#, options: [.dotMatchesLineSeparators])
    private static let entities = try! NSRegularExpression(pattern: #"&(#x[\da-fA-F]+|#\d+|[A-Za-z][A-Za-z0-9]+);"#)
    private static let tokens = try! NSRegularExpression(pattern: #"<(?:[^<>"']|"[^"]*"|'[^']*')+>|\[sound:[^\]\r\n]+\]"#, options: [.caseInsensitive])
    private static let src = try! NSRegularExpression(pattern: #"(?:^|\s)src\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+))"#, options: [.caseInsensitive])
    private static let alt = try! NSRegularExpression(pattern: #"(?:^|\s)alt\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+))"#, options: [.caseInsensitive])
    private static let nonContentMarkup = #"(?is)<!--.*?-->|<(script|style)\b[^>]*>.*?</\1\s*>"#
    private static let breaks = Set(["br", "p", "div", "li", "ul", "ol", "tr", "table", "h1", "h2", "h3", "hr"])
    private static let namedEntities = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ",
        "ndash": "–", "mdash": "—", "hellip": "…", "ldquo": "“", "rdquo": "”",
        "lsquo": "‘", "rsquo": "’", "times": "×", "divide": "÷", "minus": "−",
        "eacute": "é", "Eacute": "É", "agrave": "à", "aacute": "á", "Aacute": "Á",
        "atilde": "ã", "otilde": "õ", "acirc": "â", "ecirc": "ê", "ocirc": "ô",
        "iacute": "í", "oacute": "ó", "uacute": "ú", "ccedil": "ç", "deg": "°"
    ]

    static func render(_ template: String, values: [String: String], clozeIndex: Int, answer: Bool) -> [CardPart]? {
        var rendered = template.replacingOccurrences(of: nonContentMarkup, with: "", options: .regularExpression)
        guard rendered.range(of: #"<\s*(script|iframe|object|video)\b"#, options: [.regularExpression, .caseInsensitive]) == nil else { return nil }
        for _ in 0..<16 {
            let expanded = replace(sections, in: rendered) { match, source in
                let field = capture(match, 2, from: source).trimmingCharacters(in: .whitespacesAndNewlines)
                let positive = capture(match, 1, from: source) == "#"
                return positive == !(values[field] ?? "").isEmpty ? capture(match, 3, from: source) : ""
            }
            if rendered == expanded { break }
            rendered = expanded
        }
        var unsupported = false
        rendered = replace(fields, in: rendered) { match, source in
            let entry = capture(match, 1, from: source).trimmingCharacters(in: .whitespacesAndNewlines)
            if entry == "FrontSide" || entry.hasPrefix("!") { return "" }
            if let field = values[entry] { return field }

            let segments = entry.split(separator: ":", maxSplits: 1).map(String.init)
            if segments.count == 2, let value = values[segments[1]] {
                switch segments[0] {
                case "cloze":
                    let filled = replace(clozes, in: value) { deletion, text in
                        let isTarget = Int(capture(deletion, 1, from: text)) == clozeIndex
                        if !isTarget || answer { return capture(deletion, 2, from: text) }
                        let hint = capture(deletion, 3, from: text)
                        return hint.isEmpty ? "[…]" : "[\(hint)]"
                    }
                    if filled.contains("{{c") { unsupported = true }
                    return filled
                case "text":
                    return textOnly(value)
                case "type":
                    return answer ? textOnly(value) : ""
                default:
                    break
                }
            }
            unsupported = true
            return ""
        }
        return unsupported ? nil : parts(from: rendered)
    }

    static func mediaName(_ value: String) -> String? {
        let decoded = decode(value).trimmingCharacters(in: .whitespacesAndNewlines)
        let name = (decoded.removingPercentEncoding ?? decoded).precomposedStringWithCanonicalMapping
        guard !name.isEmpty, name != ".", name != "..", name.utf8.count < 512,
              !name.contains("/"), !name.contains("\\"), !name.contains(":"),
              !name.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { return nil }
        return name
    }

    static func escape(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    private static func textOnly(_ value: String) -> String {
        escape(CardContent.text(parts(from: value)))
    }

    private static func parts(from html: String) -> [CardPart] {
        let html = html.replacingOccurrences(of: nonContentMarkup, with: "", options: .regularExpression)
        let source = html as NSString
        var result: [CardPart] = []
        var pending = ""
        var cursor = 0
        func flush() {
            let text = decode(pending)
                .replacingOccurrences(of: #"[ \t\r]+"#, with: " ", options: .regularExpression)
                .replacingOccurrences(of: #" *\n *"#, with: "\n", options: .regularExpression)
                .replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { result.append(CardPart(.text, text)) }
            pending = ""
        }

        for match in tokens.matches(in: html, range: NSRange(location: 0, length: source.length)) {
            let tag = source.substring(with: match.range)
            pending += source.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
            cursor = NSMaxRange(match.range)

            if tag.lowercased().hasPrefix("[sound:") {
                flush()
                if let name = mediaName(String(tag.dropFirst(7).dropLast())) {
                    result.append(CardPart(.audio, name, label: name))
                }
                continue
            }

            let tagName = String(tag.dropFirst().drop(while: { $0 == "/" || $0.isWhitespace }).prefix(while: \.isLetter)).lowercased()
            if tagName == "img" || tagName == "audio" || tagName == "source" {
                if let raw = attribute(src, in: tag), let name = mediaName(raw) {
                    flush()
                    let label = attribute(alt, in: tag).map(decode) ?? name
                    result.append(CardPart(tagName == "img" ? .image : .audio, name, label: label))
                }
            } else if breaks.contains(tagName), !pending.hasSuffix("\n") {
                pending += "\n"
            }
        }

        pending += source.substring(from: cursor)
        flush()
        return result
    }

    private static func attribute(_ pattern: NSRegularExpression, in text: String) -> String? {
        let source = text as NSString
        guard let match = pattern.firstMatch(in: text, range: NSRange(location: 0, length: source.length)) else { return nil }
        return (1...3).first { match.range(at: $0).location != NSNotFound }.map { capture(match, $0, from: source) }
    }

    private static func decode(_ value: String) -> String {
        replace(entities, in: value) { match, source in
            let name = capture(match, 1, from: source)
            if name.hasPrefix("#") {
                let hexadecimal = name.lowercased().hasPrefix("#x")
                if let code = UInt32(name.dropFirst(hexadecimal ? 2 : 1), radix: hexadecimal ? 16 : 10),
                   let scalar = Unicode.Scalar(code), code != 0 { return String(scalar) }
            }
            return namedEntities[name] ?? source.substring(with: match.range)
        }
    }

    private static func replace(_ pattern: NSRegularExpression, in text: String, _ transform: (NSTextCheckingResult, NSString) -> String) -> String {
        let source = text as NSString
        let result = NSMutableString(string: text)
        for match in pattern.matches(in: text, range: NSRange(location: 0, length: source.length)).reversed() {
            result.replaceCharacters(in: match.range, with: transform(match, source))
        }
        return result as String
    }

    private static func capture(_ match: NSTextCheckingResult, _ index: Int, from text: NSString) -> String {
        let range = match.range(at: index)
        return range.location == NSNotFound ? "" : text.substring(with: range)
    }
}
