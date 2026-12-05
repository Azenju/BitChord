import Foundation

/// A song as a party knows it: enough to identify and show it (PartyTrack).
struct PartyTrack: Equatable {
    var videoId: String
    var title = ""
    var artist = ""
    var thumbnailUrl: String?
    var durationMs: Int64?
    var fromAutoplay = false

    init(videoId: String, title: String = "", artist: String = "", thumbnailUrl: String? = nil,
         durationMs: Int64? = nil, fromAutoplay: Bool = false) {
        self.videoId = videoId
        self.title = title
        self.artist = artist
        self.thumbnailUrl = thumbnailUrl
        self.durationMs = durationMs
        self.fromAutoplay = fromAutoplay
    }

    init?(json: JSON?) {
        guard let json, let id = json.s("videoId"), !id.isEmpty else { return nil }
        videoId = id
        title = json.s("title") ?? ""
        artist = json.s("artist") ?? ""
        thumbnailUrl = json.s("thumbnailUrl")
        durationMs = (json["durationMs"] as? NSNumber)?.int64Value
        fromAutoplay = json["fromAutoplay"] as? Bool ?? false
    }

    var json: JSON {
        var out: JSON = ["videoId": videoId, "title": title, "artist": artist, "fromAutoplay": fromAutoplay]
        if let thumbnailUrl { out["thumbnailUrl"] = thumbnailUrl }
        if let durationMs { out["durationMs"] = durationMs }
        return out
    }

    init(song: Song, durationMs: Int64?, fromAutoplay: Bool = false) {
        self.init(videoId: song.videoId, title: song.title, artist: song.artist,
                  thumbnailUrl: song.thumbnailURL?.absoluteString,
                  durationMs: durationMs ?? song.durationSeconds.map { Int64($0 * 1000) },
                  fromAutoplay: fromAutoplay)
    }

    var song: Song {
        let total = (durationMs ?? 0) / 1000
        return Song(videoId: videoId, title: title, artist: artist,
                    thumbnailURL: thumbnailUrl.flatMap(URL.init(string:)),
                    durationText: durationMs.map { _ in String(format: "%d:%02d", total / 60, total % 60) })
    }
}

struct PartyMember: Equatable, Identifiable {
    var memberId: String
    var userId = ""
    var displayName = ""
    var avatarUrl: String?
    var isHost = false
    var connected = false
    var id: String { memberId }

    init?(json: JSON?) {
        guard let json, let id = json.s("memberId") else { return nil }
        memberId = id
        userId = json.s("userId") ?? ""
        displayName = json.s("displayName") ?? ""
        avatarUrl = json.s("avatarUrl")
        isHost = json["isHost"] as? Bool ?? false
        connected = json["connected"] as? Bool ?? false
    }
}

struct PartyPlayback: Equatable {
    var seq: Int64 = 0
    var track: PartyTrack?
    var queueSeq: Int64 = 0
    var queueIndex = -1
    var isPlaying = false
    var positionMs: Int64 = 0
    var anchorMs: Int64 = 0
    var startedByName: String?
    var autoplayEnabled = false

    init() {}

    init(json: JSON?) {
        guard let json else { return }
        seq = (json["seq"] as? NSNumber)?.int64Value ?? 0
        track = PartyTrack(json: json.o("track"))
        queueSeq = (json["queueSeq"] as? NSNumber)?.int64Value ?? 0
        queueIndex = json.int("queueIndex") ?? -1
        isPlaying = json["isPlaying"] as? Bool ?? false
        positionMs = (json["positionMs"] as? NSNumber)?.int64Value ?? 0
        anchorMs = (json["anchorMs"] as? NSNumber)?.int64Value ?? 0
        startedByName = json.s("startedByName")
        autoplayEnabled = json["autoplayEnabled"] as? Bool ?? false
    }
}

struct PartyQueue: Equatable {
    var seq: Int64 = 0
    var index = -1
    var items: [PartyTrack] = []

    init() {}

    init(json: JSON?) {
        guard let json else { return }
        seq = (json["seq"] as? NSNumber)?.int64Value ?? 0
        index = json.int("index") ?? -1
        items = json.a("items").compactMap { PartyTrack(json: $0) }
    }

    /// Where `videoId` sits: at the stated index when it is there, else its first place.
    func indexOf(_ videoId: String?, playback: PartyPlayback) -> Int {
        guard let videoId else { return -1 }
        for candidate in [playback.queueIndex, index] where items.indices.contains(candidate) && items[candidate].videoId == videoId {
            return candidate
        }
        return items.firstIndex { $0.videoId == videoId } ?? -1
    }
}

struct PartySnapshot: Equatable {
    var code = ""
    var maxMembers = 5
    var hostOnlyControl = false
    var members: [PartyMember] = []
    var playback = PartyPlayback()
    var queue = PartyQueue()

    init() {}

    init(json: JSON?) {
        guard let json else { return }
        code = json.s("code") ?? ""
        maxMembers = json.int("maxMembers") ?? 5
        hostOnlyControl = json["hostOnlyControl"] as? Bool ?? false
        members = json.a("members").compactMap { PartyMember(json: $0) }
        playback = PartyPlayback(json: json.o("playback"))
        queue = PartyQueue(json: json.o("queue"))
    }
}

/// Who is in a party, before committing a slot to it (PartyPreview).
struct PartyPreview: Equatable {
    struct Member: Equatable {
        var displayName = ""
        var avatarUrl: String?
        var isHost = false
    }

    var code = ""
    var hostName = ""
    var memberCount = 0
    var maxMembers = 5
    var isFull = false
    var members: [Member] = []

    init(code: String) { self.code = code }

    init(json: JSON) {
        code = json.s("code") ?? ""
        hostName = json.s("hostName") ?? ""
        memberCount = json.int("memberCount") ?? 0
        maxMembers = json.int("maxMembers") ?? 5
        isFull = json["isFull"] as? Bool ?? false
        members = json.a("members").map {
            Member(displayName: $0.s("displayName") ?? "", avatarUrl: $0.s("avatarUrl"), isHost: $0["isHost"] as? Bool ?? false)
        }
    }
}

/// One line of "Activité récente" (PartyActivity).
struct PartyActivity: Equatable, Identifiable {
    var action: String
    var by: String
    var atMs: Int64
    var detail = ""
    var id: String { "\(atMs)-\(by)-\(action)-\(detail)" }
}

/// One frame off the party socket.
enum PartyFrame: Equatable {
    case welcome(you: PartyMember?, party: PartySnapshot, serverMs: Int64)
    case pong(clientMs: Int64, serverMs: Int64)
    case state(PartyPlayback)
    case queue(PartyQueue)
    case members([PartyMember], maxMembers: Int?, hostOnlyControl: Bool?)
    case activity(PartyActivity)
    case error(code: String, message: String)
    case bye(reason: String)

    static func parse(_ text: String) -> PartyFrame? {
        guard let data = text.data(using: .utf8),
              let json = (try? JSONSerialization.jsonObject(with: data)) as? JSON else { return nil }
        let serverMs = (json["serverMs"] as? NSNumber)?.int64Value ?? 0
        switch json.s("type") {
        case "welcome": return .welcome(you: PartyMember(json: json.o("you")), party: PartySnapshot(json: json.o("party")), serverMs: serverMs)
        case "pong": return .pong(clientMs: (json["clientMs"] as? NSNumber)?.int64Value ?? 0, serverMs: serverMs)
        case "state": return .state(PartyPlayback(json: json.o("playback")))
        case "queue": return .queue(PartyQueue(json: json.o("queue")))
        case "members":
            return .members(json.a("members").compactMap { PartyMember(json: $0) },
                            maxMembers: json.int("maxMembers"), hostOnlyControl: json["hostOnlyControl"] as? Bool)
        case "activity":
            guard let action = json.s("action"), let by = json.s("by"), !by.isEmpty else { return nil }
            let at = (json["atMs"] as? NSNumber)?.int64Value ?? serverMs
            return .activity(PartyActivity(action: action, by: by, atMs: at, detail: json.s("detail") ?? ""))
        case "error": return .error(code: json.s("error") ?? "", message: json.s("message") ?? "")
        case "bye": return .bye(reason: json.s("reason") ?? "")
        default: return nil
        }
    }

    /// `{"type":"control","action":…}` with the action's own fields.
    static func control(_ action: String, _ fields: JSON = [:]) -> String {
        var frame = fields
        frame["type"] = "control"
        frame["action"] = action
        return encode(frame)
    }

    static func encode(_ frame: JSON) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: frame, options: [.sortedKeys]) else { return "{}" }
        return String(data: data, encoding: .utf8) ?? "{}"
    }
}

/// The server's clock as seen from here, NTP-style: the sample with the
/// shortest round trip wins, its error bounded by half that trip.
struct PartyClock: Equatable {
    private(set) var offsetMs: Int64 = 0
    private(set) var bestRoundTripMs: Int64 = .max
    var synced: Bool { bestRoundTripMs != .max }

    mutating func sample(sentMs: Int64, serverMs: Int64, receivedMs: Int64) {
        let roundTrip = receivedMs - sentMs
        guard roundTrip >= 0, roundTrip <= bestRoundTripMs else { return }
        bestRoundTripMs = roundTrip
        offsetMs = serverMs - (sentMs + receivedMs) / 2
    }

    mutating func reset() { self = PartyClock() }

    func serverNow(_ deviceMs: Int64) -> Int64 { deviceMs + offsetMs }

    /// Where the party is at `serverNow`; held at the anchor before a scheduled start.
    static func playhead(_ playback: PartyPlayback, serverNow: Int64) -> Int64 {
        guard playback.isPlaying else { return playback.positionMs }
        return playback.positionMs + max(0, serverNow - playback.anchorMs)
    }
}

enum PartyCode {
    static let length = 6

    /// Lower case, spaces, and O / I / L typed for 0 / 1 all read the same.
    static func normalize(_ raw: String) -> String? {
        let cleaned = raw.uppercased().filter { $0.isLetter || $0.isNumber }
            .map { character -> Character in
                switch character {
                case "O": return "0"
                case "I", "L": return "1"
                default: return character
                }
            }
        return cleaned.count == length ? String(cleaned) : nil
    }
}

/// Party invites (JamInviteLink): https://bitchord.kushagrasingh.in/invite/CODE
/// or bitchord://party/CODE, with the server when it is not the built-in one.
enum JamInviteLink {
    static let origin = "https://bitchord.kushagrasingh.in"

    static func url(_ code: String, customServer: String? = nil) -> String {
        let base = customServer?.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if let base, !base.isEmpty, base.caseInsensitiveCompare(origin) != .orderedSame {
            return "\(base)/invite/\(code.uppercased())"
        }
        return "\(origin)/invite/\(code.uppercased())"
    }

    static func parse(_ value: String) -> (code: String, server: String?)? {
        guard let components = URLComponents(string: value.trimmingCharacters(in: .whitespaces)),
              let scheme = components.scheme?.lowercased(), let host = components.host?.lowercased() else {
            return PartyCode.normalize(value).map { ($0, nil) }
        }
        let server = components.queryItems?.first { $0.name.lowercased() == "server" }?.value
        if scheme == "bitchord" && host == "party" {
            let path = components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            let candidate = path.isEmpty ? components.queryItems?.first { $0.name == "code" }?.value ?? "" : path
            return PartyCode.normalize(candidate).map { ($0, server) }
        }
        if scheme == "https" && host == "bitchord.kushagrasingh.in" {
            let parts = components.path.split(separator: "/")
            guard parts.count == 2, parts[0] == "invite" else { return nil }
            return PartyCode.normalize(String(parts[1])).map { ($0, server) }
        }
        return nil
    }
}
