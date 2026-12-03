import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

enum InnerTubeError: LocalizedError {
    case http(Int)
    case malformed
    case noStream(String)

    var errorDescription: String? {
        switch self {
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

/// Anonymous YouTube Music client (no account yet).
final class InnerTube: @unchecked Sendable {
    static let shared = InnerTube()

    private let musicHost = "https://music.youtube.com"
    private let youtubeHost = "https://www.youtube.com"
    private let lock = NSLock()
    private var _visitorData: String?

    private var visitorData: String? {
        get { lock.lock(); defer { lock.unlock() }; return _visitorData }
        set { lock.lock(); _visitorData = newValue; lock.unlock() }
    }

    private var hl: String { Locale.current.language.languageCode?.identifier ?? "en" }
    private var gl: String { Locale.current.region?.identifier ?? "US" }

    // MARK: Public API

    func home() async throws -> [HomeShelf] {
        Parser.homeShelves(try await browse("FEmusic_home"))
    }

    func explore() async throws -> [HomeShelf] {
        Parser.homeShelves(try await browse("FEmusic_explore"))
    }

    func moods() async throws -> [MoodSection] {
        Parser.moods(try await browse("FEmusic_moods_and_genres"))
    }

    func page(_ route: BrowseRoute) async throws -> BrowsePage {
        Parser.page(try await browse(route.browseId, params: route.params), fallbackTitle: route.title)
    }

    func searchSongs(_ query: String) async throws -> [Song] {
        let json = try await search(query, filter: .songs)
        return Parser.songs(json)
    }

    func searchItems(_ query: String, filter: SearchFilter) async throws -> [ShelfItem] {
        Parser.browseItems(try await search(query, filter: filter))
    }

    func suggestions(_ input: String) async throws -> [String] {
        let json = try await post("music/get_search_suggestions", extra: ["input": input])
        return JSONWalk.collect(json, "searchSuggestionRenderer").map { $0.o("suggestion")?.runsText ?? "" }
            .filter { !$0.isEmpty }
    }

    /// The radio YouTube Music builds from a song ("RDAMVM" + id).
    func radio(videoId: String) async throws -> [Song] {
        let json = try await post("next", extra: [
            "videoId": videoId,
            "playlistId": "RDAMVM\(videoId)",
            "isAudioOnly": true,
            "enablePersistentPlaylistPanel": true,
        ])
        return Parser.watchQueue(json)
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

    // MARK: Plumbing

    private func browse(_ browseId: String, params: String? = nil) async throws -> JSON {
        var extra: [String: Any] = ["browseId": browseId]
        if let params { extra["params"] = params }
        return try await post("browse", extra: extra)
    }

    private func search(_ query: String, filter: SearchFilter) async throws -> JSON {
        try await post("search", extra: ["query": query, "params": filter.params])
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
        extra: [String: Any]
    ) async throws -> JSON {
        var components = URLComponents(string: "\(host ?? musicHost)/youtubei/v1/\(endpoint)")!
        components.queryItems = [URLQueryItem(name: "prettyPrint", value: "false")]
        var request = URLRequest(url: components.url!)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("1", forHTTPHeaderField: "X-Goog-Api-Format-Version")
        request.setValue(client.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(client.id, forHTTPHeaderField: "X-YouTube-Client-Name")
        request.setValue(client.version, forHTTPHeaderField: "X-YouTube-Client-Version")
        request.setValue(Locale.preferredLanguages.first ?? "en", forHTTPHeaderField: "Accept-Language")
        if let origin = client.origin {
            request.setValue(origin, forHTTPHeaderField: "Origin")
            request.setValue(origin, forHTTPHeaderField: "X-Origin")
            request.setValue("\(origin)/", forHTTPHeaderField: "Referer")
        }
        let visitor = visitorData
        if let visitor { request.setValue(visitor, forHTTPHeaderField: "X-Goog-Visitor-Id") }

        var clientContext: [String: Any] = [
            "clientName": client.name,
            "clientVersion": client.version,
            "hl": hl,
            "gl": gl,
        ]
        clientContext.merge(client.extraContext) { _, new in new }
        if let visitor { clientContext["visitorData"] = visitor }

        var body: [String: Any] = [
            "context": [
                "client": clientContext,
                "user": ["lockedSafetyMode": false],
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
