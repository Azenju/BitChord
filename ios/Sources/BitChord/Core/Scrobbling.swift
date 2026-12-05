import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// MD5, only for Last.fm's api_sig (not for security). Written out so the
/// same code builds on Linux, where CryptoKit is missing.
enum MD5 {
    static func hex(_ text: String) -> String {
        digest(Array(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private static let s: [UInt32] = [
        7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22,
        5, 9, 14, 20, 5, 9, 14, 20, 5, 9, 14, 20, 5, 9, 14, 20,
        4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23,
        6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21,
    ]
    private static let k: [UInt32] = (0..<64).map { UInt32(truncatingIfNeeded: Int64(abs(sin(Double($0 + 1))) * 4_294_967_296)) }

    static func digest(_ input: [UInt8]) -> [UInt8] {
        var a0: UInt32 = 0x67452301, b0: UInt32 = 0xefcdab89, c0: UInt32 = 0x98badcfe, d0: UInt32 = 0x10325476
        var message = input
        let bitLength = UInt64(input.count) * 8
        message.append(0x80)
        while message.count % 64 != 56 { message.append(0) }
        for shift in stride(from: 0, through: 56, by: 8) { message.append(UInt8(truncatingIfNeeded: bitLength >> UInt64(shift))) }
        for chunk in stride(from: 0, to: message.count, by: 64) {
            var m = [UInt32](repeating: 0, count: 16)
            for i in 0..<16 {
                let j = chunk + i * 4
                m[i] = UInt32(message[j]) | UInt32(message[j + 1]) << 8 | UInt32(message[j + 2]) << 16 | UInt32(message[j + 3]) << 24
            }
            var a = a0, b = b0, c = c0, d = d0
            for i in 0..<64 {
                var f: UInt32
                let g: Int
                switch i {
                case 0..<16: f = (b & c) | (~b & d); g = i
                case 16..<32: f = (d & b) | (~d & c); g = (5 * i + 1) % 16
                case 32..<48: f = b ^ c ^ d; g = (3 * i + 5) % 16
                default: f = c ^ (b | ~d); g = (7 * i) % 16
                }
                f = f &+ a &+ k[i] &+ m[g]
                a = d; d = c; c = b
                b = b &+ ((f << s[i]) | (f >> (32 - s[i])))
            }
            a0 = a0 &+ a; b0 = b0 &+ b; c0 = c0 &+ c; d0 = d0 &+ d
        }
        return [a0, b0, c0, d0].flatMap { word in (0..<4).map { UInt8(truncatingIfNeeded: word >> UInt32($0 * 8)) } }
    }
}

/// What the scrobblers are set to (AppSettings' Last.fm and ListenBrainz keys).
enum ScrobblePrefs {
    static let lastfmEnabled = "scrobble.lastfm.enabled"
    static let lastfmUsername = "scrobble.lastfm.username"
    static let lastfmSessionKey = "scrobble.lastfm.sessionKey"
    static let lastfmApiKey = "scrobble.lastfm.apiKey"
    static let lastfmSecret = "scrobble.lastfm.secret"
    static let lastfmScrobble = "scrobble.lastfm.scrobble"
    static let lastfmNowPlaying = "scrobble.lastfm.nowPlaying"
    static let lastfmPrimaryOnly = "scrobble.lastfm.primaryOnly"
    static let listenBrainzEnabled = "scrobble.listenbrainz.enabled"
    static let listenBrainzToken = "scrobble.listenbrainz.token"
    static let listenBrainzPrimaryOnly = "scrobble.listenbrainz.primaryOnly"
    static let minDuration = "scrobble.minDuration"
    static let delayPercent = "scrobble.delayPercent"
    static let delaySeconds = "scrobble.delaySeconds"
    static let outbox = "scrobble.outbox"

    static var defaults: UserDefaults { .standard }
    static func bool(_ key: String, _ fallback: Bool) -> Bool { defaults.object(forKey: key) as? Bool ?? fallback }
    static var minDurationSeconds: Int { defaults.object(forKey: minDuration) as? Int ?? 30 }
    static var delayFraction: Double { defaults.object(forKey: delayPercent) as? Double ?? 0.5 }
    static var maxDelaySeconds: Int { defaults.object(forKey: delaySeconds) as? Int ?? 180 }
    static var lastfmReady: Bool {
        bool(lastfmEnabled, false) && !(defaults.string(forKey: lastfmSessionKey) ?? "").isEmpty
    }
    static var listenBrainzReady: Bool {
        bool(listenBrainzEnabled, false) && !(defaults.string(forKey: listenBrainzToken) ?? "").isEmpty
    }
}

/// "A, B & C" as "A" (String.primaryArtist): only the separators that never
/// sit inside a name, so "AC/DC" stays whole.
func primaryArtistName(_ artist: String) -> String {
    let lead = artist.components(separatedBy: ",").first ?? artist
    let parts = lead.components(separatedBy: " & ")
    let first = (parts.first ?? lead).components(separatedBy: " ＆ ").first ?? lead
    let trimmed = first.trimmingCharacters(in: .whitespaces)
    return trimmed.isEmpty ? artist : trimmed
}

struct ScrobbleError: Error, LocalizedError {
    let code: Int
    let message: String
    var errorDescription: String? { message }
}

/// Last.fm's 2.0 API (LastFM.kt): signed form posts.
enum LastFM {
    static let endpoint = URL(string: "https://ws.audioscrobbler.com/2.0/")!
    static let userAgent = "BitChord (https://github.com/kushagrasinghx/BitChord)"

    /// The sorted parameters and the secret, hashed.
    static func signature(_ params: [String: String], secret: String) -> String {
        MD5.hex(params.sorted { $0.key < $1.key }.map { $0.key + $0.value }.joined() + secret)
    }

    static func formBody(_ params: [String: String]) -> Data {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return params.sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")" }
            .joined(separator: "&")
            .data(using: .utf8) ?? Data()
    }

    static func request(method: String, apiKey: String, secret: String, sessionKey: String? = nil,
                        extra: [String: String] = [:]) -> URLRequest {
        var params = extra
        params["method"] = method
        params["api_key"] = apiKey
        if let sessionKey { params["sk"] = sessionKey }
        let sig = signature(params, secret: secret)
        params["api_sig"] = sig
        params["format"] = "json"
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = formBody(params)
        return request
    }

    private static func send(_ request: URLRequest) async throws -> JSON {
        let (data, _) = try await URLSession.shared.data(for: request)
        let json = (try? JSONSerialization.jsonObject(with: data)) as? JSON ?? [:]
        if let code = json.int("error") {
            throw ScrobbleError(code: code, message: json.s("message") ?? "Erreur Last.fm \(code)")
        }
        return json
    }

    /// auth.getMobileSession: the session key and the account's name.
    static func mobileSession(username: String, password: String, apiKey: String, secret: String) async throws -> (key: String, name: String) {
        let json = try await send(request(method: "auth.getMobileSession", apiKey: apiKey, secret: secret,
                                          extra: ["username": username, "password": password]))
        guard let session = json.o("session"), let key = session.s("key") else {
            throw ScrobbleError(code: 0, message: "Échec de la connexion")
        }
        return (key, session.s("name") ?? username)
    }

    static func trackParams(artist: String, track: String, album: String?, duration: Int?) -> [String: String] {
        var params = ["artist": artist, "track": track]
        if let album, !album.isEmpty { params["album"] = album }
        if let duration, duration > 0 { params["duration"] = String(duration) }
        return params
    }

    static func updateNowPlaying(_ scrobble: PendingScrobble, apiKey: String, secret: String, sessionKey: String) async throws {
        _ = try await send(request(method: "track.updateNowPlaying", apiKey: apiKey, secret: secret, sessionKey: sessionKey,
                                   extra: trackParams(artist: scrobble.artist, track: scrobble.track,
                                                      album: scrobble.album, duration: scrobble.duration)))
    }

    static func scrobble(_ scrobble: PendingScrobble, apiKey: String, secret: String, sessionKey: String) async throws {
        var extra = trackParams(artist: scrobble.artist, track: scrobble.track, album: scrobble.album, duration: scrobble.duration)
        extra["timestamp"] = String(scrobble.timestamp)
        _ = try await send(request(method: "track.scrobble", apiKey: apiKey, secret: secret, sessionKey: sessionKey, extra: extra))
    }
}

/// ListenBrainz's submit-listens (ListenBrainzManager).
enum ListenBrainz {
    static let endpoint = URL(string: "https://api.listenbrainz.org/1/submit-listens")!

    static func body(_ scrobble: PendingScrobble, playingNow: Bool) -> Data {
        var info: [String: Any] = ["submission_client": "BitChord"]
        if let duration = scrobble.duration, duration > 0 { info["duration_ms"] = duration * 1000 }
        var metadata: [String: Any] = ["artist_name": scrobble.artist, "track_name": scrobble.track, "additional_info": info]
        if let album = scrobble.album, !album.isEmpty { metadata["release_name"] = album }
        var listen: [String: Any] = ["track_metadata": metadata]
        if !playingNow { listen["listened_at"] = scrobble.timestamp }
        let payload: [String: Any] = ["listen_type": playingNow ? "playing_now" : "single", "payload": [listen]]
        return (try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])) ?? Data()
    }

    static func submit(_ scrobble: PendingScrobble, token: String, playingNow: Bool) async throws {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("Token \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body(scrobble, playingNow: playingNow)
        let (_, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw ScrobbleError(code: status, message: "ListenBrainz \(status)") }
    }
}

/// One listen to send, kept until it is sent (ScrobbleOutbox).
struct PendingScrobble: Codable, Equatable {
    var artist: String
    var track: String
    var album: String?
    var duration: Int?
    /// When the track started, in seconds since 1970.
    var timestamp: Int64
    /// Which services still need it: "lastfm", "listenbrainz".
    var targets: [String]
}

/// Watches a track play and scrobbles it once enough of it has gone by
/// (ScrobbleManager): half of it, or the maximum delay if that comes first,
/// and never a track shorter than the minimum. Time only counts while the
/// sound plays, the same samples Replay counts.
final class Scrobbler {
    static let shared = Scrobbler()

    private var currentId: String?
    private var started: Int64 = 0
    private var playedMs: Int64 = 0
    private var done = false
    private var lastSample: Date = .distantPast
    private let queue = DispatchQueue(label: "scrobbler")

    /// Ms of play after which `durationSeconds` scrobbles, or nil if it never does.
    static func threshold(durationSeconds: Int, minDuration: Int, fraction: Double, maxDelay: Int) -> Int64? {
        guard durationSeconds > minDuration else { return nil }
        return min(Int64((Double(durationSeconds) * 1000 * fraction).rounded()), Int64(maxDelay) * 1000)
    }

    func onSample(_ song: Song, durationSeconds: Int, now: Date = Date()) {
        guard ScrobblePrefs.lastfmReady || ScrobblePrefs.listenBrainzReady else { return }
        if song.videoId != currentId {
            currentId = song.videoId
            started = Int64(now.timeIntervalSince1970)
            playedMs = 0
            done = false
            lastSample = now
            nowPlaying(song, duration: durationSeconds)
            return
        }
        playedMs += min(max(Int64(now.timeIntervalSince(lastSample) * 1000), 0), 5_000)
        lastSample = now
        guard !done, let threshold = Self.threshold(durationSeconds: durationSeconds,
                                                     minDuration: ScrobblePrefs.minDurationSeconds,
                                                     fraction: ScrobblePrefs.delayFraction,
                                                     maxDelay: ScrobblePrefs.maxDelaySeconds),
              playedMs >= threshold else { return }
        done = true
        var targets: [String] = []
        if ScrobblePrefs.lastfmReady && ScrobblePrefs.bool(ScrobblePrefs.lastfmScrobble, true) { targets.append("lastfm") }
        if ScrobblePrefs.listenBrainzReady { targets.append("listenbrainz") }
        guard !targets.isEmpty else { return }
        enqueue(PendingScrobble(artist: song.artist, track: song.title, album: song.album,
                                duration: durationSeconds, timestamp: started, targets: targets))
    }

    /// Paused: the next sample measures from where it resumes.
    func onPaused() { lastSample = .distantFuture }

    private func artist(_ artist: String, primaryKey: String) -> String {
        ScrobblePrefs.bool(primaryKey, false) ? primaryArtistName(artist) : artist
    }

    private func nowPlaying(_ song: Song, duration: Int) {
        let listen = PendingScrobble(artist: song.artist, track: song.title, album: song.album,
                                     duration: duration > 0 ? duration : nil, timestamp: 0, targets: [])
        let defaults = ScrobblePrefs.defaults
        if ScrobblePrefs.lastfmReady && ScrobblePrefs.bool(ScrobblePrefs.lastfmNowPlaying, true),
           let key = defaults.string(forKey: ScrobblePrefs.lastfmApiKey),
           let secret = defaults.string(forKey: ScrobblePrefs.lastfmSecret),
           let session = defaults.string(forKey: ScrobblePrefs.lastfmSessionKey) {
            var lastfm = listen
            lastfm.artist = artist(song.artist, primaryKey: ScrobblePrefs.lastfmPrimaryOnly)
            Task { try? await LastFM.updateNowPlaying(lastfm, apiKey: key, secret: secret, sessionKey: session) }
        }
        if ScrobblePrefs.listenBrainzReady, let token = defaults.string(forKey: ScrobblePrefs.listenBrainzToken) {
            var brainz = listen
            brainz.artist = artist(song.artist, primaryKey: ScrobblePrefs.listenBrainzPrimaryOnly)
            Task { try? await ListenBrainz.submit(brainz, token: token, playingNow: true) }
        }
    }

    // MARK: Outbox

    /// Kept until every service has it; what failed is sent again with the next one.
    private func enqueue(_ scrobble: PendingScrobble) {
        queue.async {
            var pending = Self.loadOutbox()
            pending.append(scrobble)
            Self.saveOutbox(Array(pending.suffix(200)))
            Task { await self.drain() }
        }
    }

    static func loadOutbox() -> [PendingScrobble] {
        guard let data = ScrobblePrefs.defaults.data(forKey: ScrobblePrefs.outbox) else { return [] }
        return (try? JSONDecoder().decode([PendingScrobble].self, from: data)) ?? []
    }

    static func saveOutbox(_ list: [PendingScrobble]) {
        ScrobblePrefs.defaults.set(try? JSONEncoder().encode(list), forKey: ScrobblePrefs.outbox)
    }

    private var draining = false

    func drain() async {
        guard !draining else { return }
        draining = true
        defer { draining = false }
        let defaults = ScrobblePrefs.defaults
        var remaining: [PendingScrobble] = []
        let snapshot = Self.loadOutbox()
        for var scrobble in snapshot {
            var still: [String] = []
            for target in scrobble.targets {
                do {
                    if target == "lastfm" {
                        guard let key = defaults.string(forKey: ScrobblePrefs.lastfmApiKey),
                              let secret = defaults.string(forKey: ScrobblePrefs.lastfmSecret),
                              let session = defaults.string(forKey: ScrobblePrefs.lastfmSessionKey) else { continue }
                        var listen = scrobble
                        listen.artist = artist(scrobble.artist, primaryKey: ScrobblePrefs.lastfmPrimaryOnly)
                        try await LastFM.scrobble(listen, apiKey: key, secret: secret, sessionKey: session)
                    } else if target == "listenbrainz" {
                        guard let token = defaults.string(forKey: ScrobblePrefs.listenBrainzToken) else { continue }
                        var listen = scrobble
                        listen.artist = artist(scrobble.artist, primaryKey: ScrobblePrefs.listenBrainzPrimaryOnly)
                        try await ListenBrainz.submit(listen, token: token, playingNow: false)
                    }
                } catch let error as ScrobbleError where [4, 9, 10, 13, 26, 401].contains(error.code) {
                    // Signed out or refused for good: dropping it beats retrying forever.
                    continue
                } catch {
                    still.append(target)
                }
            }
            scrobble.targets = still
            if !still.isEmpty { remaining.append(scrobble) }
        }
        // Anything queued while this ran stays queued.
        let added = Self.loadOutbox().filter { !snapshot.contains($0) }
        Self.saveOutbox(remaining + added)
    }
}
