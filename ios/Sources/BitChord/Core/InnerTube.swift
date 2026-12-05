import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

enum InnerTubeError: LocalizedError {
    case http(Int)
    case malformed
    case noStream(String)
    case refused(String)

    var errorDescription: String? {
        switch self {
        case .refused(let why): "YouTube Music a refusé : \(why)"
        case .http(let code): "YouTube a répondu \(code)"
        case .malformed: "Réponse YouTube illisible"
        case .noStream(let why): "Aucun flux lisible (\(why))"
        }
    }
}

/// The identity a request claims. Player clients follow InnerTubeX's live
/// catalog (MetrolistGroup/innertubex, `PlaybackClientCatalog.kt`), which the
/// Android app uses and which records which clients still play without a PO
/// token. As of its 2026-11 benchmarks:
///  - VISIONOS 0.1 returns direct audio when the request carries visitorData;
///  - IOS_PRODUCER returns unciphered progressive itag 18 (AAC ~96 kbps);
///  - IOS and ANDROID_VR are listed as broken (SABR-only, or 403 after 512 KiB).
struct ClientInfo {
    let name: String
    let id: String
    let version: String
    let userAgent: String
    var origin: String? = nil
    var extraContext: [String: Any] = [:]
    /// Ask the player on music.youtube.com rather than www.youtube.com.
    var musicPlayerEndpoint = false
    /// Whether media fetches must repeat this client's User-Agent.
    var mediaUserAgent = true

    var label: String { "\(name) \(version)" }

    static let musicOrigin = "https://music.youtube.com"
    static let wwwOrigin = "https://www.youtube.com"

    static let webUserAgent =
        "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/141.0.0.0 Safari/537.36"

    static let webRemix = ClientInfo(
        name: "WEB_REMIX", id: "67", version: "1.20260707.12.00",
        userAgent: webUserAgent, origin: musicOrigin
    )

    /// youtube.com in a browser: the plain YouTube search.
    static let web = ClientInfo(
        name: "WEB", id: "1", version: "2.20260707.00.00",
        userAgent: webUserAgent, origin: wwwOrigin
    )

    static let visionOS01 = ClientInfo(
        name: "VISIONOS", id: "101", version: "0.1",
        userAgent: "Mozilla/5.0 (Macintosh; Intel Mac OS X 14_6) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Safari/605.1.15",
        origin: musicOrigin,
        extraContext: [
            "osName": "VISION_OS", "osVersion": "1.3",
            "deviceMake": "Apple", "deviceModel": "RealityDevice14,1",
            "platform": "MOBILE",
        ],
        musicPlayerEndpoint: true,
        mediaUserAgent: false
    )

    static let visionOS = ClientInfo(
        name: "VISIONOS", id: "101", version: "1.02",
        userAgent: "Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15",
        origin: musicOrigin,
        extraContext: [
            "osName": "visionOS", "osVersion": "26.5.23O471",
            "deviceMake": "Apple", "deviceModel": "RealityDevice17,1",
        ],
        musicPlayerEndpoint: true,
        mediaUserAgent: false
    )

    static let iosProducer = ClientInfo(
        name: "IOS_PRODUCER", id: "92", version: "0.10",
        userAgent: "com.google.ios.youtubeproducer/0.10 (iPhone16,2; U; CPU iOS 18_6_2 like Mac OS X;)",
        origin: wwwOrigin,
        extraContext: [
            "osName": "iPhone", "osVersion": "18.6.2.22G100",
            "deviceMake": "Apple", "deviceModel": "iPhone16,2",
        ]
    )

    /// The Android Music app: the only client YouTube gives timed lyrics to.
    static let androidMusic = ClientInfo(
        name: "ANDROID_MUSIC", id: "21", version: "7.21.50",
        userAgent: "com.google.android.apps.youtube.music/7.21.50 (Linux; U; Android 14) gzip",
        extraContext: ["osName": "Android", "osVersion": "14", "androidSdkVersion": 34, "platform": "MOBILE"]
    )

    static let ios = ClientInfo(
        name: "IOS", id: "5", version: "21.26.4",
        userAgent: "com.google.ios.youtube/21.26.4 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)",
        origin: wwwOrigin,
        extraContext: [
            "deviceMake": "Apple", "deviceModel": "iPhone16,2",
            "osName": "iPhone", "osVersion": "18.3.2.22D82",
        ]
    )
}

/// A signed-in YouTube Music session: the cookies of music.youtube.com and
/// which account in them is meant (one Google login can hold several).
struct AccountSession: Codable, Equatable {
    var cookie: String
    var dataSyncId: String?
    var authUser: String = "0"
    var visitorData: String?
    var name: String?
    var handle: String?
    var photoURL: URL?

    /// The cookie Google signs requests with.
    var sapisid: String? {
        let jar = Dictionary(cookie.split(separator: ";").compactMap { entry -> (String, String)? in
            let parts = entry.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty else { return nil }
            return (parts[0], parts[1])
        }, uniquingKeysWith: { first, _ in first })
        return ["SAPISID", "__Secure-3PAPISID", "__Secure-1PAPISID"].lazy.compactMap { jar[$0] }.first
    }

    /// `SAPISIDHASH {ts}_{sha1("{ts} {SAPISID} {origin}")}`, as the web client sends.
    func authorization(origin: String, now: Date = Date()) -> String? {
        guard let sapisid else { return nil }
        let timestamp = Int(now.timeIntervalSince1970)
        return "SAPISIDHASH \(timestamp)_\(SHA1.hex("\(timestamp) \(sapisid) \(origin)"))"
    }
}

enum AccountError: LocalizedError {
    case noCookie, signedOut

    var errorDescription: String? {
        switch self {
        case .noCookie: return "Cookie de connexion introuvable (SAPISID)"
        case .signedOut: return "YouTube Music ne reconnaît pas cette session"
        }
    }
}

/// The YouTube Music client: anonymous, or signed in once a session is set.
final class InnerTube: @unchecked Sendable {
    static let shared = InnerTube()

    private let musicHost = "https://music.youtube.com"
    private let youtubeHost = "https://www.youtube.com"
    private let lock = NSLock()
    private var _visitorData: String?
    private var _session: AccountSession?

    private var visitorData: String? {
        get { lock.lock(); defer { lock.unlock() }; return _visitorData }
        set { lock.lock(); _visitorData = newValue; lock.unlock() }
    }

    /// Set by the account store; nil browses as a guest.
    var session: AccountSession? {
        get { lock.lock(); defer { lock.unlock() }; return _session }
        set {
            lock.lock()
            _session = newValue
            // A visitor id belongs to a session: never mix an anonymous one with an account.
            _visitorData = newValue?.visitorData
            lock.unlock()
        }
    }

    // MARK: Account

    /// Checks a cookie against music.youtube.com and reads which account it is.
    func signIn(cookie: String) async throws -> AccountSession {
        var candidate = AccountSession(cookie: cookie)
        guard candidate.sapisid != nil else { throw AccountError.noCookie }
        // The page's ytcfg says whether the cookie is signed in, and as whom.
        var request = URLRequest(url: URL(string: "\(musicHost)/")!)
        request.httpShouldHandleCookies = false
        request.setValue(ClientInfo.webUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(Locale.preferredLanguages.first ?? "en", forHTTPHeaderField: "Accept-Language")
        request.setValue(cookie, forHTTPHeaderField: "Cookie")
        request.setValue(candidate.authorization(origin: musicHost), forHTTPHeaderField: "Authorization")
        let (data, _) = try await URLSession.shared.data(for: request)
        let html = String(decoding: data, as: UTF8.self)
        func config(_ key: String) -> String? {
            guard let range = html.range(of: "\"\(key)\"\\s*:\\s*\"?([^\",}]*)", options: .regularExpression) else { return nil }
            let match = String(html[range])
            guard let colon = match.firstIndex(of: ":") else { return nil }
            let value = match[match.index(after: colon)...].trimmingCharacters(in: CharacterSet(charactersIn: " \""))
            return value.isEmpty ? nil : value
        }
        guard config("LOGGED_IN") == "true" else { throw AccountError.signedOut }
        if let delegated = config("DELEGATED_SESSION_ID") {
            candidate.dataSyncId = delegated
        } else if let raw = config("DATASYNC_ID") {
            let parts = raw.components(separatedBy: "||")
            candidate.dataSyncId = parts.count > 1 && !parts[1].isEmpty ? parts[1] : (parts.first.flatMap { $0.isEmpty ? nil : $0 })
        }
        candidate.authUser = config("SESSION_INDEX") ?? "0"
        candidate.visitorData = config("VISITOR_DATA")
        session = candidate
        if let menu = try? await post("account/account_menu", extra: [:]),
           let header = JSONWalk.collect(menu, "activeAccountHeaderRenderer").first {
            candidate.name = header.o("accountName")?.runsText
            candidate.handle = [header.o("channelHandle")?.runsText, header.o("email")?.runsText]
                .compactMap { $0 }.first { !$0.isEmpty }
            candidate.photoURL = Parser.bestThumbnail(header.o("accountPhoto")?.a("thumbnails") ?? [], size: 120)
            session = candidate
        }
        return candidate
    }

    /// The account's library pages, as browse routes.
    struct LibraryEntry: Identifiable {
        let icon: String
        let route: BrowseRoute
        var id: String { route.browseId }
    }

    static let libraryRoutes: [LibraryEntry] = [
        LibraryEntry(icon: "heart.fill", route: BrowseRoute(browseId: "VLLM", title: "Titres aimés")),
        LibraryEntry(icon: "music.note.list", route: BrowseRoute(browseId: "FEmusic_liked_playlists", title: "Playlists")),
        LibraryEntry(icon: "square.stack", route: BrowseRoute(browseId: "FEmusic_liked_albums", title: "Albums")),
        LibraryEntry(icon: "music.mic", route: BrowseRoute(browseId: "FEmusic_library_corpus_artists", title: "Artistes")),
        LibraryEntry(icon: "sparkles", route: BrowseRoute(browseId: "FEmusic_mixed_for_you", title: "Mixes pour toi")),
        LibraryEntry(icon: "clock.arrow.circlepath", route: BrowseRoute(browseId: "FEmusic_history", title: "Historique YouTube")),
    ]

    private var hl: String { Locale.current.language.languageCode?.identifier ?? "en" }
    private var gl: String { Locale.current.region?.identifier ?? "US" }

    // MARK: Public API

    func home() async throws -> [HomeShelf] {
        try await homeFeed().shelves
    }

    // MARK: Home (YtMusicRepository.home and friends)

    /// The browses that add shelves to Home, each shown as soon as it lands.
    static let homeSupplementBrowseIds = ["FEmusic_new_releases", "FEmusic_explore"]
    /// The lead shelf's title; drawn as rows and localised as "Récents".
    static let recentsTitle = "Recents"
    private static let recentsLimit = 20

    /// The personalised feed and its own continuation, which signed in keeps
    /// paging into more shelves as the page scrolls.
    func homeFeed() async throws -> HomeFeed {
        let json = try await browse("FEmusic_home")
        return HomeFeed(shelves: Parser.homeShelves(json), continuation: Parser.continuationToken(json))
    }

    /// The next page of Home.
    func moreHome(_ token: String) async throws -> HomeFeed {
        let json = try await post(
            "browse",
            query: [("ctoken", token), ("continuation", token), ("type", "next")],
            extra: ["continuation": token]
        )
        return HomeFeed(shelves: Parser.homeShelves(json), continuation: Parser.continuationToken(json))
    }

    /// The shelves of one supplementary browse.
    func homeSupplement(_ browseId: String) async throws -> [HomeShelf] {
        Parser.homeShelves(try await browse(browseId))
    }

    /// The lead shelf: the account's history, newest first, twenty tracks.
    /// YouTube's own "Listen again" ranks by how often, so it lags a change of
    /// mood; the history reflects a play at once. Nil signed out.
    func homeRecentlyPlayed() async throws -> HomeShelf? {
        guard session != nil else { return nil }
        let songs = (try? await recentHistory()) ?? []
        var seen = Set<String>()
        let recent = songs.filter { seen.insert($0.videoId).inserted }.prefix(Self.recentsLimit)
        guard !recent.isEmpty else { return nil }
        return HomeShelf(
            title: Self.recentsTitle,
            strapline: nil,
            items: recent.map {
                ShelfItem(title: $0.title, subtitle: $0.artist, thumbnailURL: $0.thumbnailURL,
                          videoId: $0.videoId, browseId: nil, isVideo: $0.isVideo)
            },
            isList: true
        )
    }

    func explore() async throws -> [HomeShelf] {
        Parser.homeShelves(try await browse("FEmusic_explore"))
    }

    func moods() async throws -> [MoodSection] {
        Parser.moods(try await browse("FEmusic_moods_and_genres"))
    }

    /// A playlist's next hundred rows, and any suggestions that came with them.
    func pageContinuation(_ token: String, fallbackArtist: String? = nil, fallbackThumbnail: URL? = nil) async throws -> PlaylistShelfPage {
        let json = try await post(
            "browse",
            query: [("ctoken", token), ("continuation", token), ("type", "next")],
            extra: ["continuation": token]
        )
        return Parser.playlistShelf(json, fallbackArtist: fallbackArtist, fallbackThumbnail: fallbackThumbnail)
            ?? PlaylistShelfPage(songs: Parser.songs(json, fallbackArtist: fallbackArtist, fallbackThumbnail: fallbackThumbnail),
                                 suggested: [], continuation: nil)
    }

    /// Who wrote, produced and performed a track, off YouTube Music's credits
    /// page (MPTC + video id); empty when it has none or cannot be read.
    func songCredits(videoId: String) async -> [SongCredit] {
        guard let json = try? await browse("MPTC" + videoId) else { return [] }
        return SongInfoRepository.parseCreditsPage(json)
    }

    func page(_ route: BrowseRoute) async throws -> BrowsePage {
        Parser.page(try await browse(route.browseId, params: route.params), fallbackTitle: route.title)
    }

    // MARK: Search (YtMusicRepository.searchPage and friends)

    /// The first page of a search. Signed in by default, as the Android app
    /// asks it: YouTube ranks a search by the account's listening.
    func searchPage(_ query: String, filter: SearchFilter, anonymous: Bool = false) async throws -> SearchPage {
        var extra: [String: Any] = ["query": query]
        if let params = filter.params { extra["params"] = params }
        if filter == .youtube {
            return Parser.youtubeSearch(try await post("search", client: .web, host: ClientInfo.wwwOrigin, extra: extra))
        }
        let json = try await post("search", anonymous: anonymous, extra: extra)
        return Parser.searchPage(json, includeVideos: filter == .videos)
    }

    /// The next page of a search, asked only when the list reaches its end.
    func searchContinuation(_ token: String, filter: SearchFilter) async throws -> SearchPage {
        if filter == .youtube {
            return Parser.youtubeSearch(try await post("search", client: .web, host: ClientInfo.wwwOrigin, extra: ["continuation": token]))
        }
        let json = try await post(
            "search",
            query: [("ctoken", token), ("continuation", token), ("type", "next")],
            extra: ["continuation": token]
        )
        return Parser.searchPage(json, includeVideos: filter == .videos)
    }

    /// The songs of a search, first page only, for callers that need candidates.
    func searchSongs(_ query: String) async throws -> [Song] {
        try await searchPage(query, filter: .songs).rows.compactMap(\.song)
    }

    /// What YouTube Music would complete a half-typed query to.
    func searchSuggestions(_ input: String) async throws -> [String] {
        Parser.searchSuggestions(try await post("music/get_search_suggestions", extra: ["input": input]))
    }

    /// Live cards for the typeahead: the suggestion endpoint's own songs and
    /// artists, signed in and kept out of the account's search history; only
    /// when it has none, an anonymous search.
    func searchTypeahead(_ input: String) async throws -> SearchPage {
        let suggestions = try await post("music/get_search_suggestions", extra: ["input": input])
        let cards = Parser.searchPage(suggestions).rows
        if !cards.isEmpty { return SearchPage(rows: cards, continuation: nil) }
        return Parser.searchPage(try await post("search", anonymous: true, extra: ["query": input]))
    }

    /// The radio YouTube Music builds from a song ("RDAMVM" + id).
    /// `preferVideo`: each song/video pair stands as its video (a station
    /// playing on from a music video), not as both halves.
    func radio(videoId: String, preferVideo: Bool = false) async throws -> [Song] {
        let json = try await post("next", extra: [
            "videoId": videoId,
            "playlistId": "RDAMVM\(videoId)",
            "isAudioOnly": true,
            "enablePersistentPlaylistPanel": true,
        ])
        return Parser.watchQueue(json, preferVideo: preferVideo)
    }

    func player(videoId: String, client: ClientInfo) async throws -> JSON {
        if visitorData == nil { await ensureVisitorData() }
        var extra: [String: Any] = [
            "videoId": videoId,
            "contentCheckOk": true,
            "racyCheckOk": true,
        ]
        if !client.musicPlayerEndpoint { extra["videoCheckOk"] = true }
        return try await post(
            "player", client: client,
            host: client.musicPlayerEndpoint ? musicHost : youtubeHost,
            extra: extra
        )
    }

    // MARK: Account actions (Innertube.kt: rate, playlist/*, subscription/*)

    enum LikeStatus { case like, dislike, indifferent }

    private func requireSession() throws {
        if session == nil { throw AccountError.signedOut }
    }

    private func checkError(_ response: JSON) throws {
        if let error = response.o("error") {
            throw InnerTubeError.refused(error.s("message") ?? "refusé")
        }
    }

    func rate(videoId: String, _ status: LikeStatus) async throws {
        try requireSession()
        let endpoint: String
        switch status {
        case .like: endpoint = "like/like"
        case .dislike: endpoint = "like/dislike"
        case .indifferent: endpoint = "like/removelike"
        }
        try checkError(try await post(endpoint, extra: ["target": ["videoId": videoId]]))
    }

    /// Saves a playlist or album (its playlist id) to the library, or removes it.
    func savePlaylist(_ playlistId: String, saved: Bool) async throws {
        try requireSession()
        let id = playlistId.hasPrefix("VL") ? String(playlistId.dropFirst(2)) : playlistId
        try checkError(try await post(saved ? "like/like" : "like/removelike", extra: ["target": ["playlistId": id]]))
    }

    func setSubscribed(channelId: String, _ subscribed: Bool) async throws {
        try requireSession()
        let endpoint = subscribed ? "subscription/subscribe" : "subscription/unsubscribe"
        try checkError(try await post(endpoint, extra: ["channelIds": [channelId]]))
    }

    /// Creates a private playlist, optionally with songs; returns its id.
    func createPlaylist(title: String, videoIds: [String] = [], privacy: String = "PRIVATE") async throws -> String {
        try requireSession()
        var extra: [String: Any] = ["title": title, "description": "", "privacyStatus": privacy]
        if !videoIds.isEmpty { extra["videoIds"] = videoIds }
        let response = try await post("playlist/create", extra: extra)
        try checkError(response)
        guard let id = response.s("playlistId") else { throw InnerTubeError.malformed }
        return id
    }

    func deletePlaylist(_ playlistId: String) async throws {
        try requireSession()
        let id = playlistId.hasPrefix("VL") ? String(playlistId.dropFirst(2)) : playlistId
        try checkError(try await post("playlist/delete", extra: ["playlistId": id]))
    }

    private func editPlaylist(_ playlistId: String, actions: [[String: Any]]) async throws {
        try requireSession()
        let id = playlistId.hasPrefix("VL") ? String(playlistId.dropFirst(2)) : playlistId
        let response = try await post("browse/edit_playlist", extra: ["playlistId": id, "actions": actions])
        try checkError(response)
        if let status = response.s("status"), status != "STATUS_SUCCEEDED" {
            throw InnerTubeError.refused(status)
        }
    }

    func addToPlaylist(_ playlistId: String, videoIds: [String]) async throws {
        try await editPlaylist(playlistId, actions: videoIds.map { ["action": "ACTION_ADD_VIDEO", "addedVideoId": $0] })
    }

    func removeFromPlaylist(_ playlistId: String, song: Song) async throws {
        guard let setVideoId = song.setVideoId else { throw InnerTubeError.malformed }
        try await editPlaylist(playlistId, actions: [[
            "action": "ACTION_REMOVE_VIDEO", "setVideoId": setVideoId, "removedVideoId": song.videoId,
        ]])
    }

    /// Saves a new running order, sent as the fewest moves from `current` to
    /// `target` (set-video-ids), fifty to a request (reorderPlaylist).
    func reorderPlaylist(_ playlistId: String, current: [String], target: [String]) async throws {
        let moves = PlaylistOrder.moves(current: current, target: target)
        var start = 0
        while start < moves.count {
            let batch = moves[start..<min(start + 50, moves.count)]
            try await editPlaylist(playlistId, actions: batch.map { move -> [String: Any] in
                var action: [String: Any] = ["action": "ACTION_MOVE_VIDEO_BEFORE", "setVideoId": move.setVideoId]
                if let before = move.before { action["movedSetVideoIdSuccessor"] = before }
                return action
            })
            start += 50
        }
    }

    /// Every entry of a playlist as YouTube has it now, all its pages followed
    /// (playlistEntries): what the reorder page starts from.
    func playlistEntries(_ route: BrowseRoute) async throws -> [Song] {
        let first = try await page(route)
        var songs = first.songs
        var seen = Set(songs.map { $0.setVideoId ?? $0.videoId })
        var token = first.continuation
        var pages = 0
        while let next = token, pages < 60 {
            pages += 1
            let more = try await pageContinuation(next, fallbackArtist: first.credit, fallbackThumbnail: first.thumbnailURL)
            let added = more.songs.filter { seen.insert($0.setVideoId ?? $0.videoId).inserted }
            songs += added
            token = added.isEmpty ? nil : more.continuation
        }
        return songs
    }

    func renamePlaylist(_ playlistId: String, title: String) async throws {
        try await editPlaylist(playlistId, actions: [["action": "ACTION_SET_PLAYLIST_NAME", "playlistName": title]])
    }

    /// The account's own playlists, for "Add to playlist" (editable ones first).
    func ownPlaylists() async throws -> [ShelfItem] {
        try requireSession()
        let page = try await page(BrowseRoute(browseId: "FEmusic_liked_playlists", title: "Playlists"))
        return page.shelves.flatMap(\.items).filter {
            guard let id = $0.browseId else { return false }
            // Liked music and auto playlists can't take songs.
            return id.hasPrefix("VL") && !id.hasPrefix("VLRD") && id != "VLLM" && id != "VLSE"
        }
    }

    // MARK: Play reporting (so plays reach the account's history and recommendations)

    struct PlaybackTracking {
        let playbackURL: String
        let watchtimeURL: String?
    }

    func playbackTracking(videoId: String) async -> PlaybackTracking? {
        guard session != nil else { return nil }
        let response = try? await post("player", extra: [
            "videoId": videoId,
            "contentCheckOk": true,
            "racyCheckOk": true,
            "playbackContext": ["contentPlaybackContext": [
                "html5Preference": "HTML5_PREF_WANTS",
                "referer": "\(musicHost)/watch?v=\(videoId)",
            ] as [String: Any]],
        ])
        guard let tracking = response?.o("playbackTracking"),
              let playback = tracking.o("videostatsPlaybackUrl")?.s("baseUrl") else { return nil }
        return PlaybackTracking(playbackURL: playback, watchtimeURL: tracking.o("videostatsWatchtimeUrl")?.s("baseUrl"))
    }

    static func newCPN() -> String {
        let alphabet = Array("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_")
        return String((0..<16).map { _ in alphabet.randomElement()! })
    }

    /// The stats pings the web player sends; `watchedSeconds` nil is the start ping.
    func pingStats(_ baseURL: String, cpn: String, watchedSeconds: Int? = nil, final: Bool = false) async {
        guard let session, var components = URLComponents(string: baseURL) else { return }
        var items = components.queryItems ?? []
        items += [
            URLQueryItem(name: "ver", value: "2"), URLQueryItem(name: "c", value: "WEB_REMIX"),
            URLQueryItem(name: "cver", value: ClientInfo.webRemix.version), URLQueryItem(name: "cpn", value: cpn),
            URLQueryItem(name: "cplayer", value: "UNIPLAYER"), URLQueryItem(name: "hl", value: hl),
            URLQueryItem(name: "cr", value: gl),
        ]
        if let watchedSeconds {
            items += [
                URLQueryItem(name: "st", value: "0"), URLQueryItem(name: "et", value: String(watchedSeconds)),
                URLQueryItem(name: "cmt", value: String(watchedSeconds)),
                URLQueryItem(name: "state", value: final ? "paused" : "playing"),
            ]
            if final { items.append(URLQueryItem(name: "final", value: "1")) }
        }
        components.queryItems = items
        guard let url = components.url else { return }
        var request = URLRequest(url: url)
        request.httpShouldHandleCookies = false
        request.setValue(ClientInfo.webUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(musicHost, forHTTPHeaderField: "Origin")
        request.setValue(musicHost, forHTTPHeaderField: "X-Origin")
        request.setValue("\(musicHost)/", forHTTPHeaderField: "Referer")
        request.setValue(session.cookie, forHTTPHeaderField: "Cookie")
        request.setValue(session.authUser, forHTTPHeaderField: "X-Goog-AuthUser")
        request.setValue(session.authorization(origin: musicHost), forHTTPHeaderField: "Authorization")
        if let visitor = visitorData { request.setValue(visitor, forHTTPHeaderField: "X-Goog-Visitor-Id") }
        _ = try? await URLSession.shared.data(for: request)
    }

    // MARK: Lyrics

    /// The watch page of a video, whose tabs hold the Lyrics one.
    func next(videoId: String) async throws -> JSON {
        try await post("next", extra: ["videoId": videoId, "playlistId": "RDAMVM\(videoId)", "isAudioOnly": true])
    }

    /// youtube.com's own watch page answer, which carries the "Most replayed" markers.
    func webNext(videoId: String) async throws -> JSON {
        try await post("next", client: .web, host: ClientInfo.wwwOrigin, anonymous: true, extra: ["videoId": videoId])
    }

    /// A browse page asked as the Android Music app, anonymously: its lyrics
    /// page carries `timedLyricsData`, the web one only plain text.
    func browseMobile(_ browseId: String, params: String? = nil) async throws -> JSON {
        var extra: [String: Any] = ["browseId": browseId]
        if let params { extra["params"] = params }
        return try await post("browse", client: .androidMusic, extra: extra)
    }

    /// The same page as the web client sees it.
    func browseLyrics(_ browseId: String, params: String? = nil) async throws -> JSON {
        try await browse(browseId, params: params)
    }

    // MARK: Top Picks (YtMusicRepository: artistLanding, watchQueue, mixedForYou, recentHistory)

    /// The artist's landing page alone, one request: header, Mix and Shuffle, the first card of each shelf.
    func artistLanding(_ browseId: String) async throws -> ArtistLanding {
        Parser.artistLanding(try await browse(browseId))
    }

    /// The queue a watch target starts (a mix, a playlist radio, an artist's
    /// Mix or Shuffle). Music videos are dropped, as everywhere a queue is
    /// built for the listener rather than picked by them.
    func watchQueue(_ target: WatchTarget) async throws -> [Song] {
        Parser.watchQueue(try await nextPlaylist(target.playlistId, videoId: target.videoId, params: target.params))
            .filter { !$0.isVideo }
    }

    /// A playlist's tracks as a watch queue, each as audio where YouTube pairs it.
    func playlistAsAudio(_ playlistId: String) async throws -> [Song] {
        Parser.watchQueue(try await nextPlaylist(playlistId), preferAudio: true)
    }

    private func nextPlaylist(_ playlistId: String, videoId: String? = nil, params: String? = nil) async throws -> JSON {
        var extra: [String: Any] = ["playlistId": playlistId, "isAudioOnly": true]
        if let videoId { extra["videoId"] = videoId }
        if let params { extra["params"] = params }
        return try await post("next", extra: extra)
    }

    /// The signed-in "Mixed for you" page: Supermix, Discover Mix, New Release Mix, My Mixes.
    func mixedForYou() async throws -> [ShelfItem] {
        guard session != nil else { return [] }
        return Parser.twoRowItemsDeep(try await browse("FEmusic_mixed_for_you"))
    }

    /// The mixes, each beside its English title (mixedForYouKeyed): the page
    /// names a mix's kind only in its title, which YouTube translates, so in
    /// another language it is read twice and matched by playlist id. A card
    /// missing from the English read keeps its own title.
    func mixedForYouKeyed() async throws -> [KeyedMix] {
        guard session != nil else { return [] }
        async let shown = browse("FEmusic_mixed_for_you")
        let english: [ShelfItem]?
        if hl.hasPrefix("en") {
            english = nil
        } else {
            english = (try? await browse("FEmusic_mixed_for_you", language: "en")).map { Parser.twoRowItemsDeep($0) }
        }
        let items = Parser.twoRowItemsDeep(try await shown)
        var titles: [String: String] = [:]
        for item in english ?? [] where titles[item.browseId ?? item.title] == nil {
            titles[item.browseId ?? item.title] = item.title
        }
        return items.map { KeyedMix(item: $0, englishTitle: titles[$0.browseId ?? $0.title] ?? $0.title) }
    }

    /// A mood or genre category's playlist shelves, kept for the process.
    func moodShelves(_ params: String) async throws -> [HomeShelf] {
        if let cached = memo.withLock({ $0.moods[params] }) { return cached }
        let shelves = Parser.homeShelves(try await browse("FEmusic_moods_and_genres_category", params: params))
        memo.withLock { $0.moods[params] = shelves }
        return shelves
    }

    /// The account's listening history, at most two minutes old (recentHistory).
    func recentHistory() async throws -> [Song] {
        guard let cookie = session?.cookie else { return [] }
        let now = Date()
        if let cached = memo.withLock({ $0.history }), cached.cookie == cookie, now.timeIntervalSince(cached.at) < 120 {
            return cached.songs
        }
        var seen = Set<String>()
        let songs = Parser.songs(try await browse("FEmusic_history")).filter { seen.insert($0.videoId).inserted }
        memo.withLock { $0.history = (cookie, now, songs) }
        return songs
    }

    private struct Memo {
        var moods: [String: [HomeShelf]] = [:]
        var history: (cookie: String, at: Date, songs: [Song])?
    }

    private let memo = Locked(Memo())

    // MARK: Plumbing

    private func browse(_ browseId: String, params: String? = nil, language: String? = nil) async throws -> JSON {
        var extra: [String: Any] = ["browseId": browseId]
        if let params { extra["params"] = params }
        return try await post("browse", language: language, extra: extra)
    }

    /// A visitor id, as the web player gets one before anything else. Some
    /// player clients answer "sign in to confirm you're not a bot" without it.
    private func ensureVisitorData() async {
        var request = URLRequest(url: URL(string: "\(youtubeHost)/sw.js_data")!)
        request.setValue(ClientInfo.webUserAgent, forHTTPHeaderField: "User-Agent")
        guard let result = try? await URLSession.shared.data(for: request),
              let body = String(data: result.0, encoding: .utf8),
              let range = body.range(of: #"Cg[A-Za-z0-9_%-]{40,}"#, options: .regularExpression)
        else {
            // Any InnerTube answer carries one in responseContext; post() keeps it.
            _ = try? await post("visitor_id", extra: [:])
            return
        }
        visitorData = String(body[range])
    }

    private func post(
        _ endpoint: String,
        client: ClientInfo = .webRemix,
        host: String? = nil,
        anonymous: Bool = false,
        query: [(String, String)] = [],
        language: String? = nil,
        extra: [String: Any]
    ) async throws -> JSON {
        var components = URLComponents(string: "\(host ?? musicHost)/youtubei/v1/\(endpoint)")!
        components.queryItems = query.map { URLQueryItem(name: $0.0, value: $0.1) }
            + [URLQueryItem(name: "prettyPrint", value: "false")]
        var request = URLRequest(url: components.url!)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("1", forHTTPHeaderField: "X-Goog-Api-Format-Version")
        request.setValue(client.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(client.id, forHTTPHeaderField: "X-YouTube-Client-Name")
        request.setValue(client.version, forHTTPHeaderField: "X-YouTube-Client-Version")
        request.setValue(language ?? Locale.preferredLanguages.first ?? "en", forHTTPHeaderField: "Accept-Language")
        if let origin = client.origin {
            request.setValue(origin, forHTTPHeaderField: "Origin")
            request.setValue(origin, forHTTPHeaderField: "X-Origin")
            request.setValue("\(origin)/", forHTTPHeaderField: "Referer")
        }
        // An anonymous call carries nothing of the account, its visitor id included.
        let signedIn = session != nil
        let visitor = anonymous && signedIn ? nil : visitorData
        if let visitor { request.setValue(visitor, forHTTPHeaderField: "X-Goog-Visitor-Id") }
        // The account's cookie goes only with the web client it was issued to.
        let account = client.name == ClientInfo.webRemix.name && !anonymous ? session : nil
        var user: [String: Any] = ["lockedSafetyMode": false]
        if let account {
            let origin = client.origin ?? musicHost
            request.httpShouldHandleCookies = false
            request.setValue(account.cookie, forHTTPHeaderField: "Cookie")
            request.setValue(account.authorization(origin: origin), forHTTPHeaderField: "Authorization")
            request.setValue(account.authUser, forHTTPHeaderField: "X-Goog-AuthUser")
            if let id = account.dataSyncId { user["onBehalfOfUser"] = id }
        }

        var clientContext: [String: Any] = [
            "clientName": client.name,
            "clientVersion": client.version,
            "hl": language ?? hl,
            "gl": gl,
        ]
        clientContext.merge(client.extraContext) { _, new in new }
        if let visitor { clientContext["visitorData"] = visitor }

        var body: [String: Any] = [
            "context": [
                "client": clientContext,
                "user": user,
                "request": ["useSsl": true],
            ] as [String: Any],
        ]
        body.merge(extra) { _, new in new }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw InnerTubeError.http(status) }
        guard let json = try JSONSerialization.jsonObject(with: data) as? JSON else {
            throw InnerTubeError.malformed
        }
        if visitorData == nil, let fresh = json.o("responseContext")?.s("visitorData") {
            visitorData = fresh
        }
        return json
    }
}
