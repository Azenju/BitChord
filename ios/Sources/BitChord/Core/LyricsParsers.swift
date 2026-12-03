import Foundation

// The wire formats the lyric providers answer in (LrcLib.kt, EnhancedLrc.kt,
// ProviderLyrics.kt, TtmlLyrics.kt): plain LRC, word-stamped LRC, QQ/NetEase
// karaoke lines, and Apple Music's TTML.

enum LRC {
    private static let stamp = try! NSRegularExpression(pattern: #"\[(\d{1,3}):(\d{2})(?:[.:](\d{1,3}))?\]"#)
    private static let wordStamp = #"<\d{1,3}:\d{2}[.:]\d{2,3}>"#

    static func ms(_ minutes: String, _ seconds: String, _ fraction: String) -> Int {
        let fractionMs: Int
        switch fraction.count {
        case 1: fractionMs = (Int(fraction) ?? 0) * 100
        case 2: fractionMs = (Int(fraction) ?? 0) * 10
        case 3: fractionMs = Int(fraction) ?? 0
        default: fractionMs = 0
        }
        return (Int(minutes) ?? 0) * 60_000 + (Int(seconds) ?? 0) * 1_000 + fractionMs
    }

    /// Line-synced LRC. `[00:12.00][00:45.00]Chorus` is sung at each stamp.
    static func parse(_ lrc: String) -> [LyricLine] {
        var all: [LyricLine] = []
        for raw in lrc.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            let ns = line as NSString
            var stamps: [Int] = []
            var cursor = 0
            while let match = stamp.firstMatch(in: line, range: NSRange(location: cursor, length: ns.length - cursor)),
                  ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
                    .trimmingCharacters(in: .whitespaces).isEmpty {
                let fraction = match.range(at: 3).location == NSNotFound ? "" : ns.substring(with: match.range(at: 3))
                stamps.append(ms(ns.substring(with: match.range(at: 1)), ns.substring(with: match.range(at: 2)), fraction))
                cursor = match.range.location + match.range.length
            }
            guard !stamps.isEmpty else { continue }
            let text = ns.substring(from: cursor)
                .replacingOccurrences(of: wordStamp, with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespaces)
            for time in stamps { all.append(LyricLine(timeMs: time, text: Entities.decode(text))) }
        }
        all.sort { $0.timeMs < $1.timeMs }
        // A stamp with no words closes the line before it: keep it as a break
        // only when the silence is long enough to show.
        let kept = all.enumerated().filter { index, line in
            guard line.isGap, index + 1 < all.count else { return true }
            return all[index + 1].timeMs - line.timeMs >= LyricShaping.minGapMs
        }.map(\.element)
        guard let first = kept.first else { return kept }
        if !first.isGap && first.timeMs >= LyricShaping.minGapMs {
            return [LyricLine(timeMs: 0, text: "")] + kept
        }
        return kept
    }
}

/// `[00:12.34]<00:12.34>word <00:12.80>word`: word stamps inside LRC lines.
enum EnhancedLRC {
    private static let line = try! NSRegularExpression(pattern: #"^\[(\d{1,3}):(\d{2})[.:](\d{2,3})\](.*)$"#)
    private static let word = try! NSRegularExpression(pattern: #"<(\d{1,3}):(\d{2})[.:](\d{2,3})>([^<]*)"#)

    /// Empty when nothing carries word stamps, so the caller can fall back.
    static func parse(_ lrc: String) -> [LyricLine] {
        struct Row { let timeMs: Int; let words: [(Int, String)]; let plain: String }
        var rows: [Row] = []
        for raw in lrc.components(separatedBy: .newlines) {
            let text = raw.trimmingCharacters(in: .whitespaces)
            let ns = text as NSString
            guard let match = line.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) else { continue }
            let body = ns.substring(with: match.range(at: 4))
            let bodyNS = body as NSString
            let words = word.matches(in: body, range: NSRange(location: 0, length: bodyNS.length)).map { hit in
                (LRC.ms(bodyNS.substring(with: hit.range(at: 1)), bodyNS.substring(with: hit.range(at: 2)),
                        bodyNS.substring(with: hit.range(at: 3))),
                 bodyNS.substring(with: hit.range(at: 4)))
            }
            rows.append(Row(
                timeMs: LRC.ms(ns.substring(with: match.range(at: 1)), ns.substring(with: match.range(at: 2)),
                               ns.substring(with: match.range(at: 3))),
                words: words,
                plain: body.trimmingCharacters(in: .whitespaces)
            ))
        }
        rows.sort { $0.timeMs < $1.timeMs }
        guard rows.contains(where: { !$0.words.isEmpty }) else { return [] }

        var out: [LyricLine] = []
        for (index, row) in rows.enumerated() {
            if row.words.isEmpty {
                let text = Entities.decode(row.plain)
                if !text.isEmpty { out.append(LyricLine(timeMs: row.timeMs, text: text)) }
                continue
            }
            let lineEnd = index + 1 < rows.count ? rows[index + 1].timeMs : row.words.last!.0 + 800
            let runs = row.words.enumerated().map { i, entry in
                TimedRun(startMs: entry.0, endMs: i + 1 < row.words.count ? row.words[i + 1].0 : lineEnd,
                         raw: Entities.decode(entry.1))
            }
            let words = LyricShaping.words(from: runs)
            guard let first = words.first else { continue }
            out.append(LyricLine(timeMs: min(row.timeMs, first.startMs),
                                 text: words.map(\.text).joined(separator: " "), words: words))
        }
        return LyricShaping.withInstrumentalGaps(out)
    }
}

/// QQ/QRC and NetEase YRC: `[start,duration](start,duration)syllable…`.
enum KaraokeLRC {
    private static let line = try! NSRegularExpression(pattern: #"^\[(\d{1,8}),(\d{1,8})\](.*)$"#)
    private static let prefixWord = try! NSRegularExpression(pattern: #"\((\d{1,8}),(\d{1,8})(?:,\d{1,8})?\)([^()]*)"#)
    private static let suffixWord = try! NSRegularExpression(pattern: #"([^()]*)\((\d{1,8}),(\d{1,8})(?:,\d{1,8})?\)"#)
    private static let wordTime = #"\(\d{1,8},\d{1,8}(?:,\d{1,8})?\)"#

    private static func content(_ raw: String) -> String {
        guard let range = raw.range(of: #"LyricContent\s*=\s*"[^"]*""#, options: [.regularExpression, .caseInsensitive]) else {
            return raw
        }
        let found = String(raw[range])
        guard let open = found.firstIndex(of: "\"") else { return raw }
        return Entities.decode(String(found[found.index(after: open)...].dropLast()))
    }

    static func looksLike(_ raw: String) -> Bool {
        content(raw).components(separatedBy: .newlines).contains { text in
            let trimmed = text.trimmingCharacters(in: .whitespaces)
            let ns = trimmed as NSString
            guard let match = line.firstMatch(in: trimmed, range: NSRange(location: 0, length: ns.length)) else { return false }
            let body = ns.substring(with: match.range(at: 3))
            let range = NSRange(location: 0, length: (body as NSString).length)
            return prefixWord.firstMatch(in: body, range: range) != nil || suffixWord.firstMatch(in: body, range: range) != nil
        }
    }

    static func parse(_ raw: String) -> [LyricLine] {
        var out: [LyricLine] = []
        for text in content(raw).components(separatedBy: .newlines) {
            let trimmed = text.trimmingCharacters(in: .whitespaces)
            let ns = trimmed as NSString
            guard let match = line.firstMatch(in: trimmed, range: NSRange(location: 0, length: ns.length)) else { continue }
            let lineStart = Int(ns.substring(with: match.range(at: 1))) ?? 0
            let lineDuration = Int(ns.substring(with: match.range(at: 2))) ?? 0
            let body = ns.substring(with: match.range(at: 3))
            let bodyNS = body as NSString
            let range = NSRange(location: 0, length: bodyNS.length)
            func run(_ text: Int, _ start: Int, _ duration: Int, _ hit: NSTextCheckingResult) -> TimedRun {
                let begin = Int(bodyNS.substring(with: hit.range(at: start))) ?? 0
                return TimedRun(startMs: begin, endMs: begin + (Int(bodyNS.substring(with: hit.range(at: duration))) ?? 0),
                                raw: Entities.decode(bodyNS.substring(with: hit.range(at: text))))
            }
            let prefixed = LyricShaping.words(from: prefixWord.matches(in: body, range: range).map { run(3, 1, 2, $0) })
            let suffixed = LyricShaping.words(from: suffixWord.matches(in: body, range: range).map { run(1, 2, 3, $0) })
            let words = prefixed.map(\.length).reduce(0, +) >= suffixed.map(\.length).reduce(0, +) ? prefixed : suffixed
            guard let first = words.first else { continue }
            let plain = Entities.decode(body.replacingOccurrences(of: wordTime, with: "", options: .regularExpression))
                .trimmingCharacters(in: .whitespaces)
            guard !plain.isEmpty else { continue }
            out.append(LyricLine(timeMs: min(lineStart, first.startMs), text: plain, words: words,
                                 sungUntilMs: lineDuration > 0 ? lineStart + lineDuration : nil))
        }
        return LyricShaping.withInstrumentalGaps(out.sorted { $0.timeMs < $1.timeMs })
    }
}

enum Entities {
    static func decode(_ text: String) -> String {
        guard text.contains("&") else { return text }
        var out = text
        for (pattern, radix) in [(#"&#x([0-9a-fA-F]+);"#, 16), (#"&#(\d+);"#, 10)] {
            while let range = out.range(of: pattern, options: .regularExpression) {
                let token = out[range]
                let digits = token.drop(while: { $0 == "&" || $0 == "#" || $0 == "x" }).dropLast()
                let scalar = UInt32(digits, radix: radix).flatMap { Unicode.Scalar($0) }
                out.replaceSubrange(range, with: scalar.map { String(Character($0)) } ?? "")
            }
        }
        return out
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&amp;", with: "&")
    }
}

// MARK: - TTML

/// A small XML reader, enough for TTML: elements, attributes and text.
/// Doctypes and entities that point elsewhere are never resolved.
final class XMLNode {
    let name: String
    let attributes: [String: String]
    var children: [XMLNode] = []
    /// Set on text nodes only.
    let text: String?

    init(name: String, attributes: [String: String] = [:], text: String? = nil) {
        self.name = name
        self.attributes = attributes
        self.text = text
    }

    var isText: Bool { text != nil }
    var textContent: String { text ?? children.map(\.textContent).joined() }

    /// The attribute by qualified name, else by its local name under any prefix.
    func attribute(_ qualified: String) -> String? {
        if let value = attributes[qualified], !value.isEmpty { return value }
        let local = qualified.split(separator: ":").last.map(String.init) ?? qualified
        for (key, value) in attributes where key == local || key.hasSuffix(":" + local) {
            return value
        }
        return nil
    }

    var localName: String { name.split(separator: ":").last.map(String.init) ?? name }

    func descendants(_ local: String) -> [XMLNode] {
        var out: [XMLNode] = []
        for child in children where !child.isText {
            if child.localName == local { out.append(child) }
            out += child.descendants(local)
        }
        return out
    }

    static func parse(_ source: String) -> XMLNode? {
        let chars = Array(source.unicodeScalars)
        var i = 0
        let root = XMLNode(name: "#document")
        var stack = [root]

        func starts(_ s: String) -> Bool {
            let scalars = Array(s.unicodeScalars)
            guard i + scalars.count <= chars.count else { return false }
            for (offset, c) in scalars.enumerated() where chars[i + offset] != c { return false }
            return true
        }
        func skip(past marker: String) {
            while i < chars.count && !starts(marker) { i += 1 }
            i = min(i + marker.unicodeScalars.count, chars.count)
        }
        func string(_ from: Int, _ to: Int) -> String {
            var s = String.UnicodeScalarView()
            s.append(contentsOf: chars[from..<to])
            return String(s)
        }

        while i < chars.count {
            if chars[i] != "<" {
                let start = i
                while i < chars.count && chars[i] != "<" { i += 1 }
                stack.last!.children.append(XMLNode(name: "#text", text: Entities.decode(string(start, i))))
                continue
            }
            if starts("<!--") { skip(past: "-->"); continue }
            if starts("<![CDATA[") {
                i += 9
                let start = i
                skip(past: "]]>")
                stack.last!.children.append(XMLNode(name: "#text", text: string(start, max(start, i - 3))))
                continue
            }
            if starts("<?") || starts("<!") { skip(past: ">"); continue }
            if starts("</") {
                i += 2
                let start = i
                while i < chars.count && chars[i] != ">" { i += 1 }
                let name = string(start, i).trimmingCharacters(in: .whitespaces)
                i += 1
                if let index = stack.lastIndex(where: { $0.name == name }), index > 0 {
                    stack.removeSubrange(index...)
                }
                continue
            }
            // An opening tag.
            i += 1
            let nameStart = i
            while i < chars.count && !CharacterSet.whitespacesAndNewlines.contains(chars[i])
                    && chars[i] != ">" && chars[i] != "/" { i += 1 }
            let name = string(nameStart, i)
            var attributes: [String: String] = [:]
            var selfClosing = false
            while i < chars.count {
                let c = chars[i]
                if c == ">" { i += 1; break }
                if c == "/" { selfClosing = true; i += 1; continue }
                if CharacterSet.whitespacesAndNewlines.contains(c) { i += 1; continue }
                let keyStart = i
                while i < chars.count && chars[i] != "=" && chars[i] != ">" && chars[i] != "/"
                        && !CharacterSet.whitespacesAndNewlines.contains(chars[i]) { i += 1 }
                let key = string(keyStart, i)
                while i < chars.count && CharacterSet.whitespacesAndNewlines.contains(chars[i]) { i += 1 }
                guard i < chars.count, chars[i] == "=" else { attributes[key] = ""; continue }
                i += 1
                while i < chars.count && CharacterSet.whitespacesAndNewlines.contains(chars[i]) { i += 1 }
                guard i < chars.count else { break }
                let quote = chars[i]
                if quote == "\"" || quote == "'" {
                    i += 1
                    let valueStart = i
                    while i < chars.count && chars[i] != quote { i += 1 }
                    attributes[key] = Entities.decode(string(valueStart, i))
                    i += 1
                } else {
                    let valueStart = i
                    while i < chars.count && chars[i] != ">" && !CharacterSet.whitespacesAndNewlines.contains(chars[i]) { i += 1 }
                    attributes[key] = string(valueStart, i)
                }
            }
            let node = XMLNode(name: name, attributes: attributes)
            stack.last!.children.append(node)
            if !selfClosing { stack.append(node) }
        }
        return root.children.isEmpty ? nil : root
    }
}

/// Apple Music's TTML: a `<p>` per line, a `<span>` per syllable, backing
/// vocals in `ttm:role="x-bg"` spans, duets as `ttm:agent`.
enum TTML {
    private enum Piece {
        case text(String)
        case timed(String, Int, Int)
    }

    static func parse(_ source: String) -> [LyricLine] {
        guard let document = XMLNode.parse(source) else { return [] }
        var types: [String: String] = [:]
        for agent in document.descendants("agent") {
            if let id = agent.attribute("xml:id"), let type = agent.attributes["type"], !type.isEmpty {
                types[id] = type
            }
        }
        var sung: [(LyricLine, String?)] = []
        for paragraph in document.descendants("p") {
            guard let line = lineFrom(paragraph) else { continue }
            sung.append((line, paragraph.attribute("ttm:agent")))
        }
        sung.sort { $0.0.timeMs < $1.0.timeMs }
        let sides = LyricShaping.alignments(sung.map(\.1), types: types)
        let lines = sung.enumerated().map { index, entry -> LyricLine in
            var line = entry.0
            line.alignment = sides[index]
            return line
        }
        return LyricShaping.withInstrumentalGaps(lines)
    }

    static func time(_ value: String?) -> Int? {
        guard let raw = value?.trimmingCharacters(in: .whitespaces), !raw.isEmpty else { return nil }
        if raw.hasSuffix("ms") { return Double(raw.dropLast(2)).map { Int($0) } }
        let stripped = raw.hasSuffix("s") ? String(raw.dropLast()) : raw
        let parts = stripped.split(separator: ":").map { Double($0) }
        guard !parts.contains(where: { $0 == nil }) else { return nil }
        let values = parts.compactMap { $0 }
        let seconds: Double
        switch values.count {
        case 1: seconds = values[0]
        case 2: seconds = values[0] * 60 + values[1]
        case 3: seconds = values[0] * 3600 + values[1] * 60 + values[2]
        default: return nil
        }
        return Int((seconds * 1000).rounded())
    }

    private static func lineFrom(_ paragraph: XMLNode) -> LyricLine? {
        var pieces: [Piece] = []
        var backingPieces: [Piece] = []
        collect(paragraph, into: &pieces, backing: &backingPieces, inBacking: false)
        let words = merge(pieces)
        let backingWords = merge(backingPieces)
        let backing = backingWords.first.map {
            LyricLine(timeMs: $0.startMs, text: backingWords.map(\.text).joined(separator: " "), words: backingWords)
        }
        if words.isEmpty {
            // Line-synced TTML: a stamped <p> with bare text.
            let text = paragraph.textContent.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let begin = time(paragraph.attribute("begin")), !text.isEmpty else { return nil }
            let end = time(paragraph.attribute("end")).flatMap { $0 > begin ? $0 : nil }
            return LyricLine(timeMs: begin, text: text, sungUntilMs: end)
        }
        let begin = time(paragraph.attribute("begin")) ?? words[0].startMs
        return LyricLine(timeMs: min(begin, words[0].startMs), text: words.map(\.text).joined(separator: " "),
                         words: words, background: backing)
    }

    private static func collect(_ node: XMLNode, into out: inout [Piece], backing: inout [Piece], inBacking: Bool) {
        for child in node.children {
            if let text = child.text {
                if !text.isEmpty {
                    if inBacking { backing.append(.text(text)) } else { out.append(.text(text)) }
                }
                continue
            }
            let role = child.attribute("ttm:role") ?? ""
            if role == "x-translation" || role == "x-roman" { continue }
            let toBacking = inBacking || role == "x-bg"
            if let begin = time(child.attribute("begin")), let end = time(child.attribute("end")), !hasTimedChild(child) {
                let piece = Piece.timed(child.textContent, begin, end)
                if toBacking { backing.append(piece) } else { out.append(piece) }
            } else {
                collect(child, into: &out, backing: &backing, inBacking: toBacking)
            }
        }
    }

    private static func hasTimedChild(_ node: XMLNode) -> Bool {
        node.children.contains { !$0.isText && ($0.attribute("begin") != nil || hasTimedChild($0)) }
    }

    private static func merge(_ pieces: [Piece]) -> [LyricWord] {
        var words: [LyricWord] = []
        var current = ""
        var syllables: [LyricSyllable] = []
        var start = 0
        var end = 0
        var timed = false

        func flush() {
            let text = current.trimmingCharacters(in: .whitespacesAndNewlines)
            current = ""
            if !text.isEmpty && timed {
                words.append(LyricWord(startMs: start, endMs: end, text: text,
                                       syllables: LyricSyllable.normalized(syllables, length: text.count)))
            }
            syllables = []
            timed = false
        }

        for piece in pieces {
            switch piece {
            case .text(let text):
                if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    flush()
                } else if timed {
                    current += text
                }
            case .timed(let raw, let begin, let finish):
                guard !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
                if raw.first!.isWhitespace { flush() }
                if current.isEmpty { start = begin }
                let from = current.count
                current += raw.trimmingCharacters(in: .whitespacesAndNewlines)
                syllables.append(LyricSyllable(startMs: begin, endMs: finish, startChar: from, endChar: current.count))
                end = finish
                timed = true
                if raw.last!.isWhitespace { flush() }
            }
        }
        flush()
        return words
    }
}

// MARK: - Whatever a provider sent

enum ProviderLyrics {
    private static let contentKeys = [
        "ttml", "ttmlContent", "lyrics", "lrc", "content", "text",
        "plainLyrics", "syncedLyrics", "line", "lines", "lyric",
        "data", "result", "response",
    ]

    /// TTML, karaoke LRC, word-stamped LRC, LRC or plain text, however wrapped.
    static func parse(_ raw: String) -> [LyricLine]? {
        guard var content = unwrap(raw) else { return nil }
        if content.range(of: "&lt;tt", options: .caseInsensitive) != nil {
            content = Entities.decode(content)
        }
        let lines: [LyricLine]
        if content.range(of: #"<tt(\s|>)"#, options: [.regularExpression, .caseInsensitive]) != nil
            || content.range(of: "http://www.w3.org/ns/ttml", options: .caseInsensitive) != nil {
            lines = TTML.parse(content)
        } else if KaraokeLRC.looksLike(content) {
            lines = KaraokeLRC.parse(content)
        } else if content.trimmingCharacters(in: .whitespaces).hasPrefix("<") {
            lines = []
        } else {
            let enhanced = EnhancedLRC.parse(content)
            if !enhanced.isEmpty {
                lines = enhanced
            } else {
                let lrc = LRC.parse(content)
                lines = lrc.isEmpty ? plain(content) : lrc
            }
        }
        return lines.contains(where: { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }) ? lines : nil
    }

    static func plain(_ content: String) -> [LyricLine] {
        if content.range(of: #"(?i)\b(lyrics? (not found|unavailable)|error)\b"#, options: .regularExpression) != nil {
            return []
        }
        return content.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && $0.range(of: #"^\[[A-Za-z]+:.*\]$"#, options: .regularExpression) == nil }
            .map { LyricLine(timeMs: 0, text: $0) }
    }

    /// Providers wrap the same string in one or two JSON envelopes.
    static func unwrap(_ raw: String) -> String? {
        var value = raw.replacingOccurrences(of: "\u{FEFF}", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasPrefix("```") {
            var lines = value.components(separatedBy: .newlines).dropFirst()
            if lines.last?.trimmingCharacters(in: .whitespaces) == "```" { lines = lines.dropLast() }
            value = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard !value.isEmpty else { return nil }
        guard let data = value.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else { return value }
        let extracted = extract(json)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return extracted?.isEmpty == false ? extracted : nil
    }

    private static func extract(_ element: Any) -> String? {
        if element is NSNull { return nil }
        if let text = element as? String {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if let data = trimmed.data(using: .utf8),
               let nested = try? JSONSerialization.jsonObject(with: data),
               nested is [Any] || nested is [String: Any] {
                return extract(nested)
            }
            return trimmed
        }
        if let array = element as? [Any] {
            let joined = array.compactMap(extract).joined(separator: "\n")
            return joined.trimmingCharacters(in: .whitespaces).isEmpty ? nil : joined
        }
        if let object = element as? [String: Any] {
            if Addon.jsonBool(object["isError"]) == true || Addon.jsonBool(object["ok"]) == false { return nil }
            if let error = object["error"], !(error is NSNull) {
                if let flag = Addon.jsonBool(error), flag == false {
                } else if let text = error as? String, text.isEmpty {
                } else {
                    return nil
                }
            }
            for key in contentKeys {
                if let value = object[key], let found = extract(value) { return found }
            }
            if let metadata = object["metadata"] as? [String: Any], let found = extract(metadata) { return found }
            if let words = object["words"] { return extract(words) }
        }
        return nil
    }
}
