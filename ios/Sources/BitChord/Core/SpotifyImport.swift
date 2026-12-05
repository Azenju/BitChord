import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// One track of a Spotify playlist, by name only (SpotifyImportTrack).
struct SpotifyImportTrack: Equatable {
    var title: String
    var artist: String
}

/// Who sees a playlist on YouTube Music (PlaylistPrivacy).
enum PlaylistPrivacy: String, CaseIterable, Identifiable {
    case `private` = "PRIVATE", unlisted = "UNLISTED", `public` = "PUBLIC"
    var id: String { rawValue }

    var label: String {
        switch self {
        case .private: return "Privée"
        case .unlisted: return "Non répertoriée"
        case .public: return "Publique"
        }
    }
}

/// Spotify playlist import (SpotifyImporter.kt): the public playlist's names
/// read off Spotify's embed page, each looked up on YouTube Music.
enum SpotifyImport {
    static let userAgent = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36"
    /// Tracks the embed page lists before it cuts off.
    static let embedLimit = 100
    static let pageSize = 100
    static let pathfinder = "https://api-partner.spotify.com/pathfinder/v1/query"
    static let fetchPlaylistHash = "19ff1327c29e99c208c86d7a9d8f1929cfdf3d3202a0ff4253c821f1901aa94d"

    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    /// A playlist id is 22 base-62 characters.
    static func isPlaylistId(_ text: String) -> Bool {
        text.count == 22 && text.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
    }

    /// The playlist id in a link or a `spotify:playlist:` URI.
    static func playlistId(_ input: String) -> String? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.hasPrefix("spotify:playlist:") {
            let id = trimmed.dropFirst("spotify:playlist:".count).split(whereSeparator: { $0 == "?" || $0 == "/" }).first.map(String.init) ?? ""
            return isPlaylistId(id) ? id : nil
        }
        guard let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = components.host?.lowercased(), host == "spotify.com" || host.hasSuffix(".spotify.com") else { return nil }
        let segments = components.path.split(separator: "/").map(String.init)
        guard let at = segments.firstIndex(of: "playlist"), at + 1 < segments.count else { return nil }
        return isPlaylistId(segments[at + 1]) ? segments[at + 1] : nil
    }

    /// The embed page's `__NEXT_DATA__`: name, tracks, and the anonymous token
    /// that pages past its first hundred.
    static func parseEmbed(_ html: String) throws -> (title: String, tracks: [SpotifyImportTrack], token: String?) {
        let open = #"<script id="__NEXT_DATA__" type="application/json">"#
        guard let start = html.range(of: open), let end = html.range(of: "</script>", range: start.upperBound..<html.endIndex),
              let root = (try? JSONSerialization.jsonObject(with: Data(html[start.upperBound..<end.lowerBound].utf8))) as? JSON else {
            throw Failure(message: "Impossible de lire cette playlist. Vérifiez qu'elle est publique.")
        }
        let props = root.o("props")?.o("pageProps")
        guard let entity = props?.o("state")?.o("data")?.o("entity") ?? props?.o("entity") else {
            throw Failure(message: "Cette playlist Spotify est privée ou introuvable.")
        }
        let title = entity.s("name") ?? entity.s("title") ?? "Playlist Spotify importée"
        let list = (entity["trackList"] as? [JSON]) ?? (entity["tracks"] as? [JSON]) ?? []
        let tracks = list.compactMap { item -> SpotifyImportTrack? in
            guard let name = (item.s("title") ?? item.s("name"))?.trimmingCharacters(in: .whitespaces), !name.isEmpty else { return nil }
            let artist = item.s("subtitle")
                ?? (item["artists"] as? [JSON])?.compactMap { $0.s("name") }.joined(separator: ", ")
                ?? ""
            return SpotifyImportTrack(title: name, artist: artist.trimmingCharacters(in: .whitespaces))
        }
        guard !tracks.isEmpty else { throw Failure(message: "Aucun titre dans cette playlist") }
        let token = props?.o("state")?.o("settings")?.o("session")?.s("accessToken")
        return (title, tracks, token)
    }

    /// One page of the web player's own playlist query.
    static func parsePathfinder(_ json: JSON) -> (tracks: [SpotifyImportTrack], count: Int, total: Int?)? {
        guard let content = json.o("data")?.o("playlistV2")?.o("content"), let items = content["items"] as? [JSON] else { return nil }
        let tracks = items.compactMap { item -> SpotifyImportTrack? in
            guard let data = item.o("itemV2")?.o("data"),
                  let name = data.s("name")?.trimmingCharacters(in: .whitespaces), !name.isEmpty else { return nil }
            let artists = (data.o("artists")?["items"] as? [JSON])?.compactMap { $0.o("profile")?.s("name") } ?? []
            return SpotifyImportTrack(title: name, artist: artists.joined(separator: ", "))
        }
        return (tracks, items.count, content.int("totalCount"))
    }

    static func fetch(_ playlistId: String) async throws -> (title: String, tracks: [SpotifyImportTrack]) {
        var request = URLRequest(url: URL(string: "https://open.spotify.com/embed/playlist/\(playlistId)")!)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status), let html = String(data: data, encoding: .utf8), !html.isEmpty else {
            throw Failure(message: "Spotify ne répond pas (HTTP \(status))")
        }
        let embed = try parseEmbed(html)
        var tracks = embed.tracks
        if tracks.count >= embedLimit, let token = embed.token {
            tracks += (try? await remaining(playlistId, token: token, from: tracks.count)) ?? []
        }
        return (embed.title, tracks)
    }

    private static func remaining(_ playlistId: String, token: String, from start: Int) async throws -> [SpotifyImportTrack] {
        var out: [SpotifyImportTrack] = []
        var offset = start
        while true {
            var components = URLComponents(string: pathfinder)!
            components.queryItems = [
                URLQueryItem(name: "operationName", value: "fetchPlaylist"),
                URLQueryItem(name: "variables", value: #"{"uri":"spotify:playlist:\#(playlistId)","offset":\#(offset),"limit":\#(pageSize),"enableWatchFeedEntrypoint":false}"#),
                URLQueryItem(name: "extensions", value: #"{"persistedQuery":{"version":1,"sha256Hash":"\#(fetchPlaylistHash)"}}"#),
            ]
            var request = URLRequest(url: components.url!)
            request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            request.setValue("WebPlayer", forHTTPHeaderField: "App-platform")
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            let (data, response) = try await URLSession.shared.data(for: request)
            guard ((response as? HTTPURLResponse)?.statusCode ?? 0) < 300,
                  let json = (try? JSONSerialization.jsonObject(with: data)) as? JSON,
                  let page = parsePathfinder(json) else { break }
            out += page.tracks
            offset += page.count
            guard page.count > 0, let total = page.total, offset < total else { break }
        }
        return out
    }

    // MARK: Matching

    /// The YouTube Music song that is `track`: same title once credits and
    /// decorations are dropped, a shared artist preferred, else the first hit.
    static func best(_ candidates: [Song], for track: SpotifyImportTrack) -> Song? {
        let wanted = AddonMatcher.normalize(AddonMatcher.cleanTitle(track.title))
        guard !wanted.isEmpty else { return candidates.first }
        let artists = AddonMatcher.artistSet(track.artist)
        let scored = candidates.compactMap { song -> (Song, Int)? in
            guard !song.isVideo || candidates.allSatisfy(\.isVideo) else { return nil }
            let got = AddonMatcher.normalize(AddonMatcher.cleanTitle(song.title))
            var score: Int
            if got == wanted {
                score = 100
            } else if min(got.count, wanted.count) > 3, got.contains(wanted) || wanted.contains(got) {
                score = 60
            } else {
                return nil
            }
            let theirs = AddonMatcher.artistSet(song.artist)
            if !artists.isEmpty, !theirs.isEmpty {
                score += artists.isDisjoint(with: theirs) ? -30 : 30
            }
            return (song, score)
        }
        return scored.max { $0.1 < $1.1 }?.0 ?? candidates.first
    }

    /// Each track looked up, four at a time, in playlist order.
    static func match(_ tracks: [SpotifyImportTrack], language: String? = nil,
                      search: @escaping @Sendable (String) async -> [Song],
                      progress: @escaping @Sendable (Int, Int) async -> Void) async -> (songs: [Song], unmatched: [SpotifyImportTrack]) {
        let lang = language?.trimmingCharacters(in: .whitespaces)
        let suffix = (lang?.isEmpty == false) ? " " + lang! : ""
        var results = [Song?](repeating: nil, count: tracks.count)
        var done = 0
        var next = 0
        let queries = tracks.map { "\($0.title) \($0.artist)\(suffix)".trimmingCharacters(in: .whitespaces) }
        await withTaskGroup(of: (Int, Song?).self) { group in
            while next < tracks.count || !group.isEmpty {
                // Four lookups in flight at most.
                while next < tracks.count && next - done < 4 {
                    let index = next
                    let track = tracks[index]
                    let query = queries[index]
                    group.addTask {
                        let candidates = await search(query)
                        return (index, best(candidates, for: track))
                    }
                    next += 1
                }
                guard let result = await group.next() else { break }
                results[result.0] = result.1
                done += 1
                await progress(done, tracks.count)
            }
        }
        var songs: [Song] = []
        var unmatched: [SpotifyImportTrack] = []
        for (index, song) in results.enumerated() {
            if let song { songs.append(song) } else { unmatched.append(tracks[index]) }
        }
        return (songs, unmatched)
    }
}
