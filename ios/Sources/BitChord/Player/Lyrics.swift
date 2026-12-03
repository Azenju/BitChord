import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

struct LyricLine: Identifiable, Hashable {
    let id: Int
    let time: Double
    let text: String
}

/// Synced lyrics from LRCLIB, one of the providers the Android app uses.
enum LyricsProvider {
    private static let base = "https://lrclib.net/api"

    static func fetch(title: String, artist: String, duration: Double?) async -> [LyricLine] {
        let mainArtist = artist.components(separatedBy: ", ").first ?? artist
        var items = [
            URLQueryItem(name: "track_name", value: title),
            URLQueryItem(name: "artist_name", value: mainArtist),
        ]
        if let duration, duration > 0 {
            items.append(URLQueryItem(name: "duration", value: String(Int(duration.rounded()))))
        }
        if let exact = await request("get", items) as? JSON,
           let lines = parse(exact.s("syncedLyrics")), !lines.isEmpty {
            return lines
        }
        // No exact match: take the first search hit that has timings.
        let query = [URLQueryItem(name: "track_name", value: title), URLQueryItem(name: "artist_name", value: mainArtist)]
        if let hits = await request("search", query) as? [Any] {
            for case let hit as JSON in hits {
                if let lines = parse(hit.s("syncedLyrics")), !lines.isEmpty { return lines }
            }
        }
        return []
    }

    private static func request(_ path: String, _ items: [URLQueryItem]) async -> Any? {
        var components = URLComponents(string: "\(base)/\(path)")!
        components.queryItems = items
        var request = URLRequest(url: components.url!)
        request.timeoutInterval = 12
        request.setValue("BitChord iOS", forHTTPHeaderField: "User-Agent")
        guard let result = try? await URLSession.shared.data(for: request),
              (result.1 as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONSerialization.jsonObject(with: result.0)
    }

    /// "[01:23.45] text" lines into timed lines.
    static func parse(_ lrc: String?) -> [LyricLine]? {
        guard let lrc, !lrc.isEmpty else { return nil }
        let pattern = try! NSRegularExpression(pattern: #"^\[(\d+):(\d+(?:\.\d+)?)\](.*)$"#)
        var lines: [LyricLine] = []
        for raw in lrc.components(separatedBy: .newlines) {
            let range = NSRange(raw.startIndex..., in: raw)
            guard let match = pattern.firstMatch(in: raw, range: range),
                  let minutes = Range(match.range(at: 1), in: raw).flatMap({ Double(raw[$0]) }),
                  let seconds = Range(match.range(at: 2), in: raw).flatMap({ Double(raw[$0]) }),
                  let textRange = Range(match.range(at: 3), in: raw) else { continue }
            let text = raw[textRange].trimmingCharacters(in: .whitespaces)
            lines.append(LyricLine(id: lines.count, time: minutes * 60 + seconds, text: text))
        }
        return lines
    }
}
