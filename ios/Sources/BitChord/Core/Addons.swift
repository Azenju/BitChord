import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// The addon protocol of BitChord for Android (data/sources/addon). An addon is a
// plain HTTP server answering `/manifest.json`, `/search?q=` and `/stream/{id}`
// with JSON. It is how the Android app plays lossless and Hi-Res audio: the
// user adds the address of one, and every track is looked up there before
// YouTube.

enum AddonError: LocalizedError {
    case badAddress, http(Int), malformed, notPlayable, needsBitChordAuth, noMatch, noStream(String?)

    var errorDescription: String? {
        switch self {
        case .badAddress: return "Adresse invalide"
        case .http(let code): return "HTTP \(code)"
        case .malformed: return "Réponse illisible"
        case .notPlayable: return "Cet addon ne sait pas chercher de titres"
        case .needsBitChordAuth: return "Cet addon n'accepte que l'application Android officielle"
        case .noMatch: return "Titre introuvable"
        case .noStream(let reason): return reason.map { "Pas de flux : \($0)" } ?? "Pas de flux"
        }
    }
}

struct AddonQualityOption: Codable, Hashable {
    let value: String
    let label: String
}

struct AddonManifest {
    let id: String
    let name: String
    let version: String
    let resources: [String]
    /// Declared setting defaults, sent with every request as the reference host does.
    let defaults: [String: String]
    let qualityOptions: [AddonQualityOption]
    let requiresBitChordAuth: Bool
    let downloadsAllowed: Bool

    var isPlayable: Bool { resources.isEmpty || resources.contains { $0.lowercased() == "search" } }
    var displayName: String { name.isEmpty ? id : name }

    init(json: JSON) {
        id = json.s("id") ?? ""
        name = json.s("name") ?? ""
        version = json.s("version") ?? ""
        resources = (json["resources"] as? [Any])?.compactMap { $0 as? String } ?? []
        var defaults: [String: String] = [:]
        var quality: [AddonQualityOption] = []
        for setting in json.a("settings") {
            guard let key = setting.s("key"), !key.isEmpty else { continue }
            if let value = Addon.queryValue(setting["default"]) { defaults[key] = value }
            if key == Addon.qualityKey {
                var seen = Set<String>()
                for option in setting.a("options") {
                    guard let value = Addon.queryValue(option["value"]), seen.insert(value).inserted else { continue }
                    quality.append(AddonQualityOption(value: value, label: Addon.queryValue(option["label"]) ?? value))
                }
            }
        }
        self.defaults = defaults
        qualityOptions = quality.count > 1 ? quality : []
        requiresBitChordAuth = Addon.flag(json["bitchordAuth"]) ?? false
        downloadsAllowed = Addon.flag(json["allowDownloads"]) ?? true
    }
}

struct AddonTrack {
    let id: String
    let title: String
    let artist: String
    let album: String
    let duration: Double?
    let audioQuality: String
    let format: String
    let streamURL: String?
    let isAtmos: Bool

    init(json: JSON) {
        id = Addon.queryValue(json["id"]) ?? ""
        title = json.s("title") ?? ""
        artist = json.s("artist") ?? ""
        album = json.s("album") ?? ""
        duration = Addon.number(json["duration"])
        audioQuality = json.s("audioQuality") ?? ""
        format = json.s("format") ?? ""
        streamURL = json.s("streamURL").flatMap { $0.isEmpty ? nil : $0 }
        let modes = ((json["audioModes"] as? [Any])?.compactMap { $0 as? String } ?? []).joined(separator: " ")
        let text = "\(audioQuality) \(json.s("audioMode") ?? "") \(modes) \(format)"
        isAtmos = Addon.flag(json["atmos"]) == true || Addon.matches(text, Addon.atmosHint)
    }
}

struct AddonStream {
    let url: String
    let qualityText: String
    let codec: String?
    let transport: String?
    let isEncrypted: Bool
    let sampleRateHz: Int?
    let bits: Int?
    let kbps: Int?
    let error: String?

    init(json: JSON) {
        url = json.s("url") ?? ""
        let format = json.s("format") ?? ""
        qualityText = ["quality", "streamQuality", "audioQuality"].compactMap { json.s($0) }.joined(separator: " ") + " \(format)"
        codec = (json.s("codec") ?? json.s("fileCodec")).flatMap { $0.isEmpty ? nil : $0.lowercased() }
        let stated = [json.s("manifest"), json.s("mediaType"), format].compactMap { $0 }.first { !$0.isEmpty }
        switch stated?.lowercased() {
        case "hls", "m3u8", "application/x-mpegurl", "application/vnd.apple.mpegurl": transport = "hls"
        case "dash", "mpd", "application/dash+xml": transport = "dash"
        default: transport = nil
        }
        if let scheme = json["encrypted"] as? String {
            isEncrypted = !["", "false", "none", "0"].contains(scheme.lowercased())
        } else {
            isEncrypted = Addon.flag(json["encrypted"]) ?? false
        }
        if let rate = Addon.number(json["sampleRate"]), rate > 0 {
            sampleRateHz = rate < 1000 ? Int(rate * 1000) : Int(rate)
        } else if let khz = Addon.firstNumber(qualityText, #"([\d.]+)\s*kHz"#) {
            sampleRateHz = Int(khz * 1000)
        } else {
            sampleRateHz = nil
        }
        if let depth = Addon.number(json["bitDepth"]), depth > 0 {
            bits = Int(depth)
        } else if let depth = Addon.firstNumber(qualityText, #"(\d{1,2})\s*-?\s*bit"#), (8...32).contains(Int(depth)) {
            bits = Int(depth)
        } else {
            bits = nil
        }
        if let rate = Addon.number(json["bitrate"]), rate > 0 {
            kbps = rate > 3000 ? Int(rate / 1000) : Int(rate)
        } else {
            kbps = Addon.firstNumber(qualityText, #"(\d{2,4})\s*kbps"#).map { Int($0) }
        }
        error = json.s("error")
    }

    /// "FLAC · 24 bits / 96 kHz", "AAC · 320 kbps", or the addon's own label.
    var label: String {
        let lossless = Addon.matches("\(codec ?? "") \(qualityText)", #"flac|alac|lossless|hi[-_ ]?res"#)
        var parts: [String] = []
        if let codec, !codec.isEmpty { parts.append(codec.uppercased()) } else if lossless { parts.append("FLAC") }
        if let bits, let sampleRateHz {
            parts.append("\(bits) bits / \(Addon.khz(sampleRateHz)) kHz")
        } else if let sampleRateHz {
            parts.append("\(Addon.khz(sampleRateHz)) kHz")
        } else if let kbps {
            parts.append("\(kbps) kbps")
        }
        if parts.isEmpty {
            let text = qualityText.trimmingCharacters(in: .whitespaces)
            return text.isEmpty ? "addon" : text
        }
        return parts.joined(separator: " · ")
    }
}

/// One addon added by the user, as stored on the phone.
struct AddonConfig: Codable, Identifiable, Hashable {
    var id = UUID()
    var baseURL: String
    var name: String
    var version: String = ""
    var enabled = true
    var defaults: [String: String] = [:]
    var qualityOptions: [AddonQualityOption] = []
    /// The listener's pick in `qualityOptions`; nil sends the first (best) one.
    var quality: String? = nil
}

enum Addon {
    static let qualityKey = "quality"
    static let atmosHint = #"atmos|dolby|eac3[_-]?joc|ec-?3"#

    /// `https://host/x/manifest.json` and `https://host/x/` both give `https://host/x`.
    static func normalizeBase(_ raw: String) -> String {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasSuffix("/") { trimmed.removeLast() }
        if !trimmed.contains("://") { trimmed = "https://" + trimmed }
        if let slash = trimmed.range(of: "/", options: .backwards),
           trimmed[slash.upperBound...].lowercased().hasSuffix(".json"),
           trimmed.distance(from: trimmed.startIndex, to: slash.lowerBound) > 8 {
            trimmed = String(trimmed[..<slash.lowerBound])
        }
        while trimmed.hasSuffix("/") { trimmed.removeLast() }
        return trimmed
    }

    static func manifest(base: String) async throws -> AddonManifest {
        guard let url = URL(string: base + "/manifest.json") else { throw AddonError.badAddress }
        return AddonManifest(json: try await fetch(url))
    }

    static func search(_ config: AddonConfig, query: String) async throws -> [AddonTrack] {
        let url = try endpoint(config, ["search"], extra: ["q": query])
        return try await fetch(url).a("tracks").map(AddonTrack.init(json:)).filter { !$0.id.isEmpty || $0.streamURL != nil }
    }

    static func stream(_ config: AddonConfig, trackId: String) async throws -> AddonStream {
        AddonStream(json: try await fetch(try endpoint(config, ["stream", trackId])))
    }

    /// `{base}/{segments}?{settings defaults, quality, extra}`.
    static func endpoint(_ config: AddonConfig, _ segments: [String], extra: [String: String] = [:]) throws -> URL {
        guard var components = URLComponents(string: config.baseURL) else { throw AddonError.badAddress }
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/?#")
        let path = segments.map { $0.addingPercentEncoding(withAllowedCharacters: allowed) ?? $0 }.joined(separator: "/")
        let basePath = components.percentEncodedPath.hasSuffix("/") ? String(components.percentEncodedPath.dropLast()) : components.percentEncodedPath
        components.percentEncodedPath = basePath + "/" + path
        var params = config.defaults
        let options = config.qualityOptions.map(\.value)
        if let picked = config.quality, options.isEmpty || options.contains(picked) {
            params[qualityKey] = picked
        } else if let best = options.first {
            params[qualityKey] = best
        } else if params[qualityKey] == nil {
            params[qualityKey] = "LOSSLESS"
        }
        for (key, value) in extra { params[key] = value }
        // Encoded by hand: URLComponents leaves "+" alone, which servers read as a space.
        var unreserved = CharacterSet.alphanumerics
        unreserved.insert(charactersIn: "-._~")
        func encode(_ text: String) -> String { text.addingPercentEncoding(withAllowedCharacters: unreserved) ?? text }
        let query = params.sorted { $0.key < $1.key }.map { "\(encode($0.key))=\(encode($0.value))" }.joined(separator: "&")
        components.percentEncodedQuery = [components.percentEncodedQuery, query].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "&")
        guard let url = components.url else { throw AddonError.badAddress }
        return url
    }

    static func fetch(_ url: URL) async throws -> JSON {
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("BitChord iOS", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            if http.statusCode == 401,
               (http.value(forHTTPHeaderField: "WWW-Authenticate") ?? "").lowercased().contains("bitchord") {
                throw AddonError.needsBitChordAuth
            }
            throw AddonError.http(http.statusCode)
        }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? JSON else { throw AddonError.malformed }
        return json
    }

    // MARK: Small readers

    /// A JSON scalar as a query parameter: `320` stays `320`, `true` stays `true`.
    static func queryValue(_ value: Any?) -> String? {
        if let string = value as? String { return string.isEmpty ? nil : string }
        if let bool = jsonBool(value) { return bool ? "true" : "false" }
        guard let numeric = Addon.number(value) else { return nil }
        return numeric == numeric.rounded() && abs(numeric) < 1e15 ? String(Int(numeric)) : String(numeric)
    }

    static func number(_ value: Any?) -> Double? {
        switch value {
        case let int as Int: return Double(int)
        case let double as Double: return double
        case let number as NSNumber: return number.doubleValue
        case let string as String: return Double(string)
        default: return nil
        }
    }

    /// A JSON `true`/`false` (not a number that happens to bridge to Bool).
    static func jsonBool(_ value: Any?) -> Bool? {
        guard let value else { return nil }
        if let number = value as? NSNumber, String(describing: type(of: number)).contains("Boolean") {
            return number.boolValue
        }
        if !(value is NSNumber), let bool = value as? Bool { return bool }
        return nil
    }

    static func flag(_ value: Any?) -> Bool? {
        if let bool = jsonBool(value) { return bool }
        if !(value is String), let numeric = Addon.number(value) { return numeric != 0 }
        guard let string = (value as? String)?.trimmingCharacters(in: .whitespaces).lowercased() else { return nil }
        switch string {
        case "1", "true", "yes", "on": return true
        case "0", "false", "no", "off": return false
        default: return Double(string).map { $0 != 0 }
        }
    }

    static func matches(_ text: String, _ pattern: String) -> Bool {
        text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    static func firstNumber(_ text: String, _ pattern: String) -> Double? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range(at: 1), in: text) else { return nil }
        return Double(text[range]).flatMap { $0 > 0 ? $0 : nil }
    }

    static func khz(_ hz: Int) -> String {
        hz % 1000 == 0 ? "\(hz / 1000)" : String(format: "%.1f", Double(hz) / 1000)
    }
}

/// Finds a YouTube Music track in an addon's catalogue (a much smaller
/// version of TrackMatcher.kt): same title once decorations are dropped, a
/// shared artist, and a runtime within a few seconds.
enum AddonMatcher {
    static func query(for song: Song) -> String {
        "\(cleanTitle(song.title)) \(primaryArtist(song.artist))".trimmingCharacters(in: .whitespaces)
    }

    static func best(_ tracks: [AddonTrack], for song: Song) -> AddonTrack? {
        let scored = tracks.compactMap { track -> (AddonTrack, Int)? in
            guard let score = score(track, song) else { return nil }
            return (track, score)
        }
        return scored.max { $0.1 < $1.1 }?.0
    }

    static func score(_ track: AddonTrack, _ song: Song) -> Int? {
        // An immersive mix is filed as its own track; this player wants stereo.
        guard !track.isAtmos else { return nil }
        let wanted = normalize(cleanTitle(song.title))
        let got = normalize(cleanTitle(track.title))
        guard !wanted.isEmpty, !got.isEmpty else { return nil }
        var score = 0
        if wanted == got {
            score += 100
        } else if min(wanted.count, got.count) >= 4, wanted.contains(got) || got.contains(wanted) {
            score += 60
        } else {
            return nil
        }
        let artists = artistSet(song.artist)
        let theirs = artistSet(track.artist)
        if !artists.isEmpty, !theirs.isEmpty {
            if artists.isDisjoint(with: theirs) {
                let joinedA = normalize(song.artist), joinedB = normalize(track.artist)
                guard joinedA.contains(joinedB) || joinedB.contains(joinedA) else { return nil }
                score += 10
            } else {
                score += 25
            }
        }
        if let mine = song.durationSeconds, let theirs = track.duration, theirs > 0 {
            let drift = abs(mine - theirs)
            if drift > 10 { return nil }
            score += drift <= 3 ? 20 : 5
        }
        if Addon.matches("\(track.audioQuality) \(track.format)", #"hi[-_ ]?res|24[-_ ]?bit"#) { score += 3 }
        if Addon.matches("\(track.audioQuality) \(track.format)", #"lossless|flac|alac"#) { score += 2 }
        return score
    }

    /// "Song (feat. X) [Remastered 2011] - Live" keeps "Song - Live": versions matter, credits don't.
    static func cleanTitle(_ title: String) -> String {
        var text = title
        text = text.replacingOccurrences(of: #"\s*[\(\[](feat|ft|with|prod)\.?[^\)\]]*[\)\]]"#, with: "", options: [.regularExpression, .caseInsensitive])
        text = text.replacingOccurrences(of: #"\s*[\(\[][^\)\]]*(official|audio|video|lyrics?|visuali[sz]er|remaster(ed)?)[^\)\]]*[\)\]]"#, with: "", options: [.regularExpression, .caseInsensitive])
        text = text.replacingOccurrences(of: #"\s+-\s+[^-]*remaster(ed)?.*$"#, with: "", options: [.regularExpression, .caseInsensitive])
        return text.trimmingCharacters(in: .whitespaces)
    }

    static func primaryArtist(_ artist: String) -> String {
        artist.components(separatedBy: CharacterSet(charactersIn: ",&×")).first?
            .replacingOccurrences(of: #"\s+(feat\.?|ft\.?|x|and|et)\s+.*$"#, with: "", options: [.regularExpression, .caseInsensitive])
            .trimmingCharacters(in: .whitespaces) ?? artist
    }

    static func artistSet(_ artist: String) -> Set<String> {
        let parts = artist.replacingOccurrences(of: #"\s+(feat\.?|ft\.?|x|and|et|with)\s+"#, with: ",", options: [.regularExpression, .caseInsensitive])
            .components(separatedBy: CharacterSet(charactersIn: ",&×/;"))
        return Set(parts.map(normalize).filter { !$0.isEmpty })
    }

    static func normalize(_ text: String) -> String {
        let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        return String(folded.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(Character.init))
    }
}

/// Plays a track from the user's addons when one of them has it.
enum AddonResolver {
    static func label(_ config: AddonConfig) -> String { "Addon \(config.name)" }

    static func resolve(song: Song, addons: [AddonConfig], excluding: Set<String>) async -> (ResolvedStream?, [String]) {
        var failures: [String] = []
        let query = AddonMatcher.query(for: song)
        for config in addons where config.enabled && !excluding.contains(label(config)) {
            do {
                let tracks = try await Addon.search(config, query: query)
                guard let track = AddonMatcher.best(tracks, for: song) else { throw AddonError.noMatch }
                let stream: AddonStream
                if let direct = track.streamURL {
                    stream = AddonStream(json: ["url": direct, "audioQuality": track.audioQuality, "format": track.format])
                } else {
                    stream = try await Addon.stream(config, trackId: track.id)
                }
                guard !stream.isEncrypted else { throw AddonError.noStream("chiffré (DRM)") }
                // AVPlayer has no DASH; the addon's other renditions are worth more than a failure.
                guard stream.transport != "dash" else { throw AddonError.noStream("DASH non pris en charge sur iOS") }
                guard !stream.url.isEmpty, let url = URL(string: stream.url) else { throw AddonError.noStream(stream.error) }
                let isHLS = stream.transport == "hls" || url.pathExtension.lowercased() == "m3u8"
                return (ResolvedStream(url: url, headers: [:], isHLS: isHLS, client: label(config), format: stream.label), failures)
            } catch {
                failures.append("\(label(config)) : \(error.localizedDescription)")
            }
        }
        return (nil, failures)
    }
}
