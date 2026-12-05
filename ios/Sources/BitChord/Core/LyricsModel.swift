import Foundation

// Lyrics as the Android app models them (data/lyrics/LyricLine.kt): lines,
// and on the word-synced sources each word with its own stretch of the song,
// split into syllables where Apple split it. Times are milliseconds.

/// One separately timed piece of a word: characters `startChar..<endChar`,
/// sung from `startMs` to `endMs`.
struct LyricSyllable: Hashable {
    var startMs: Int
    var endMs: Int
    var startChar: Int
    var endChar: Int

    /// In order, end to end and covering the whole `length`-character word.
    /// Empty when there is nothing to split: one syllable is just the word.
    static func normalized(_ parts: [LyricSyllable], length: Int) -> [LyricSyllable] {
        let usable = parts
            .filter { $0.endChar > $0.startChar && $0.startChar < length }
            .sorted { $0.startChar < $1.startChar }
        guard usable.count >= 2 else { return [] }
        return usable.enumerated().map { index, part in
            LyricSyllable(
                startMs: part.startMs,
                endMs: max(part.startMs, part.endMs),
                startChar: index == 0 ? 0 : part.startChar,
                endChar: index + 1 < usable.count ? usable[index + 1].startChar : length
            )
        }
    }
}

/// One word of a line, with the stretch of the song it is sung over.
struct LyricWord: Hashable {
    var startMs: Int
    var endMs: Int
    var text: String
    var syllables: [LyricSyllable] = []

    var length: Int { text.count }

    /// How many of the word's characters have been sung at `positionMs`, as a
    /// fraction. Each syllable fills its own characters over its own time.
    func charsSung(at positionMs: Double) -> Double {
        let count = Double(length)
        if positionMs <= Double(startMs) { return 0 }
        if positionMs >= Double(endMs) { return count }
        if syllables.isEmpty {
            let span = Double(max(endMs - startMs, 1))
            return (positionMs - Double(startMs)) / span * count
        }
        for syllable in syllables {
            if positionMs < Double(syllable.startMs) { return Double(syllable.startChar) }
            if positionMs < Double(syllable.endMs) {
                let span = Double(max(syllable.endMs - syllable.startMs, 1))
                let through = (positionMs - Double(syllable.startMs)) / span
                return Double(syllable.startChar) + through * Double(syllable.endChar - syllable.startChar)
            }
        }
        return count
    }

    /// Words held long enough get the letter-by-letter swell (`GrowingWord`).
    var canGrow: Bool {
        let count = length
        if count == 0 || count > 7 { return false }
        if text.contains("-") || text.unicodeScalars.contains(where: { $0.isBlockScript || $0.isJoinedScript }) {
            return false
        }
        let held = endMs - startMs
        switch count {
        case 1: return held >= 1_100
        case 2...3: return held >= 1_360 + (count - 2) * 140
        case 4: return held >= 1_050
        default: return held >= 900 && held >= count * 200
        }
    }
}

/// Which side of the panel a line is sung from (duets).
enum LyricAlignment: Hashable { case start, end }

/// One synced line. A blank `text` is an instrumental break.
struct LyricLine: Identifiable, Hashable {
    var id = 0
    var timeMs: Int
    var text: String
    var words: [LyricWord] = []
    /// The line's own end, where a line-synced provider states one.
    var sungUntilMs: Int? = nil
    /// The answering vocal, drawn under the lead on its own clock.
    var background: [LyricLine] = []
    var alignment: LyricAlignment = .start

    init(timeMs: Int, text: String, words: [LyricWord] = [], sungUntilMs: Int? = nil,
         background: LyricLine? = nil, alignment: LyricAlignment = .start) {
        self.timeMs = timeMs
        self.text = text
        self.words = words
        self.sungUntilMs = sungUntilMs
        self.background = background.map { [$0] } ?? []
        self.alignment = alignment
    }

    /// Seconds, for the player.
    var time: Double { Double(timeMs) / 1000 }
    var isGap: Bool { text.isEmpty }
    var isWordSynced: Bool { !words.isEmpty }
    var backing: LyricLine? { background.first }
    var hasKnownEnd: Bool { !words.isEmpty || sungUntilMs != nil }

    /// When the last word finishes, or the stated end, or the start.
    var endMs: Int {
        let lead = words.last?.endMs ?? sungUntilMs ?? timeMs
        return max(lead, backing?.endMs ?? lead)
    }

    /// The span over which anything on the line moves.
    var animatesFromMs: Int { min(timeMs, words.first?.startMs ?? timeMs) }
    var animatesUntilMs: Int {
        let settled = words.last.map { $0.endMs + Int(LyricMotion.riseMs) } ?? endMs
        let grown = words.filter(\.canGrow).map { GrowingWord($0).restsAtMs }.max() ?? Int.min
        return max(endMs, settled, grown, backing?.animatesUntilMs ?? Int.min)
    }

    /// How far word `index` has lifted, 0...1 times its height (Apple's rise).
    func wordLift(_ index: Int, at positionMs: Double) -> Double {
        guard words.indices.contains(index) else { return 0 }
        let word = words[index]
        let riseMs = min(max(Double(word.endMs - word.startMs), LyricMotion.riseMinMs), LyricMotion.riseMs)
        let rising = min(max((positionMs - Double(word.startMs)) / riseMs, 0), 1)
        let falling = min(max(1 - (positionMs - Double(word.endMs)) / LyricMotion.riseMs, 0), 1)
        return LyricMotion.liftHeight(word) * LyricMotion.smooth(min(rising, falling))
    }

    /// How far through `text` the singing has got, in characters. Within a
    /// word it follows the word's syllables; the space after a word fills
    /// over the pause before the next one.
    func revealedChars(at positionMs: Double) -> Double {
        let count = text.count
        if words.isEmpty { return positionMs >= Double(timeMs) ? Double(count) : 0 }
        var offset = text.startIndex
        for (index, word) in words.enumerated() {
            let range = text.range(of: word.text, range: offset..<text.endIndex)
            let start = range.map { text.distance(from: text.startIndex, to: $0.lowerBound) }
                ?? text.distance(from: text.startIndex, to: offset)
            let end = start + word.length
            if positionMs < Double(word.startMs) { return Double(start) }
            if positionMs < Double(word.endMs) { return Double(start) + word.charsSung(at: positionMs) }
            if index + 1 < words.count, positionMs < Double(words[index + 1].startMs) {
                let next = words[index + 1]
                let pause = Double(max(next.startMs - word.endMs, 1))
                let through = (positionMs - Double(word.endMs)) / pause
                return Double(end) + through * Double(min(1, count - end))
            }
            offset = range?.upperBound ?? offset
        }
        return Double(count)
    }
}

/// The timings of the motion (LyricLine.kt's constants).
enum LyricMotion {
    static let riseMs = 700.0
    static let riseMinMs = 250.0

    static func smooth(_ t: Double) -> Double { t * t * (3 - 2 * t) }

    /// Patter barely leaves the line; a carried note goes all the way up.
    static func liftHeight(_ word: LyricWord) -> Double {
        let held = Double(word.endMs - word.startMs)
        let through = min(max((held - 150) / (900 - 150), 0), 1)
        return 0.25 + 0.75 * smooth(through)
    }
}

/// A word held long enough to swell letter by letter, the movement travelling
/// along it (LyricLine.kt's GrowingWord, same constants).
struct GrowingWord {
    let startMs: Int
    let endMs: Int
    let restsAtMs: Int
    private let scalePeak: [Double]
    private let shiftPeak: [Double]
    private let risePeak: [Double]
    private let bloomPeak: [Double]

    struct Growth {
        var scale = 1.0
        /// Lean away from the middle of the word, in ems.
        var shift = 0.0
        /// Lift, in multiples of the ordinary sung-word rise.
        var rise = 0.0
        var bloom = 0.0
    }

    private static let stagger = 0.09
    private static let span = 1.5
    private static let growIn = 0.25
    private static let growHold = 0.30
    private static let growOut = 0.75
    private static let rest = 1.0
    private static let trim = 0.98
    private static let ceiling = 0.1

    init(_ word: LyricWord) {
        startMs = word.startMs
        endMs = word.endMs
        let chars = word.length
        let held = Double(max(endMs - startMs, 1))
        var earned = min(max((held - 400) / (3_000 - 400), 0), 1)
        earned = earned * earned * earned
        let decay = GrowingWord.decayRate(chars, held)
        let bloomPace = min(1.1, held / 1_500)
        let bloomSpread = chars <= 3 ? 0.85 : (chars >= 6 ? 1.1 : 1)
        let base = chars <= 3 ? 0.05 : 0.04
        let liftPace = min(max(held / 2_000, 0.3), 1)
        var scales: [Double] = [], shifts: [Double] = [], rises: [Double] = [], blooms: [Double] = []
        for i in 0..<max(chars, 0) {
            let place = chars > 1 ? Double(i) / Double(chars - 1) : 0
            let reach = earned * (1 - place * decay)
            let scale = 1 + base + reach * 0.08
            scales.append(scale * GrowingWord.trim)
            blooms.append((0.35 + reach * 0.45) * bloomPace * bloomSpread)
            rises.append(((scale - 1) / GrowingWord.ceiling) * liftPace)
            let centre = (Double(i) + 0.5) / Double(chars)
            shifts.append((centre - 0.5) * 2 * (scale - 1) * (25.0 / 34.0) * GrowingWord.trim)
        }
        scalePeak = scales
        shiftPeak = shifts
        risePeak = rises
        bloomPeak = blooms
        let last = Double(max(chars - 1, 0)) * GrowingWord.stagger + GrowingWord.span
        restsAtMs = startMs + Int(held * last)
    }

    func sample(_ charIndex: Int, at positionMs: Double) -> Growth {
        guard scalePeak.indices.contains(charIndex) else { return Growth() }
        let span = Double(max(endMs - startMs, 1))
        let elapsed = positionMs - Double(startMs) - Double(charIndex) * span * GrowingWord.stagger
        let phase = min(max(elapsed / (span * GrowingWord.span), 0), 1)
        let peak = scalePeak[charIndex]
        var out = Growth()
        if elapsed < 0 { return out }
        if phase < GrowingWord.growIn {
            let t = LyricMotion.smooth(phase / GrowingWord.growIn)
            out.scale = 1 + (peak - 1) * t
            out.shift = shiftPeak[charIndex] * t
            out.rise = risePeak[charIndex] * t
            out.bloom = bloomPeak[charIndex] * t
        } else if phase < GrowingWord.growHold {
            out.scale = peak
            out.shift = shiftPeak[charIndex]
            out.rise = risePeak[charIndex]
            out.bloom = bloomPeak[charIndex]
        } else if phase < GrowingWord.growOut {
            let t = LyricMotion.smooth((phase - GrowingWord.growHold) / (GrowingWord.growOut - GrowingWord.growHold))
            out.scale = peak + (1 - peak) * t
            out.shift = shiftPeak[charIndex] * (1 - t)
            out.rise = risePeak[charIndex] + (GrowingWord.rest - risePeak[charIndex]) * t
            out.bloom = bloomPeak[charIndex] * (1 - t)
        } else {
            out.rise = GrowingWord.rest
        }
        return out
    }

    private static func decayRate(_ length: Int, _ held: Double) -> Double {
        let long = length > 5
        let quick = held < 1_200
        guard long || quick else { return 0 }
        var strength = 0.0
        if long { strength += min(Double(length - 5) / 5, 1) * 0.4 }
        if quick {
            let short = max(0, 1 - (held - 800) / 400)
            strength += short * (length > 3 ? 0.3 : 0.1)
        }
        return min(strength, 0.7)
    }
}

extension Unicode.Scalar {
    var isBlockScript: Bool {
        (0x4E00...0x9FFF).contains(value) || (0x3040...0x309F).contains(value)
            || (0x30A0...0x30FF).contains(value) || (0xAC00...0xD7AF).contains(value)
    }
    var isJoinedScript: Bool { (0x0590...0x08FF).contains(value) }
    var isUnspacedScript: Bool {
        (0x3400...0x9FFF).contains(value) || (0x3040...0x30FF).contains(value)
            || (0x3000...0x303F).contains(value) || (0xFF00...0xFFEF).contains(value)
            || (0x0E00...0x0E7F).contains(value)
    }
}

// MARK: - Shaping a parsed list

/// A timed run of text as a provider wrote it, spacing and all.
struct TimedRun {
    let startMs: Int
    let endMs: Int
    let raw: String
}

enum LyricShaping {
    /// Joins syllable runs into words: a run with no space before it carries
    /// on the word before (SyllableRuns.kt).
    static func words(from runs: [TimedRun], spacingIsExplicit: Bool = false) -> [LyricWord] {
        let glue = spacingIsExplicit || runs.contains { $0.raw.contains(where: \.isWhitespace) }
        var words: [LyricWord] = []
        var current = ""
        var parts: [LyricSyllable] = []
        var start = 0
        var end = 0

        func flush() {
            if !current.isEmpty {
                words.append(LyricWord(startMs: start, endMs: max(start, end), text: current,
                                       syllables: LyricSyllable.normalized(parts, length: current.count)))
            }
            current = ""
            parts = []
        }

        for run in runs {
            let content = run.raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if content.isEmpty { flush(); continue }
            let firstRaw = run.raw.first!
            let joins = glue && !current.isEmpty && !firstRaw.isWhitespace
                && !(current.unicodeScalars.last?.isUnspacedScript ?? false)
                && !(content.unicodeScalars.first?.isUnspacedScript ?? false)
            if !joins { flush() }
            if current.isEmpty {
                start = run.startMs
                end = run.startMs
            }
            let from = current.count
            current += content
            let runEnd = max(run.startMs, run.endMs)
            parts.append(LyricSyllable(startMs: run.startMs, endMs: runEnd, startChar: from, endChar: current.count))
            end = max(end, runEnd)
            if !glue || run.raw.last!.isWhitespace { flush() }
        }
        flush()
        return words
    }

    static let minGapMs = 4_000

    /// A break marker for the intro and for every silence of 4 s or more (LyricGaps.kt).
    static func withInstrumentalGaps(_ lines: [LyricLine]) -> [LyricLine] {
        guard let first = lines.first else { return lines }
        var out: [LyricLine] = []
        if first.timeMs >= minGapMs { out.append(LyricLine(timeMs: 0, text: "")) }
        for (index, line) in lines.enumerated() {
            out.append(line)
            guard index + 1 < lines.count, line.hasKnownEnd else { continue }
            let silence = lines[index + 1].timeMs - line.endMs
            if silence >= minGapMs && line.endMs > line.timeMs {
                out.append(LyricLine(timeMs: line.endMs, text: ""))
            }
        }
        return out
    }

    /// A trailing "(ooh)" split off the lead so it draws underneath (BackgroundVocals.kt).
    static func withBackgroundVocals(_ lines: [LyricLine]) -> [LyricLine] {
        lines.map { line in
            guard line.backing == nil, !line.isGap, let open = bracketStart(line.text) else { return line }
            let chars = Array(line.text)
            let lead = String(chars[..<open]).trimmingCharacters(in: .whitespaces)
            let backing = String(chars[open...]).trimmingCharacters(in: .whitespaces)
            guard !lead.isEmpty, backing.contains(where: { $0.isLetter || $0.isNumber }) else { return line }
            var copy = line
            if line.words.isEmpty {
                copy.text = lead
                copy.background = [LyricLine(timeMs: line.timeMs, text: backing, sungUntilMs: line.sungUntilMs)]
                return copy
            }
            var at = 0
            var split: Int?
            for (index, word) in line.words.enumerated() {
                if at == open { split = index; break }
                if at > open { break }
                at += word.length + 1
            }
            guard let split, split > 0 else { return line }
            let backingWords = Array(line.words[split...])
            copy.text = lead
            copy.words = Array(line.words[..<split])
            copy.background = [LyricLine(timeMs: backingWords[0].startMs, text: backing, words: backingWords)]
            return copy
        }
    }

    private static func bracketStart(_ text: String) -> Int? {
        guard text.hasSuffix(")") else { return nil }
        let chars = Array(text)
        var depth = 0
        for index in chars.indices.reversed() {
            if chars[index] == ")" { depth += 1 }
            if chars[index] == "(" {
                depth -= 1
                if depth == 0 { return index > 0 ? index : nil }
            }
        }
        return nil
    }

    /// Duet sides from each line's singer (LyricAlignments.kt).
    static func alignments(_ singers: [String?], types: [String: String]) -> [LyricAlignment] {
        var left = true
        var lastVoice: String?
        var rightward = 0
        var placed = 0
        let sides: [LyricAlignment] = singers.map { singer in
            guard let singer, !singer.isEmpty else { return .start }
            let type = types[singer] ?? (singer == "v1000" ? "group" : singer == "v2000" ? "other" : "person")
            placed += 1
            if type == "group" { return .start }
            if lastVoice == nil {
                left = type != "other"
            } else if singer != lastVoice {
                left.toggle()
            }
            lastVoice = singer
            if !left { rightward += 1 }
            return left ? .start : .end
        }
        guard placed > 0, Double(rightward) / Double(placed) >= 0.85 else { return sides }
        return sides.map { $0 == .start ? .end : .start }
    }

    /// Final pass every source gets: backing vocals split, ids numbered.
    static func finished(_ lines: [LyricLine]) -> [LyricLine] {
        withBackgroundVocals(lines).enumerated().map { index, line in
            var copy = line
            copy.id = index
            return copy
        }
    }

    /// KuGou and QQ's "纯音乐，请欣赏": an instrumental, not lyrics.
    static func isInstrumentalNotice(_ lines: [LyricLine]) -> Bool {
        let sung = lines.map { $0.text.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return !sung.isEmpty && sung.allSatisfy { $0.range(of: "纯音乐.*欣赏", options: .regularExpression) != nil }
    }
}

// MARK: - Search names

extension String {
    /// A YouTube title as a lyrics database indexed it: credits and upload
    /// labels off, version words ("Live", "Remix") kept (LyricsQuery.kt).
    var forLyricsSearch: String {
        var name = self
        let patterns = [
            #"\s*[(\[]\s*(feat|ft|featuring|with)\b[^)\]]*[)\]]"#,
            #"\s+(feat|ft|featuring)\.?\s+.*$"#,
            #"\s*[(\[]\s*(official\s*)?(music\s*)?(video|audio|visuali[sz]er|lyrics?\s*video|lyrics?|m/?v|hd|hq|4k|full\s*song)\s*[)\]]"#,
            #"\s*[(\[]\s*official\s*[)\]]"#,
        ]
        for pattern in patterns {
            name = name.replacingOccurrences(of: pattern, with: " ", options: [.regularExpression, .caseInsensitive])
        }
        name = name.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
            .trimmingCharacters(in: CharacterSet(charactersIn: ",-–—"))
            .trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? trimmingCharacters(in: .whitespaces) : name
    }

    /// " - Topic" off an auto-generated channel name.
    var artistForLyricsSearch: String {
        var name = self
        if name.hasSuffix(" - Topic") { name = String(name.dropLast(8)) }
        name = name.trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? trimmingCharacters(in: .whitespaces) : name
    }
}
