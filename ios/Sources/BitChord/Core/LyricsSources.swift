import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The databases the lyrics lookup can ask, in the Android app's default
/// priority (LyricsSource.kt). Hidden ones and Genius are not ported.
enum LyricsSource: String, CaseIterable, Identifiable, Codable {
    case lrcRed, biniLyrics, betterLyrics, betterLyricsPortato, lyricsPlus, unison, youtubeMusic, kugou, lrclib

    var id: String { rawValue }

    var label: String {
        switch self {
        case .lrcRed: "lrc.red"
        case .biniLyrics: "BiniLyrics"
        case .betterLyrics: "BetterLyrics"
        case .betterLyricsPortato: "BetterLyrics Portato"
        case .lyricsPlus: "LyricsPlus"
        case .unison: "Unison"
        case .youtubeMusic: "YouTube Music"
        case .kugou: "KuGou"
        case .lrclib: "LRCLIB"
        }
    }

    var detail: String {
        switch self {
        case .lrcRed: "Minutage Apple par enregistrement, syllabe par syllabe"
        case .biniLyrics: "Le même minutage Apple, trouvé par l'enregistrement"
        case .betterLyrics: "Minutage Apple Music, mot par mot"
        case .betterLyricsPortato: "Minutage karaoké de QQ Music"
        case .lyricsPlus: "Syllabe par syllabe, sur des miroirs communautaires"
        case .unison: "Proposées par les auditeurs"
        case .youtubeMusic: "L'onglet Paroles du titre en cours"
        case .kugou: "Ligne par ligne, fort hors du catalogue anglais"
        case .lrclib: "Ligne par ligne, toujours en ligne"
        }
    }

    var wordSynced: Bool {
        switch self {
        case .youtubeMusic, .kugou, .lrclib: false
        default: true
        }
    }

    /// A saved order brought up to date: new sources slot in after the one
    /// declared before them.
    static func ordered(_ saved: [LyricsSource]) -> [LyricsSource] {
        var result: [LyricsSource] = []
        for source in saved where !result.contains(source) { result.append(source) }
        for (index, source) in allCases.enumerated() where !result.contains(source) {
            let before = allCases[..<index].last { result.contains($0) }
            let at = before.flatMap { result.firstIndex(of: $0) }.map { $0 + 1 } ?? 0
            result.insert(source, at: at)
        }
        return result
    }
}

/// What the player asks for: the track, and where it was found.
struct LyricsQuery {
    var videoId: String
    var title: String
    var artist: String
    var album: String?
    var durationMs: Int
}

enum LyricsHTTP {
    static let agent = "BitChord iOS"

    /// Body of a successful GET, or nil for any failure. Short deadline: a
    /// lyric arriving after the second chorus is no use.
    static func get(_ url: URL?, accept: String = "application/json") async -> String? {
        guard let url else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 6
        request.setValue(agent, forHTTPHeaderField: "User-Agent")
        request.setValue(accept, forHTTPHeaderField: "Accept")
        guard let result = try? await URLSession.shared.data(for: request),
              let http = result.1 as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { return nil }
        return String(data: result.0, encoding: .utf8)
    }

    static func url(_ base: String, _ query: [(String, String?)]) -> URL? {
        let items = query.compactMap { key, value -> String? in
            guard let value, !value.isEmpty else { return nil }
            return "\(encode(key))=\(encode(value))"
        }
        return URL(string: items.isEmpty ? base : "\(base)?\(items.joined(separator: "&"))")
    }

    static func encode(_ value: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }

    static func json(_ body: String?) -> Any? {
        guard let data = body?.data(using: .utf8) else { return nil }
        return try? JSONSerialization.jsonObject(with: data)
    }
}

/// One cache per lookup, so two sources after the same document fetch it once.
actor LyricsDocuments {
    private var inFlight: [String: Task<String?, Never>] = [:]

    func get(_ url: String) async -> String? {
        if let task = inFlight[url] { return await task.value }
        let task = Task { await LyricsHTTP.get(URL(string: url), accept: "*/*") }
        inFlight[url] = task
        return await task.value
    }
}

// MARK: - Providers

/// Apple TTML filed by ISRC, and its search to find the ISRC (LrcRed.kt).
enum LrcRed {
    struct Hit { var isrc: String?; var title: String?; var artist: String?; var duration: Double? }

    static func documentURL(_ isrc: String) -> String? {
        let code = isrc.trimmingCharacters(in: .whitespaces).uppercased()
        guard code.range(of: #"^[A-Z]{2}[A-Z0-9]{3}\d{7}$"#, options: .regularExpression) != nil else { return nil }
        return "https://lrc.red/s/\(code).ttml"
    }

    static func lyrics(_ query: LyricsQuery, isrc: String?, documents: LyricsDocuments) async -> [LyricLine]? {
        let known = isrc.flatMap(documentURL)
        if let known, let lines = await document(known, documents) { return lines }
        guard let body = await LyricsHTTP.get(LyricsHTTP.url("https://lrc.red/search.json", [("q", "\(query.title) \(query.artist)")])),
              let hits = (LyricsHTTP.json(body) as? [String: Any])?["hits"] as? [[String: Any]] else { return nil }
        let parsed = hits.map {
            Hit(isrc: $0["isrc"] as? String, title: $0["title"] as? String, artist: $0["artist"] as? String,
                duration: Addon.number($0["duration"]))
        }
        guard let hit = best(parsed, query), let url = hit.isrc.flatMap(documentURL), url != known else { return nil }
        return await document(url, documents)
    }

    private static func document(_ url: String, _ documents: LyricsDocuments) async -> [LyricLine]? {
        guard let body = await documents.get(url) else { return nil }
        let lines = TTML.parse(body)
        return lines.isEmpty ? nil : lines
    }

    /// Same core title, same version words, a shared artist, within 3 s.
    static func best(_ hits: [Hit], _ query: LyricsQuery) -> Hit? {
        let wantedTitle = core(query.title)
        let wantedVersion = version(query.title)
        let wantedArtists = artists(query.artist)
        let seconds = Double(query.durationMs) / 1000
        func distance(_ hit: Hit) -> Double {
            query.durationMs > 0 && hit.duration != nil ? abs(hit.duration! - seconds) : 0
        }
        return hits.filter { hit in
            guard let name = hit.title, hit.isrc.flatMap(documentURL) != nil else { return false }
            return core(name) == wantedTitle && version(name) == wantedVersion
                && (wantedArtists.isEmpty || !artists(hit.artist ?? "").isDisjoint(with: wantedArtists))
                && distance(hit) <= 3
        }.min { distance($0) < distance($1) }
    }

    private static let bracketed = #"[(\[][^)\]]*[)\]]"#
    private static let versionWords: Set<String> = [
        "live", "remix", "remixed", "mix", "acoustic", "unplugged", "instrumental",
        "karaoke", "cappella", "acapella", "demo", "edit", "version", "cover",
        "sped", "slowed", "reverb", "nightcore", "lofi", "orchestral", "extended",
    ]

    private static func core(_ title: String) -> String {
        let stripped = title.replacingOccurrences(of: bracketed, with: " ", options: .regularExpression)
        let head = stripped.components(separatedBy: " - ").first ?? stripped
        let value = normalized(head)
        return value.isEmpty ? normalized(title) : value
    }

    private static func version(_ title: String) -> Set<String> {
        var extras = ""
        var search = title.startIndex..<title.endIndex
        while let range = title.range(of: bracketed, options: .regularExpression, range: search) {
            extras += " " + String(title[range])
            search = range.upperBound..<title.endIndex
        }
        if let dash = title.range(of: " - ") { extras += " " + String(title[dash.upperBound...]) }
        return Set(normalized(extras).split(separator: " ").map(String.init).filter { versionWords.contains($0) })
    }

    private static func artists(_ artist: String) -> Set<String> {
        let separators = #"\s*(?:,|&|;|/|\s+and\s+|\s+x\s+|\s+with\s+|\s+feat\.?\s+|\s+ft\.?\s+)\s*"#
        let parts = artist.replacingOccurrences(of: separators, with: "\u{1}", options: [.regularExpression, .caseInsensitive])
            .split(separator: "\u{1}").map { normalized(String($0)) }.filter { !$0.isEmpty }
        return Set(parts)
    }

    static func normalized(_ value: String) -> String {
        let folded = value.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        let mapped = String(folded.map { $0.isLetter || $0.isNumber ? $0 : " " })
        return mapped.split(separator: " ").joined(separator: " ")
    }
}

/// Identifies the recording (its ISRC) and links its TTML (BiniLyrics.kt).
enum BiniLyrics {
    struct Hit { var isrc: String?; var lyricsURL: String? }

    static func identify(_ query: LyricsQuery) async -> Hit? {
        let url = LyricsHTTP.url("https://lyrics-api.binimum.org/", [
            ("track", query.title), ("artist", query.artist), ("album", query.album),
            ("duration", query.durationMs > 0 ? String(query.durationMs / 1000) : nil),
        ])
        guard let body = await LyricsHTTP.get(url),
              let results = (LyricsHTTP.json(body) as? [String: Any])?["results"] as? [[String: Any]] else { return nil }
        let hits = results.map {
            LrcRed.Hit(isrc: $0["isrc"] as? String, title: $0["track_name"] as? String,
                       artist: $0["artist_name"] as? String, duration: Addon.number($0["duration"]))
        }
        guard let match = LrcRed.best(hits, query),
              let raw = results.first(where: { ($0["isrc"] as? String) == match.isrc }) else { return nil }
        return Hit(isrc: raw["isrc"] as? String, lyricsURL: raw["lyricsUrl"] as? String)
    }

    static func lyrics(for hit: Hit, documents: LyricsDocuments) async -> [LyricLine]? {
        guard let url = hit.lyricsURL, !url.isEmpty, let body = await documents.get(url) else { return nil }
        let lines = TTML.parse(body)
        return lines.isEmpty ? nil : lines
    }
}

/// Apple Music TTML, keyless, by title/artist/duration (BetterLyrics.kt).
enum BetterLyrics {
    static func lyrics(_ query: LyricsQuery, portato: Bool) async -> [LyricLine]? {
        let base = portato ? "https://lyrics-api.boidu.dev/qq/getLyrics" : "https://lyrics-api.boidu.dev/getLyrics"
        let url = LyricsHTTP.url(base, [
            ("s", query.title), ("a", query.artist),
            ("d", query.durationMs >= 1000 ? String(query.durationMs / 1000) : nil), ("al", query.album),
        ])
        guard let body = await LyricsHTTP.get(url) else { return nil }
        return ProviderLyrics.parse(body)
    }
}

/// The YouLy+ backend on community mirrors; the first one to answer wins (LyricsPlus.kt).
enum LyricsPlus {
    private static let mirrors = [
        "https://lyricsplus.prjktla.my.id",
        "https://lyricsplus.atomix.one",
        "https://lyricsplus.binimum.org",
        "https://lyricsplus.prjktla.workers.dev",
        "https://lyricsplus-seven.vercel.app",
        "https://lyrics-plus-backend.vercel.app",
    ]

    static func lyrics(_ query: LyricsQuery, isrc: String?) async -> [LyricLine]? {
        await withTaskGroup(of: [LyricLine]?.self) { group in
            for host in mirrors {
                group.addTask { await fetch(host, query, isrc) }
            }
            for await found in group {
                if let found, !found.isEmpty {
                    group.cancelAll()
                    return found
                }
            }
            return nil
        }
    }

    private static func fetch(_ host: String, _ query: LyricsQuery, _ isrc: String?) async -> [LyricLine]? {
        let url = LyricsHTTP.url("\(host)/v2/lyrics/get", [
            ("title", query.title), ("artist", query.artist),
            ("duration", query.durationMs >= 1000 ? String(query.durationMs / 1000) : nil),
            ("album", query.album), ("isrc", isrc),
        ])
        guard let json = LyricsHTTP.json(await LyricsHTTP.get(url)) as? [String: Any] else { return nil }
        let lines = parse(json)
        return lines.isEmpty ? nil : lines
    }

    static func parse(_ json: [String: Any]) -> [LyricLine] {
        let rows = (json["lyrics"] as? [[String: Any]]) ?? []
        var sung: [(LyricLine, Any?)] = []
        for row in rows {
            guard let start = Addon.number(row["time"]).map({ Int($0) }) else { continue }
            let runs: [TimedRun] = ((row["syllabus"] as? [[String: Any]]) ?? []).compactMap { syllable in
                guard let text = syllable["text"] as? String, let time = Addon.number(syllable["time"]) else { return nil }
                return TimedRun(startMs: Int(time), endMs: Int(time + (Addon.number(syllable["duration"]) ?? 0)), raw: text)
            }
            let words = LyricShaping.words(from: runs, spacingIsExplicit: true)
            if let first = words.first {
                sung.append((LyricLine(timeMs: min(start, first.startMs), text: words.map(\.text).joined(separator: " "),
                                       words: words), row["element"]))
            } else if let text = (row["text"] as? String)?.trimmingCharacters(in: .whitespaces), !text.isEmpty {
                let duration = Addon.number(row["duration"]).map { Int($0) } ?? 0
                sung.append((LyricLine(timeMs: start, text: text, sungUntilMs: duration > 0 ? start + duration : nil),
                             row["element"]))
            }
        }
        sung.sort { $0.0.timeMs < $1.0.timeMs }
        var types: [String: String] = [:]
        if let agents = (json["metadata"] as? [String: Any])?["agents"] as? [String: Any] {
            for (id, agent) in agents {
                if let type = (agent as? [String: Any])?["type"] as? String { types[id] = type }
            }
        }
        let singers = sung.map { ($0.1 as? [String: Any])?["singer"] as? String }
        let sides = LyricShaping.alignments(singers, types: types)
        let lines = sung.enumerated().map { index, entry -> LyricLine in
            var line = entry.0
            let tags = (entry.1 as? [Any])?.compactMap { $0 as? String } ?? []
            line.alignment = sides[index] == .end || tags.contains("opposite") || tags.contains("right") ? .end : .start
            return line
        }
        return LyricShaping.withInstrumentalGaps(lines)
    }
}

/// Contributed lyrics, TTML or LRC (Unison.kt).
enum Unison {
    static func lyrics(_ query: LyricsQuery) async -> [LyricLine]? {
        let url = LyricsHTTP.url("https://unison.boidu.dev/lyrics", [
            ("song", query.title), ("artist", query.artist), ("album", query.album),
            ("duration", query.durationMs >= 1000 ? String(query.durationMs / 1000) : nil),
        ])
        guard let json = LyricsHTTP.json(await LyricsHTTP.get(url)) as? [String: Any],
              Addon.jsonBool(json["success"]) == true,
              let data = json["data"] as? [String: Any],
              let text = data["lyrics"] as? String, !text.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        let lines: [LyricLine]
        if (data["format"] as? String)?.lowercased() == "ttml" {
            lines = TTML.parse(text)
        } else if (data["syncType"] as? String)?.lowercased() == "plain" {
            lines = ProviderLyrics.plain(text)
        } else {
            let enhanced = EnhancedLRC.parse(text)
            lines = enhanced.isEmpty ? LRC.parse(text) : enhanced
        }
        return lines.isEmpty ? nil : lines
    }
}

/// The Lyrics tab of the playing video; timed when asked as the Android
/// Music app (YouTubeLyrics.kt).
enum YouTubeMusicLyrics {
    static func lyrics(_ videoId: String) async -> [LyricLine]? {
        guard videoId.range(of: #"^[A-Za-z0-9_-]{11}$"#, options: .regularExpression) != nil,
              let next = try? await InnerTube.shared.next(videoId: videoId) else { return nil }
        let tabs = JSONWalk.collect(next, "tabRenderer")
        let lyricsTab = tabs.first { tab in
            strings(tab).contains { $0.caseInsensitiveCompare("Lyrics") == .orderedSame || $0.caseInsensitiveCompare("Paroles") == .orderedSame }
        } ?? (tabs.count > 1 ? tabs[1] : nil)
        guard let endpoint = lyricsTab.flatMap({ JSONWalk.collect($0, "browseEndpoint").first }),
              let browseId = endpoint.s("browseId") else { return nil }
        let params = endpoint.s("params")
        if let mobile = try? await InnerTube.shared.browseMobile(browseId, params: params) {
            if let timed = timed(mobile) { return timed }
            if let plain = plain(mobile) { return plain }
        }
        if let web = try? await InnerTube.shared.browseLyrics(browseId, params: params) { return plain(web) }
        return nil
    }

    static func timed(_ page: JSON) -> [LyricLine]? {
        guard let data = findArray(page, "timedLyricsData") else { return nil }
        let lines = data.compactMap { element -> LyricLine? in
            guard let line = element as? JSON,
                  let text = line.s("lyricLine")?.trimmingCharacters(in: .whitespaces), !text.isEmpty,
                  let cue = line.o("cueRange"),
                  let start = Int(cue.s("startTimeMilliseconds") ?? "") ?? cue.int("startTimeMilliseconds") else { return nil }
            let end = Int(cue.s("endTimeMilliseconds") ?? "") ?? cue.int("endTimeMilliseconds")
            return LyricLine(timeMs: start, text: text, sungUntilMs: end)
        }.sorted { $0.timeMs < $1.timeMs }
        return lines.isEmpty ? nil : LyricShaping.withInstrumentalGaps(lines)
    }

    static func plain(_ page: JSON) -> [LyricLine]? {
        guard let shelf = JSONWalk.collect(page, "musicDescriptionShelfRenderer").first,
              let description = shelf.o("description") else { return nil }
        let lines = ProviderLyrics.plain(description.runsText)
        return lines.isEmpty ? nil : lines
    }

    private static func findArray(_ node: Any, _ name: String) -> [Any]? {
        if let dict = node as? JSON {
            if let array = dict[name] as? [Any] { return array }
            for value in dict.values { if let found = findArray(value, name) { return found } }
        } else if let array = node as? [Any] {
            for value in array { if let found = findArray(value, name) { return found } }
        }
        return nil
    }

    private static func strings(_ node: Any) -> [String] {
        if let text = node as? String { return [text] }
        if let array = node as? [Any] { return array.flatMap(strings) }
        if let dict = node as? JSON {
            if let text = dict.s("text") ?? dict.s("simpleText") { return [text] }
            return dict.values.flatMap(strings)
        }
        return []
    }
}

/// KuGou's public endpoints: song hash, lyric candidates, then the file (KuGou.kt).
enum KuGou {
    static func lyrics(_ query: LyricsQuery) async -> [LyricLine]? {
        let keyword = [query.title.strippingParenthetical, "-", query.artist.strippingParenthetical, query.album ?? ""]
            .joined(separator: " ").trimmingCharacters(in: .whitespaces)
        let seconds = query.durationMs / 1000
        var candidate: (String, String)?
        for hash in await songHashes(keyword, seconds) {
            if let found = await candidates(hash: hash, keyword: nil, seconds: seconds).first { candidate = found; break }
        }
        if candidate == nil { candidate = await candidates(hash: nil, keyword: keyword, seconds: seconds).first }
        guard let candidate else { return nil }
        let url = LyricsHTTP.url("https://lyrics.kugou.com/download", [
            ("fmt", "lrc"), ("charset", "utf8"), ("client", "pc"), ("ver", "1"),
            ("id", candidate.0), ("accesskey", candidate.1),
        ])
        guard let json = LyricsHTTP.json(await LyricsHTTP.get(url)) as? [String: Any],
              let content = json["content"] as? String,
              let data = Data(base64Encoded: content), let lrc = String(data: data, encoding: .utf8) else { return nil }
        let lines = LRC.parse(stripCredits(lrc))
        return lines.isEmpty ? nil : lines
    }

    private static func songHashes(_ keyword: String, _ seconds: Int) async -> [String] {
        let url = LyricsHTTP.url("https://mobileservice.kugou.com/api/v3/search/song", [
            ("version", "9108"), ("plat", "0"), ("pagesize", "8"), ("showtype", "0"), ("keyword", keyword),
        ])
        guard let json = LyricsHTTP.json(await LyricsHTTP.get(url)) as? [String: Any],
              let info = (json["data"] as? [String: Any])?["info"] as? [[String: Any]] else { return [] }
        return info.compactMap { entry -> (String, Int)? in
            guard let hash = entry["hash"] as? String else { return nil }
            let duration = Addon.number(entry["duration"]).map { Int($0) } ?? -1
            guard seconds <= 0 || abs(duration - seconds) <= 8 else { return nil }
            return (hash, abs(duration - seconds))
        }.sorted { $0.1 < $1.1 }.map(\.0)
    }

    private static func candidates(hash: String?, keyword: String?, seconds: Int) async -> [(String, String)] {
        var query: [(String, String?)] = [("ver", "1"), ("man", "yes"), ("client", "pc")]
        if let hash {
            query.append(("hash", hash))
        } else if let keyword {
            query.append(("keyword", keyword))
            if seconds > 0 { query.append(("duration", String(seconds * 1000))) }
        }
        guard let json = LyricsHTTP.json(await LyricsHTTP.get(LyricsHTTP.url("https://lyrics.kugou.com/search", query))) as? [String: Any],
              let list = json["candidates"] as? [[String: Any]] else { return [] }
        return list.compactMap { entry in
            let id = (entry["id"] as? String) ?? Addon.number(entry["id"]).map { String(Int($0)) }
            guard let id, let key = entry["accesskey"] as? String else { return nil }
            return (id, key)
        }
    }

    /// Credits (songwriter, composer…) stamped at either end of the file.
    static func stripCredits(_ lrc: String) -> String {
        let lines = lrc.components(separatedBy: .newlines)
            .filter { $0.range(of: #"^\[\d{2}:\d{2}\.\d{2,3}\].*"#, options: .regularExpression) != nil }
        guard !lines.isEmpty else { return "" }
        let credit = #".+\][^\[]+[:：].+"#
        func isCredit(_ line: String) -> Bool { line.range(of: credit, options: .regularExpression) != nil }
        let headLimit = min(30, lines.count - 1)
        let headCut = (0...headLimit).reversed().first { isCredit(lines[$0]) }.map { $0 + 1 } ?? 0
        let body = Array(lines.dropFirst(headCut))
        guard !body.isEmpty else { return "" }
        let tailLimit = min(30, body.count - 1)
        let tailCut = (0...tailLimit).first { isCredit(body[body.count - 1 - $0]) }.map { $0 + 1 } ?? 0
        return body.dropLast(tailCut).joined(separator: "\n")
    }
}

/// Line-synced LRC: exact match, then the search hit closest in length (LrcLib.kt).
enum LrcLib {
    static func lyrics(_ query: LyricsQuery) async -> [LyricLine]? {
        let seconds = query.durationMs / 1000
        var synced: String?
        if let exact = LyricsHTTP.json(await LyricsHTTP.get(LyricsHTTP.url("https://lrclib.net/api/get", [
            ("track_name", query.title), ("artist_name", query.artist), ("duration", seconds > 0 ? String(seconds) : nil),
        ]))) as? [String: Any] {
            synced = exact["syncedLyrics"] as? String
        }
        if synced?.isEmpty ?? true,
           let hits = LyricsHTTP.json(await LyricsHTTP.get(LyricsHTTP.url("https://lrclib.net/api/search", [
               ("track_name", query.title), ("artist_name", query.artist),
           ]))) as? [[String: Any]] {
            synced = hits.filter { !(($0["syncedLyrics"] as? String) ?? "").isEmpty }
                .min { abs((Addon.number($0["duration"]) ?? 0) - Double(seconds)) < abs((Addon.number($1["duration"]) ?? 0) - Double(seconds)) }?["syncedLyrics"] as? String
        }
        guard let synced, !synced.isEmpty else { return nil }
        let lines = LRC.parse(synced)
        return lines.isEmpty ? nil : lines
    }
}

private extension String {
    var strippingParenthetical: String {
        let value = replacingOccurrences(of: #"[(（].*?[)）]"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        return value.isEmpty ? self : value
    }
}

// MARK: - The lookup

/// Every enabled source asked at once, answers taken in priority order: the
/// first word-synced one wins outright; failing that the first line-synced
/// one, then plain text (LyricsRepository.kt).
enum LyricsRepository {
    struct Result {
        let source: LyricsSource
        let lines: [LyricLine]
    }

    private static let isrcCache = ISRCCache()

    static func lyrics(
        _ query: LyricsQuery,
        order: [LyricsSource] = LyricsSource.allCases,
        enabled: Set<LyricsSource> = Set(LyricsSource.allCases),
        preferWordSync: Bool = false,
        /// Told of each source as its answer is read, found (its lines) or not (nil).
        report: (@Sendable (LyricsSource, [LyricLine]?) async -> Void)? = nil
    ) async -> Result? {
        let sequence = LyricsSource.ordered(order).filter { enabled.contains($0) }
        guard !sequence.isEmpty else { return nil }
        let search = searchable(query)

        // The recording first, so every source that can use an ISRC does (2.5 s at most).
        var isrc = await isrcCache.get(query.videoId)
        var hit: BiniLyrics.Hit?
        if isrc == nil && sequence.contains(.biniLyrics) {
            hit = await withDeadline(2.5) { await BiniLyrics.identify(search) } ?? nil
            isrc = hit?.isrc
            if let isrc { await isrcCache.set(query.videoId, isrc) }
        }
        let documents = LyricsDocuments()
        let knownISRC = isrc
        let knownHit = hit

        let tasks: [(LyricsSource, Task<[LyricLine]?, Never>)] = sequence.map { source in
            (source, Task {
                let found = await fetch(source, search, isrc: knownISRC, hit: knownHit, documents: documents)
                guard let found, !found.isEmpty, !LyricShaping.isInstrumentalNotice(found) else { return nil }
                return LyricShaping.finished(found)
            })
        }
        defer { tasks.forEach { $0.1.cancel() } }

        var lineSynced: Result?
        var plain: Result?
        for (source, task) in tasks {
            if Task.isCancelled { return nil }
            let answer = await task.value
            if let report { await report(source, answer) }
            guard let lines = answer else { continue }
            let result = Result(source: source, lines: lines)
            if lines.contains(where: \.isWordSynced) { return result }
            if lines.contains(where: { $0.timeMs > 0 }) {
                if !preferWordSync { return result }
                if lineSynced == nil { lineSynced = result }
            } else if plain == nil {
                plain = result
            }
        }
        return lineSynced ?? plain
    }

    /// One source asked on its own, for the provider chooser (fetchLyricsFrom).
    static func single(_ source: LyricsSource, _ query: LyricsQuery) async -> [LyricLine]? {
        let search = searchable(query)
        let isrc = await isrcCache.get(query.videoId)
        let found = await fetch(source, search, isrc: isrc, hit: nil, documents: LyricsDocuments())
        guard let found, !found.isEmpty, !LyricShaping.isInstrumentalNotice(found) else { return nil }
        return LyricShaping.finished(found)
    }

    private static func searchable(_ query: LyricsQuery) -> LyricsQuery {
        LyricsQuery(videoId: query.videoId, title: query.title.forLyricsSearch,
                    artist: query.artist.artistForLyricsSearch, album: query.album,
                    durationMs: query.durationMs)
    }

    private static func fetch(_ source: LyricsSource, _ query: LyricsQuery, isrc: String?,
                              hit: BiniLyrics.Hit?, documents: LyricsDocuments) async -> [LyricLine]? {
        switch source {
        case .lrcRed: return await LrcRed.lyrics(query, isrc: isrc, documents: documents)
        case .biniLyrics:
            if let hit { return await BiniLyrics.lyrics(for: hit, documents: documents) }
            guard let found = await BiniLyrics.identify(query) else { return nil }
            return await BiniLyrics.lyrics(for: found, documents: documents)
        case .betterLyrics: return await BetterLyrics.lyrics(query, portato: false)
        case .betterLyricsPortato: return await BetterLyrics.lyrics(query, portato: true)
        case .lyricsPlus: return await LyricsPlus.lyrics(query, isrc: isrc)
        case .unison: return await Unison.lyrics(query)
        case .youtubeMusic: return await YouTubeMusicLyrics.lyrics(query.videoId)
        case .kugou: return await KuGou.lyrics(query)
        case .lrclib: return await LrcLib.lyrics(query)
        }
    }

    /// The work's answer, or nil once `seconds` have passed.
    static func withDeadline<T: Sendable>(_ seconds: Double, _ work: @escaping @Sendable () async -> T) async -> T? {
        await withTaskGroup(of: T?.self) { group in
            group.addTask { await work() }
            group.addTask {
                try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }

    /// The recording behind a video id, kept for the session (100 at most).
    actor ISRCCache {
        private var entries: [String: String] = [:]
        private var order: [String] = []

        func get(_ videoId: String) -> String? { entries[videoId] }

        func set(_ videoId: String, _ isrc: String) {
            guard !videoId.isEmpty, !isrc.isEmpty else { return }
            if entries[videoId] == nil { order.append(videoId) }
            entries[videoId] = isrc
            if order.count > 100 { entries[order.removeFirst()] = nil }
        }
    }
}

// MARK: - Translation

/// Lyrics translated with Google's free endpoint, all lines in a few batched
/// requests split by private-use markers (LyricsTranslation.kt).
enum LyricsTranslation {
    struct Answer {
        let texts: [Int: String]
        let sourceLanguage: String
    }

    private static let endpoint = "https://translate.googleapis.com/translate_a/single"
    private static let maxBatchChars = 3_500

    static func marker(_ index: Int) -> String {
        "\u{E000}" + String(format: "%04d", index) + "\u{E001}"
    }

    static func splitMarked(_ body: String) -> [String] {
        body.replacingOccurrences(of: "\u{E000}[^\u{E000}\u{E001}]*[\u{E000}\u{E001}]", with: "\u{2}", options: .regularExpression)
            .components(separatedBy: "\u{2}")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    /// What asking for the lyrics in Latin letters came to (RomanizationResult).
    enum Romanization {
        case romanized([Int: String])
        /// Nothing to do: every letter is already Latin.
        case alreadyLatin
        case unavailable
    }

    /// Translations by line id, or nil when the lyrics are already in `target`
    /// or the service did not answer.
    static func translate(_ lines: [LyricLine], to target: String) async -> Answer? {
        guard !target.isEmpty, let answer = await ask(lines, target: target, kind: "t") else { return nil }
        let source = answer.sourceLanguage
        if source.split(separator: "-").first?.lowercased() == target.split(separator: "-").first?.lowercased() { return nil }
        return answer
    }

    /// The lyrics as they sound, in Latin letters, by line id (romanize):
    /// the same endpoint asked for its transliteration instead.
    static func romanize(_ lines: [LyricLine], target: String) async -> Romanization {
        let slots = lines.filter { !$0.isGap && !$0.text.isEmpty }
        guard !slots.isEmpty else { return .unavailable }
        guard slots.contains(where: { hasNonLatinLetters($0.text) }) else { return .alreadyLatin }
        // The endpoint wants a destination even here; it cannot change the sound.
        guard let answer = await ask(lines, target: target.isEmpty ? "en" : target, kind: "rm"),
              !answer.sourceLanguage.isEmpty else { return .unavailable }
        // Non-Latin went in: the same text back means the language isn't supported.
        let unchanged = slots.allSatisfy { line in
            answer.texts[line.id].map { comparable($0) == comparable(line.text) } ?? true
        }
        return unchanged ? .unavailable : .romanized(answer.texts)
    }

    /// Any letter that isn't in one of Latin's blocks.
    static func hasNonLatinLetters(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            switch scalar.properties.generalCategory {
            case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter:
                return !isLatin(scalar.value)
            default:
                return false
            }
        }
    }

    private static func isLatin(_ value: UInt32) -> Bool {
        switch value {
        case 0x41...0x5A, 0x61...0x7A, 0xAA, 0xBA, 0xC0...0x24F, 0x250...0x2AF, 0x2B0...0x2B8,
             0x1D00...0x1D7F, 0x1E00...0x1EFF, 0x2071, 0x207F, 0x2090...0x209C, 0x2C60...0x2C7F,
             0xA720...0xA7FF, 0xAB30...0xAB6F, 0xFB00...0xFB06, 0xFF21...0xFF3A, 0xFF41...0xFF5A:
            return true
        default:
            return false
        }
    }

    private static func comparable(_ text: String) -> String {
        text.lowercased()
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    /// Every line sent in batches, answered by line id; `kind` is the
    /// endpoint's dt: "t" for a translation, "rm" for the transliteration.
    private static func ask(_ lines: [LyricLine], target: String, kind: String) async -> Answer? {
        let slots = lines.filter { !$0.isGap && !$0.text.isEmpty }.map { ($0.id, $0.text) }
        guard !slots.isEmpty else { return nil }
        var batches: [[(Int, String)]] = [[]]
        var length = 0
        for slot in slots {
            let added = slot.1.count + (batches[batches.count - 1].isEmpty ? 0 : 8)
            if !batches[batches.count - 1].isEmpty && length + added > maxBatchChars {
                batches.append([])
                length = 0
            }
            batches[batches.count - 1].append(slot)
            length += added
        }
        var texts: [Int: String] = [:]
        var languages: [String: Int] = [:]
        for batch in batches {
            let payload = batch.enumerated().map { index, slot in
                index == 0 ? slot.1 : "\n" + marker(index) + "\n" + slot.1
            }.joined()
            guard let answer = await request(payload, target: target, kind: kind),
                  answer.0.count == batch.count else { return nil }
            for (slot, text) in zip(batch, answer.0) where !text.isEmpty { texts[slot.0] = text }
            languages[answer.1, default: 0] += payload.count
        }
        guard let source = languages.max(by: { $0.value < $1.value })?.key else { return nil }
        return Answer(texts: texts, sourceLanguage: source)
    }

    private static func request(_ payload: String, target: String, kind: String) async -> ([String], String)? {
        guard let url = URL(string: endpoint) else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 12
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue(LyricsHTTP.agent, forHTTPHeaderField: "User-Agent")
        let form = [("client", "dict-chrome-ex"), ("sl", "auto"), ("tl", target), ("dt", kind), ("q", payload)]
        request.httpBody = form.map { "\($0.0)=\(LyricsHTTP.encode($0.1))" }.joined(separator: "&").data(using: .utf8)
        guard let result = try? await URLSession.shared.data(for: request),
              (result.1 as? HTTPURLResponse)?.statusCode == 200,
              let root = try? JSONSerialization.jsonObject(with: result.0) as? [Any],
              let segments = root.first as? [Any] else { return nil }
        // A translation is each segment's first field, the transliteration its fourth.
        let field = kind == "rm" ? 3 : 0
        let body = segments.compactMap { segment -> String? in
            guard let parts = segment as? [Any], parts.count > field else { return nil }
            return parts[field] as? String
        }.joined()
        let source = root.count > 2 ? (root[2] as? String ?? "") : ""
        let parts = splitMarked(body)
        guard !parts.contains(where: \.isEmpty) else { return nil }
        return (parts, source)
    }
}
