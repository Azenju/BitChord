import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// One credited role on a track: "Composer" → "A, B".
struct SongCredit: Hashable {
    var role: String
    var names: [String]
    var text: String { names.joined(separator: ", ") }
}

/// What Song info shows (SongInfoRepository.SongInfo).
struct SongInfo {
    var album: String?
    var releaseYear: String?
    var releaseDate: String?
    var views: String?
    var likes: String?
    var comments: String?
    var credits: [SongCredit] = []
    var failed = false
}

/// Loaded only when asked for (SongInfoRepository): the counts of this exact
/// upload off its watch page, the credits off YouTube Music's credits page,
/// the album and its year off the album page. Never throws: what could not
/// be read is marked failed.
enum SongInfoRepository {
    static func load(_ song: Song) async -> SongInfo {
        guard song.videoId.range(of: #"^[A-Za-z0-9_-]{11}$"#, options: .regularExpression) != nil else {
            return SongInfo(album: song.album)
        }
        async let statistics = watchPage(song.videoId)
        async let credits = InnerTube.shared.songCredits(videoId: song.videoId)
        var album = song.album
        var year: String?
        var releaseFailed = false
        if let albumId = song.albumId {
            if let page = try? await InnerTube.shared.page(BrowseRoute(browseId: albumId, title: "")) {
                album = album ?? page.title
                year = (page.subtitle + " • " + page.meta).components(separatedBy: CharacterSet(charactersIn: "•·"))
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .first { $0.range(of: #"^(19|20)[0-9]{2}$"#, options: .regularExpression) != nil }
            } else {
                releaseFailed = true
            }
        }
        var info = await statistics ?? SongInfo(failed: true)
        let ytmCredits = await credits
        info.album = album
        info.releaseYear = year
        if !ytmCredits.isEmpty { info.credits = ytmCredits }
        info.failed = info.failed || releaseFailed
        return info
    }

    /// The watch page's own player response and initial data. A consent
    /// answer ("reject all") keeps an EU request off the consent page.
    private static func watchPage(_ videoId: String) async -> SongInfo? {
        let language = Locale.preferredLanguages.first?.components(separatedBy: "-").first ?? "en"
        guard let url = URL(string: "https://www.youtube.com/watch?v=\(videoId)&hl=\(language)") else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.setValue(ClientInfo.webUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("SOCS=CAI", forHTTPHeaderField: "Cookie")
        request.httpShouldHandleCookies = false
        guard let fetched = try? await URLSession.shared.data(for: request),
              (fetched.1 as? HTTPURLResponse)?.statusCode == 200,
              let html = String(data: fetched.0, encoding: .utf8) else { return nil }
        return parse(html, videoId: videoId)
    }

    /// SongInfoParser.parse, over the page's HTML.
    static func parse(_ html: String, videoId: String) -> SongInfo? {
        guard let player = extract(html, "ytInitialPlayerResponse"),
              let details = player.o("videoDetails"), details.s("videoId") == videoId else { return nil }
        let data = extract(html, "ytInitialData")
        // Only the current video's primary renderer: recommendations carry counts too.
        let primary = data.flatMap { JSONWalk.collect($0, "videoPrimaryInfoRenderer").first }
        let oldLike = primary.flatMap { renderer in
            JSONWalk.collect(renderer, "toggleButtonRenderer")
                .first { $0.o("defaultIcon")?.s("iconType") == "LIKE" }?.o("defaultText").flatMap(text)
        }
        let newLike = primary.flatMap { JSONWalk.collect($0, "likeButtonViewModel").first }
            .flatMap { JSONWalk.collect($0, "buttonViewModel").first?.s("title") }
        var comments: String?
        if let data {
            comments = JSONWalk.collect(data, "commentsHeaderRenderer").lazy.compactMap { $0.o("countText").flatMap(text) }.first
                ?? JSONWalk.collect(data, "commentsEntryPointHeaderRenderer").first?.o("commentCount").flatMap(text)
                ?? JSONWalk.collect(data, "engagementPanelSectionListRenderer")
                    .first { $0.s("targetId") == "engagement-panel-comments-section" || $0.s("panelIdentifier") == "engagement-panel-comments-section" }
                    .flatMap { JSONWalk.collect($0, "engagementPanelTitleHeaderRenderer").first?.o("contextualInfo") }
                    .flatMap(text)
        }
        let views = details.s("viewCount").flatMap { Int64($0) }.flatMap { $0 >= 0 ? compactCount($0) : nil }
        return SongInfo(
            releaseDate: releaseDate(details.s("shortDescription")),
            views: views,
            likes: withCount(newLike ?? oldLike),
            comments: withCount(comments),
            credits: data.map(musicSectionCredits) ?? [],
            failed: data == nil
        )
    }

    /// Catalogue uploads state it in their description; an upload date never stands in for it.
    static func releaseDate(_ description: String?) -> String? {
        guard let description else { return nil }
        for line in description.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard let range = trimmed.range(of: #"^Released on:\s*\d{4}-\d{2}-\d{2}$"#, options: [.regularExpression, .caseInsensitive]) else { continue }
            let date = String(trimmed[range].suffix(10))
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyy-MM-dd"
            guard let parsed = formatter.date(from: date) else { return nil }
            return DateFormatter.localizedString(from: parsed, dateStyle: .long, timeStyle: .none)
        }
        return nil
    }

    /// YouTube's short form of a raw count, truncated as YouTube does: 1234 → "1,2 k".
    static func compactCount(_ n: Int64) -> String {
        let unit: Int64
        let suffix: String
        if n >= 1_000_000_000 {
            unit = 1_000_000_000; suffix = "B"
        } else if n >= 1_000_000 {
            unit = 1_000_000; suffix = "M"
        } else if n >= 1_000 {
            unit = 1_000; suffix = "K"
        } else {
            return String(n)
        }
        let whole = n / unit
        if whole >= 10 { return "\(whole)\(suffix)" }
        let tenth = n % unit * 10 / unit
        let separator = Locale.current.decimalSeparator ?? "."
        return tenth == 0 ? "\(whole)\(suffix)" : "\(whole)\(separator)\(tenth)\(suffix)"
    }

    private static func withCount(_ text: String?) -> String? {
        guard let text, text.contains(where: \.isNumber) else { return nil }
        return text
    }

    private static func text(_ node: JSON) -> String? {
        let value = node.s("simpleText") ?? node.a("runs").compactMap { $0.s("text") }.joined()
        return value.trimmingCharacters(in: .whitespaces).isEmpty ? nil : value
    }

    /// The description's music section: one row per credited role.
    private static func musicSectionCredits(_ data: JSON) -> [SongCredit] {
        var credits: [SongCredit] = []
        for section in JSONWalk.collect(data, "videoDescriptionMusicSectionRenderer") {
            let rows = JSONWalk.collect(section, "infoRowRenderer") + JSONWalk.collect(section, "metadataRowRenderer")
                + JSONWalk.collect(section, "premiumMetadataRowRenderer")
            for row in rows {
                guard let role = row.o("title").flatMap(text) else { continue }
                let values = ["defaultMetadata", "expandedMetadata", "contents", "content"]
                    .compactMap { row.o($0).flatMap(text) }
                    .joined()
                    .replacingOccurrences(of: "\n", with: " ")
                    .trimmingCharacters(in: .whitespaces)
                let names = splitNames(values)
                if !role.isEmpty, !names.isEmpty { credits.append(SongCredit(role: role, names: names)) }
            }
        }
        return distinct(credits)
    }

    /// The credits page YouTube Music opens from a track (MPTC + video id).
    static func parseCreditsPage(_ root: JSON) -> [SongCredit] {
        var credits: [SongCredit] = []
        for section in JSONWalk.collect(root, "dismissableDialogContentSectionRenderer") {
            let role = section.o("title")?.runsText.trimmingCharacters(in: .whitespaces) ?? ""
            let names = splitNames(section.o("subtitle")?.runsText ?? "")
            if !role.isEmpty, !names.isEmpty { credits.append(SongCredit(role: role, names: names)) }
        }
        if !credits.isEmpty { return distinct(credits) }
        for item in JSONWalk.collect(root, "musicResponsiveListItemRenderer") {
            let flex = item.a("flexColumns").map { $0.o("musicResponsiveListItemFlexColumnRenderer")?.o("text")?.runsText ?? "" }
            let role = flex.first?.trimmingCharacters(in: .whitespaces) ?? ""
            let names = flex.dropFirst().flatMap(splitNames)
            if !role.isEmpty, !names.isEmpty { credits.append(SongCredit(role: role, names: names)) }
        }
        return distinct(credits)
    }

    static func splitNames(_ joined: String) -> [String] {
        guard !joined.trimmingCharacters(in: .whitespaces).isEmpty else { return [] }
        let pattern = #"\r?\n+|\s*[•·]\s*|\s*,\s+(?=[\p{Lu}"'])"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [joined] }
        var parts: [String] = []
        var start = joined.startIndex
        for match in regex.matches(in: joined, range: NSRange(joined.startIndex..., in: joined)) {
            guard let range = Range(match.range, in: joined) else { continue }
            parts.append(String(joined[start..<range.lowerBound]))
            start = range.upperBound
        }
        parts.append(String(joined[start...]))
        let names = parts
            .map { $0.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: ",•·")) }
            .filter { !$0.isEmpty }
        return names.isEmpty ? [joined.trimmingCharacters(in: .whitespaces)] : names
    }

    private static func distinct(_ credits: [SongCredit]) -> [SongCredit] {
        var seen = Set<String>()
        return credits.filter { seen.insert($0.role.lowercased() + "|" + $0.text.lowercased()).inserted }
    }

    /// The object assigned to `name` in a script, by balanced braces, so a
    /// brace inside a title or a statement after it changes nothing.
    static func extract(_ html: String, _ name: String) -> JSON? {
        let bytes = Array(html.utf8)
        var searchFrom = html.startIndex
        while let found = html.range(of: #"\#(name)\s*=\s*"#, options: .regularExpression, range: searchFrom..<html.endIndex) {
            searchFrom = found.upperBound
            let startOffset = html.utf8.distance(from: html.utf8.startIndex, to: found.upperBound)
            guard startOffset < bytes.count, bytes[startOffset] == UInt8(ascii: "{") else { continue }
            var depth = 0
            var quoted = false
            var escaped = false
            var index = startOffset
            while index < bytes.count {
                let c = bytes[index]
                if quoted {
                    if escaped { escaped = false }
                    else if c == UInt8(ascii: "\\") { escaped = true }
                    else if c == UInt8(ascii: "\"") { quoted = false }
                } else if c == UInt8(ascii: "\"") {
                    quoted = true
                } else if c == UInt8(ascii: "{") {
                    depth += 1
                } else if c == UInt8(ascii: "}") {
                    depth -= 1
                    if depth == 0 {
                        let slice = Data(bytes[startOffset...index])
                        return (try? JSONSerialization.jsonObject(with: slice)) as? JSON
                    }
                }
                index += 1
            }
            return nil
        }
        return nil
    }
}
