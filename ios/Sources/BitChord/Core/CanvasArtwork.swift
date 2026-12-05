import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// Motion artwork: the looping video that stands in for a track's or a
// release's cover (data/canvas in the Android app). Apple's motion artwork,
// Tidal's video covers and a community index, asked in turn; every answer is
// re-checked against what was asked for, and any failure is simply no canvas.
// The still art is always underneath.

/// Which provider a clip came from.
enum CanvasSource: String, Codable {
    case spotify, apple, other
}

/// A looping video for a cover (CanvasArtwork.kt). `url` is what the player
/// mounts, `fallbackURL` is tried once if it fails, and `portraitURL` is the
/// same clip framed 3:4 for the phone player's full screen.
struct CanvasArtwork: Codable, Hashable {
    var url: URL
    var fallbackURL: URL? = nil
    var title: String? = nil
    var artist: String? = nil
    var album: String? = nil
    var source: CanvasSource = .other
    var portraitURL: URL? = nil

    /// Whether this clip belongs to the track asked about: title and every
    /// artist exactly, once case, accents and punctuation are folded away;
    /// the album only when both sides know it.
    func matches(title wantTitle: String, artist wantArtist: String, album wantAlbum: String?) -> Bool {
        let titleOK = title == nil || wantTitle.trimmingCharacters(in: .whitespaces).isEmpty
            || CanvasRules.fold(title!) == CanvasRules.fold(wantTitle)
        let wanted = CanvasRules.splitArtists(wantArtist)
        let ours = CanvasRules.splitArtists(artist ?? "")
        let artistOK = artist == nil || wantArtist.trimmingCharacters(in: .whitespaces).isEmpty
            || (!wanted.isEmpty && !ours.isEmpty && wanted.allSatisfy(ours.contains))
        let albumOK = (album ?? "").trimmingCharacters(in: .whitespaces).isEmpty
            || (wantAlbum ?? "").trimmingCharacters(in: .whitespaces).isEmpty
            || CanvasRules.fold(album!) == CanvasRules.fold(wantAlbum!)
        return titleOK && artistOK && albumOK
    }

    /// On a phone the player runs the 3:4 rendition, with the square one behind it (nowPlayingRendition).
    func nowPlayingRendition(fullWindow: Bool) -> CanvasArtwork {
        guard fullWindow, let tall = portraitURL else { return self }
        var copy = self
        copy.url = tall
        copy.fallbackURL = url
        copy.portraitURL = nil
        return copy
    }
}

/// The lookups and their shared rules (CanvasRepository.kt).
enum CanvasRules {
    /// The browser these catalogue endpoints expect; they refuse an unknown one.
    static let userAgent = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/122.0.0.0 Safari/537.36"

    /// "Beyoncé - CRAZY IN LOVE (feat. JAY-Z)" and "Beyonce Crazy in Love feat Jay Z" alike (normalizeForMatch).
    static func fold(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .lowercased()
            .replacingOccurrences(of: #"[^a-z0-9\s]"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }

    private static let artistSeparators =
        #"(?i)(?:\s*,\s*|\s*&\s*|\s+×\s+|\s+x\s+|\bfeat\.?\b|\bft\.?\b|\bfeaturing\b|\bwith\b)"#

    /// One credit into its artists, whatever separator the service used (splitArtists).
    static func splitArtists(_ raw: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: artistSeparators) else { return [fold(raw)] }
        let marked = regex.stringByReplacingMatches(in: raw, range: NSRange(raw.startIndex..., in: raw), withTemplate: "\u{1}")
        return marked.components(separatedBy: "\u{1}").map(fold).filter { !$0.isEmpty }
    }

    private static let noise = #"(?i)\((?:from|official|lyrical|video|audio)[^)]*\)|\[[^\]]*\]|\b(?:official (?:video|audio|music video)|lyrical|full song|4k video)\b"#

    /// YouTube's packaging off a title before it is searched or compared (cleaned).
    static func cleaned(_ text: String) -> String {
        var out = text.replacingOccurrences(of: noise, with: " ", options: .regularExpression)
        if let bar = out.range(of: " | ") { out = String(out[..<bar.lowerBound]) }
        out = out.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        return out.isEmpty ? text : out
    }

    /// A GET's body, or nil for anything but a 2xx. Canvas is decoration: no failure reaches the caller.
    static func get(_ url: URL, headers: [String: String] = [:]) async -> (Data?, Int) {
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        guard let (data, response) = try? await URLSession.shared.data(for: request) else { return (nil, 0) }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        return ((200..<300).contains(status) ? data : nil, status)
    }

    static func url(_ base: String, _ query: [(String, String)]) -> URL? {
        var components = URLComponents(string: base)
        components?.queryItems = query.map { URLQueryItem(name: $0.0, value: $0.1) }
        return components?.url
    }

    static func object(_ data: Data?) -> [String: Any]? {
        data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    }

    /// The storefront and country: the device's region if it looks sane.
    static var region: String {
        let code = Locale.current.region?.identifier ?? ""
        return code.count == 2 ? code : "US"
    }
}

// MARK: - Repository

/// Settled answers per track or release, misses included, asked one at a
/// time so skipping through a queue does not put three providers' requests
/// on the wire at once (CanvasRepository.kt).
actor CanvasRepository {
    static let shared = CanvasRepository()

    private struct Entry {
        var artwork: CanvasArtwork?
        /// Whether the album was known: a miss reached without it is provisional.
        var withAlbum: Bool
    }

    private var cache: [String: Entry] = [:]
    private var order: [String] = []
    private static let cacheSize = 64

    /// The clip for a song, or nil. Never throws.
    func canvas(for song: Song) async -> CanvasArtwork? {
        let title = CanvasRules.cleaned(song.title), artist = CanvasRules.cleaned(song.artist)
        guard !title.isEmpty, !artist.isEmpty else { return nil }
        let album = song.album
        return await resolve("song|\(song.videoId)", withAlbum: album != nil) {
            await Self.firstHit([
                { await AppleMusicCanvas.shared.search(title: title, artist: artist, album: album) },
                { await TidalCanvas.search(title: title, artist: artist, album: album) },
                { await CommunityCanvas.shared.search(title: title, artist: artist, album: album) },
            ]) { $0.matches(title: title, artist: artist, album: album) }
        }
    }

    /// The clip for a release, for the album page's header.
    func canvas(album: String, artist: String) async -> CanvasArtwork? {
        let name = CanvasRules.cleaned(album), credit = CanvasRules.cleaned(artist)
        guard !name.isEmpty, !credit.isEmpty else { return nil }
        return await resolve("album|\(name)|\(credit)", withAlbum: true) {
            await Self.firstHit([
                { await AppleMusicCanvas.shared.searchAlbum(album: name, artist: credit) },
                { await TidalCanvas.searchAlbum(album: name, artist: credit) },
                { await CommunityCanvas.shared.searchAlbum(album: name, artist: credit) },
            ]) { $0.matches(title: name, artist: credit, album: name) }
        }
    }

    /// What is already known for a song, without the network.
    func cached(_ song: Song) -> CanvasArtwork? { cache["song|\(song.videoId)"]?.artwork }

    private func resolve(_ key: String, withAlbum: Bool, lookUp: () async -> CanvasArtwork?) async -> CanvasArtwork? {
        // A hit stands; a miss stands unless it was reached blind and the album is known now.
        if let entry = cache[key], entry.artwork != nil || entry.withAlbum || !withAlbum {
            return entry.artwork
        }
        let found = await lookUp()
        cache[key] = Entry(artwork: found, withAlbum: withAlbum)
        order.removeAll { $0 == key }
        order.append(key)
        while order.count > Self.cacheSize { cache[order.removeFirst()] = nil }
        return found
    }

    /// The first source whose answer survives `accept`; each is only asked if the ones before found nothing.
    static func firstHit(_ sources: [() async -> CanvasArtwork?], accept: (CanvasArtwork) -> Bool) async -> CanvasArtwork? {
        for source in sources {
            guard let found = await source() else { continue }
            if accept(found) { return found }
        }
        return nil
    }
}

// MARK: - Apple Music

/// Apple Music's motion artwork, the `editorialVideo` of a catalogue album
/// (AppleMusicCanvas.kt). The catalogue needs the web player's own anonymous
/// token, read out of its script bundle, and a free-text search returns a
/// plausible wrong album for almost anything, so hits are scored and
/// anything under the bar is skipped.
actor AppleMusicCanvas {
    static let shared = AppleMusicCanvas()

    private static let amp = "https://amp-api.music.apple.com/v1/catalog"
    private static let webPlayer = "https://music.apple.com/us/browse"
    /// An exact artist and title alone reach 25.
    static let minScore = 12
    private static let editionWords = ["deluxe", "expanded", "remastered", "remix", "version", "edit", "mix", "bonus"]
    private static let compilationMarkers = ["playlist", "set list", "essentials", "dj mix", "mixed",
                                             "apple music", "today's hits", "session"]
    private static let tokenRetry: TimeInterval = 30 * 60

    private var token: String?
    private var tokenExpires = Date.distantPast
    private var retryAfter = Date.distantPast
    private var rejected = Set<String>()

    private var storefront: String { CanvasRules.region.lowercased() }

    func search(title: String, artist: String, album: String?) async -> CanvasArtwork? {
        guard let bearer = await bearer() else { return nil }
        var term = title.localizedCaseInsensitiveContains(artist) ? "" : artist + " "
        term += title
        if let album, !album.isEmpty, !title.localizedCaseInsensitiveContains(album) { term += " " + album }
        guard let url = CanvasRules.url("\(Self.amp)/\(storefront)/search", [
            ("term", term), ("types", "songs"), ("limit", "10"), ("extend", "editorialVideo"), ("include", "albums"),
        ]), let root = CanvasRules.object(await get(url, bearer: bearer)) else { return nil }
        let hits = ((root["results"] as? [String: Any])?["songs"] as? [String: Any])?["data"] as? [[String: Any]] ?? []
        let ranked = hits.compactMap { hit in Self.score(hit, title: title, artist: artist, album: album).map { ($0, hit) } }
            .sorted { $0.0 > $1.0 }
        for (score, song) in ranked {
            if score < Self.minScore { break }
            guard let attributes = song["attributes"] as? [String: Any] else { continue }
            let name = attributes["name"] as? String
            let songArtist = attributes["artistName"] as? String
            // Some searches carry the motion artwork inline, saving the album trip.
            if let video = attributes["editorialVideo"] as? [String: Any], let urls = Self.motionURLs(video) {
                return CanvasArtwork(url: urls.0, fallbackURL: urls.1, title: name, artist: songArtist,
                                     album: attributes["albumName"] as? String, source: .apple,
                                     portraitURL: Self.tallURL(video))
            }
            guard let albumId = Self.albumId(song) else { continue }
            if let found = await fetchAlbum(albumId, bearer: bearer, title: name, artist: songArtist) { return found }
        }
        return nil
    }

    /// Albums carry the motion artwork inline on the search result.
    func searchAlbum(album: String, artist: String) async -> CanvasArtwork? {
        guard let bearer = await bearer() else { return nil }
        let term = album.localizedCaseInsensitiveContains(artist) ? album : "\(artist) \(album)"
        guard let url = CanvasRules.url("\(Self.amp)/\(storefront)/search", [
            ("term", term), ("types", "albums"), ("limit", "10"), ("extend", "editorialVideo"),
        ]), let root = CanvasRules.object(await get(url, bearer: bearer)) else { return nil }
        let hits = ((root["results"] as? [String: Any])?["albums"] as? [String: Any])?["data"] as? [[String: Any]] ?? []
        let ranked = hits.compactMap { hit in
            Self.score(hit, title: album, artist: artist, album: album, albumIsSelf: true).map { ($0, hit) }
        }.sorted { $0.0 > $1.0 }
        for (score, record) in ranked {
            if score < Self.minScore { break }
            guard let attributes = record["attributes"] as? [String: Any] else { continue }
            let name = attributes["name"] as? String
            if let name, Self.isCompilation(name) { continue }
            guard let video = attributes["editorialVideo"] as? [String: Any], let urls = Self.motionURLs(video) else { continue }
            return CanvasArtwork(url: urls.0, fallbackURL: urls.1, title: name,
                                 artist: attributes["artistName"] as? String, album: name, source: .apple,
                                 portraitURL: Self.tallURL(video))
        }
        return nil
    }

    // MARK: Scoring

    /// How well a hit lines up, or nil to reject it: the artist is a gate, not a score.
    static func score(_ hit: [String: Any], title: String, artist: String, album: String?, albumIsSelf: Bool = false) -> Int? {
        guard let attributes = hit["attributes"] as? [String: Any] else { return nil }
        let hitName = attributes["name"] as? String ?? ""
        let hitArtist = attributes["artistName"] as? String ?? ""
        let hitAlbum = albumIsSelf ? hitName : (attributes["albumName"] as? String ?? "")
        if isCompilation(hitName) || isCompilation(hitAlbum) { return nil }
        let wanted = CanvasRules.splitArtists(artist), credited = CanvasRules.splitArtists(hitArtist)
        guard !wanted.isEmpty, !credited.isEmpty, wanted.allSatisfy(credited.contains) else { return nil }

        var score = 10
        let wantTitle = CanvasRules.fold(title), gotTitle = CanvasRules.fold(hitName)
        if gotTitle == wantTitle {
            score += 15
        } else if gotTitle.contains(wantTitle) || wantTitle.contains(gotTitle) {
            score += 7
        } else {
            score -= 10
        }
        if let album, !album.isEmpty, !hitAlbum.isEmpty {
            let want = CanvasRules.fold(album), got = CanvasRules.fold(hitAlbum)
            if got == want { score += 20 } else if got.contains(want) || want.contains(got) { score += 10 }
        }
        for word in editionWords {
            let inWanted = title.localizedCaseInsensitiveContains(word)
            let inHit = hitName.localizedCaseInsensitiveContains(word)
            if inWanted && inHit { score += 5 } else if inHit { score -= 3 }
        }
        return score
    }

    /// Editorial playlists and radio mixes have motion artwork of their own, never the track's.
    static func isCompilation(_ name: String) -> Bool {
        let lower = name.lowercased()
        return compilationMarkers.contains { lower.contains($0) }
    }

    static func albumId(_ song: [String: Any]) -> String? {
        if let first = (((song["relationships"] as? [String: Any])?["albums"] as? [String: Any])?["data"] as? [[String: Any]])?.first,
           let id = first["id"] as? String {
            return id.hasPrefix("pl.") ? nil : id
        }
        // .../album/<slug>/<id>?i=<song id>
        guard let url = (song["attributes"] as? [String: Any])?["url"] as? String,
              let range = url.range(of: "/album/") else { return nil }
        let tail = url[range.upperBound...].split(separator: "?").first.map(String.init) ?? ""
        let id = tail.split(separator: "/").last.map(String.init) ?? ""
        return !id.isEmpty && id.allSatisfy(\.isNumber) ? id : nil
    }

    private func fetchAlbum(_ id: String, bearer: String, title: String?, artist: String?) async -> CanvasArtwork? {
        guard let url = CanvasRules.url("\(Self.amp)/\(storefront)/albums/\(id)", [("extend", "editorialVideo")]),
              let album = (CanvasRules.object(await get(url, bearer: bearer))?["data"] as? [[String: Any]])?.first,
              let attributes = album["attributes"] as? [String: Any] else { return nil }
        let name = attributes["name"] as? String ?? ""
        if Self.isCompilation(name) { return nil }
        guard let video = attributes["editorialVideo"] as? [String: Any], let urls = Self.motionURLs(video) else { return nil }
        return CanvasArtwork(url: urls.0, fallbackURL: urls.1, title: title,
                             artist: artist ?? attributes["artistName"] as? String, album: name,
                             source: .apple, portraitURL: Self.tallURL(video))
    }

    private static func link(_ video: [String: Any], _ key: String) -> URL? {
        guard let asset = video[key] as? [String: Any] else { return nil }
        let raw = asset["video"] as? String ?? asset["videoUrl"] as? String ?? asset["hlsUrl"] as? String ?? asset["url"] as? String
        return raw.flatMap { $0.isEmpty ? nil : URL(string: $0) }
    }

    /// The 3:4 rendition Apple's own player runs under its whole phone screen.
    static func tallURL(_ video: [String: Any]) -> URL? {
        link(video, "motionDetailTall") ?? link(video, "motionTallVideo3x4")
    }

    /// The square rendition first: it fills a square sleeve without cropping.
    static func motionURLs(_ video: [String: Any]) -> (URL, URL?)? {
        let square = link(video, "motionDetailSquare") ?? link(video, "motionSquareVideo1x1")
        let raw = link(video, "motionDetailRaw")
        let tall = tallURL(video)
        guard let primary = square ?? raw ?? tall else { return nil }
        return (primary, [square, raw, tall].compactMap { $0 }.first { $0 != primary })
    }

    // MARK: Token

    /// The web player's anonymous catalogue token, picked out of its script
    /// bundle by issuer and held until shortly before it expires. A failed
    /// scrape backs off for half an hour.
    private func bearer() async -> String? {
        let now = Date()
        if let token, now < tokenExpires.addingTimeInterval(-60) { return token }
        if now < retryAfter { return nil }
        guard let page = URL(string: Self.webPlayer),
              let html = (await CanvasRules.get(page)).0.flatMap({ String(data: $0, encoding: .utf8) }) else {
            retryAfter = now.addingTimeInterval(Self.tokenRetry)
            return nil
        }
        var scripts: [String] = []
        for path in Self.matches(#"/assets/index(?:-legacy)?[~-][A-Za-z0-9_-]+\.js"#, in: html) where !scripts.contains(path) {
            scripts.append(path)
        }
        for path in scripts {
            guard let url = URL(string: "https://music.apple.com\(path)"),
                  let script = (await CanvasRules.get(url)).0.flatMap({ String(data: $0, encoding: .utf8) }) else { continue }
            var seen = Set<String>()
            let candidates = Self.matches(#"ey[A-Za-z0-9_-]+\.ey[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+"#, in: script)
                .filter { seen.insert($0).inserted && !rejected.contains($0) }
                .compactMap { jwt in Self.expiry(jwt).map { (jwt, $0) } }
                .filter { $0.1 > now }
            guard let pick = candidates.first(where: { Self.isWebPlayerToken($0.0) }) ?? candidates.first else { continue }
            token = pick.0
            tokenExpires = pick.1
            return pick.0
        }
        retryAfter = now.addingTimeInterval(Self.tokenRetry)
        return nil
    }

    /// A catalogue read; a 401 strikes the token off so the next lookup scrapes another.
    private func get(_ url: URL, bearer: String) async -> Data? {
        let (data, status) = await CanvasRules.get(url, headers: [
            "Authorization": "Bearer \(bearer)",
            "Origin": "https://music.apple.com",
            "Referer": "https://music.apple.com/",
        ])
        if status == 401 {
            rejected.insert(bearer)
            if token == bearer { token = nil; tokenExpires = .distantPast }
        }
        return data
    }

    static func matches(_ pattern: String, in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap {
            Range($0.range, in: text).map { String(text[$0]) }
        }
    }

    static func base64URL(_ part: Substring) -> String? {
        var text = part.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while text.count % 4 != 0 { text += "=" }
        return Data(base64Encoded: text).flatMap { String(data: $0, encoding: .utf8) }
    }

    /// The web player's token names itself in the header's `kid` or the payload's `iss`.
    static func isWebPlayerToken(_ jwt: String) -> Bool {
        let parts = jwt.split(separator: ".")
        guard parts.count >= 2 else { return false }
        return base64URL(parts[0])?.contains("WebPlayKid") == true || base64URL(parts[1])?.contains("AMPWebPlay") == true
    }

    static func expiry(_ jwt: String) -> Date? {
        let parts = jwt.split(separator: ".")
        guard parts.count >= 2, let payload = base64URL(parts[1]),
              let value = matches(#""exp"\s*:\s*\d+"#, in: payload).first,
              let seconds = Double(value.filter(\.isNumber)) else { return nil }
        return Date(timeIntervalSince1970: seconds)
    }
}

// MARK: - Tidal

/// Tidal's video covers: square 1280px clips some albums ship instead of a
/// still, read through its public embed player's search (TidalCanvas.kt).
enum TidalCanvas {
    private static let search = "https://api.tidal.com/v1/search"
    /// The token Tidal's public embed player ships; read-only, no account.
    private static let embedToken = "vNVdglQOjFJJGG2U"

    static func search(title: String, artist: String, album: String?) async -> CanvasArtwork? {
        let query = (album?.isEmpty ?? true) ? "\(artist) \(title)" : "\(album!) \(artist) \(title)"
        guard let url = CanvasRules.url(search, [("query", query), ("limit", "10"), ("types", "TRACKS"), ("countryCode", CanvasRules.region)]),
              let root = CanvasRules.object(await CanvasRules.get(url, headers: ["X-Tidal-Token": embedToken]).0),
              let items = (root["tracks"] as? [String: Any])?["items"] as? [[String: Any]] else { return nil }
        for track in items {
            guard let name = track["title"] as? String else { continue }
            let artists = (track["artists"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }
            // Checked here: the right track is often further down the list than the first with a cover.
            guard isMatch(name, artists, want: title, wantArtist: artist) else { continue }
            let albumObject = track["album"] as? [String: Any]
            guard let cover = albumObject?["videoCover"] as? String, let video = coverURL(cover) else { continue }
            return CanvasArtwork(url: video, title: name, artist: artists.isEmpty ? nil : artists.joined(separator: ", "),
                                 album: albumObject?["title"] as? String)
        }
        return nil
    }

    static func searchAlbum(album: String, artist: String) async -> CanvasArtwork? {
        guard let url = CanvasRules.url(search, [("query", "\(album) \(artist)"), ("limit", "10"), ("types", "ALBUMS"), ("countryCode", CanvasRules.region)]),
              let root = CanvasRules.object(await CanvasRules.get(url, headers: ["X-Tidal-Token": embedToken]).0),
              let items = (root["albums"] as? [String: Any])?["items"] as? [[String: Any]] else { return nil }
        for record in items {
            guard let name = record["title"] as? String else { continue }
            let artists = (record["artists"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }
            guard isMatch(name, artists, want: album, wantArtist: artist),
                  let cover = record["videoCover"] as? String, let video = coverURL(cover) else { continue }
            return CanvasArtwork(url: video, title: name, artist: artists.isEmpty ? nil : artists.joined(separator: ", "), album: name)
        }
        return nil
    }

    /// Exact on the name, and every artist asked for credited.
    static func isMatch(_ name: String, _ artists: [String], want: String, wantArtist: String) -> Bool {
        guard CanvasRules.fold(name) == CanvasRules.fold(want) else { return false }
        let wanted = CanvasRules.splitArtists(wantArtist)
        let credited = artists.map(CanvasRules.fold).filter { !$0.isEmpty }
        return !wanted.isEmpty && !credited.isEmpty && wanted.allSatisfy(credited.contains)
    }

    /// Five dash-separated segments spell the clip's path on the CDN.
    static func coverURL(_ id: String) -> URL? {
        let parts = id.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 5 else { return nil }
        return URL(string: "https://resources.tidal.com/videos/\(parts.joined(separator: "/"))/1280x1280.mp4")
    }
}

// MARK: - Community index

/// A hand-curated song → looping video index, one JSON file held for half an
/// hour: the only source that reaches back catalogue (CommunityCanvas.kt).
actor CommunityCanvas {
    static let shared = CommunityCanvas()

    private static let manifestURL = URL(string: "https://vivimusicanvas.mkmdevilmi.workers.dev/canvas.json")!
    private static let ttl: TimeInterval = 30 * 60

    struct Entry {
        var song: String
        var artist: String
        var album: String
        var url: URL
    }

    private var entries: [Entry] = []
    private var fetchedAt = Date.distantPast

    func search(title: String, artist: String, album: String?) async -> CanvasArtwork? {
        Self.find(in: await manifest(), title: title, artist: artist, album: album)
    }

    /// Contributors write titles as they please, so this matches on containment; the album keeps it honest.
    static func find(in index: [Entry], title: String, artist: String, album: String?) -> CanvasArtwork? {
        let wantTitle = CanvasRules.fold(title), wantArtist = CanvasRules.fold(artist)
        let wantAlbum = album.map(CanvasRules.fold) ?? ""
        guard let hit = index.first(where: { entry in
            let song = CanvasRules.fold(entry.song), credited = CanvasRules.fold(entry.artist), listed = CanvasRules.fold(entry.album)
            let titleOK = !song.isEmpty && (wantTitle.contains(song) || song.contains(wantTitle))
            let artistOK = !credited.isEmpty && (wantArtist.contains(credited) || credited.contains(wantArtist))
            let albumOK = listed.isEmpty || wantAlbum.isEmpty || listed == wantAlbum
            return titleOK && artistOK && albumOK
        }) else { return nil }
        return CanvasArtwork(url: hit.url, title: hit.song, artist: hit.artist, album: hit.album.isEmpty ? nil : hit.album)
    }

    func searchAlbum(album: String, artist: String) async -> CanvasArtwork? {
        let wantAlbum = CanvasRules.fold(album), wantArtist = CanvasRules.fold(artist)
        guard !wantAlbum.isEmpty else { return nil }
        guard let hit = await manifest().first(where: { entry in
            let credited = CanvasRules.fold(entry.artist)
            return CanvasRules.fold(entry.album) == wantAlbum && !credited.isEmpty
                && (wantArtist.contains(credited) || credited.contains(wantArtist))
        }) else { return nil }
        return CanvasArtwork(url: hit.url, title: hit.album, artist: hit.artist, album: hit.album)
    }

    private func manifest() async -> [Entry] {
        let now = Date()
        // A failed fetch is not retried for the same half hour, as on Android.
        if now.timeIntervalSince(fetchedAt) < Self.ttl { return entries }
        let items = CanvasRules.object(await CanvasRules.get(Self.manifestURL).0)?["items"] as? [[String: Any]] ?? []
        let parsed = Self.parse(items)
        // A failed fetch keeps whatever was already held.
        if !parsed.isEmpty { entries = parsed }
        fetchedAt = now
        return entries
    }

    static func parse(_ items: [[String: Any]]) -> [Entry] {
        items.compactMap { item in
            guard let song = item["song"] as? String, let artist = item["artist"] as? String,
                  let raw = item["url"] as? String, let url = URL(string: raw) else { return nil }
            return Entry(song: song, artist: artist, album: item["album"] as? String ?? "", url: url)
        }
    }
}
