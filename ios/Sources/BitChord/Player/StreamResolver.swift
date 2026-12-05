import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

struct ResolvedStream {
    let url: URL
    /// Headers the media request must repeat: googlevideo checks that the
    /// client fetching the bytes is the one that asked for the URL.
    let headers: [String: String]
    let isHLS: Bool
    let client: String
    /// What was picked, for error messages ("itag 140 audio/mp4").
    let format: String
    /// Audio-only AAC (itag 140, ~128 kbps): the best YouTube gives without
    /// Premium that AVPlayer can play. Anything else is a fallback.
    var isBestAudio = false
    /// How much louder than YouTube's reference the track is
    /// (playerConfig.audioConfig.loudnessDb), for loudness normalisation.
    var loudnessDb: Double? = nil
}

/// One height of a music video's picture.
struct VideoRendition: Equatable {
    let url: URL
    let width: Int
    let height: Int
    let headers: [String: String]
}

/// Finds a URL AVPlayer can play for a video id, without NewPipe, PO tokens
/// or signature deciphering: only clients that hand out plain URLs are used.
enum StreamResolver {
    /// Tried in order. See `ClientInfo` for why these.
    static let clients: [ClientInfo] = [.visionOS01, .visionOS, .iosProducer, .ios]

    static func resolve(
        videoId: String,
        excluding: Set<String> = [],
        using clients: [ClientInfo] = clients,
        maxKbps: Int = .max
    ) async throws -> ResolvedStream {
        var reasons: [String] = []
        // A client that only offers the 96 kbps video file is kept in reserve
        // while the others are asked for the 128 kbps audio-only one.
        var fallback: ResolvedStream?
        for client in clients where !excluding.contains(client.label) {
            do {
                let response = try await InnerTube.shared.player(videoId: videoId, client: client)
                if let stream = stream(from: response, client: client, maxKbps: maxKbps) {
                    if stream.isBestAudio { return stream }
                    if fallback == nil { fallback = stream }
                    continue
                }
                reasons.append("\(client.label) : \(explain(response))")
            } catch {
                reasons.append("\(client.label) : \(error.localizedDescription)")
            }
        }
        if let fallback { return fallback }
        throw InnerTubeError.noStream(reasons.joined(separator: " ; "))
    }

    static func stream(from response: JSON, client: ClientInfo, maxKbps: Int = .max) -> ResolvedStream? {
        guard response.o("playabilityStatus")?.s("status") == "OK",
              let data = response.o("streamingData") else { return nil }
        var headers: [String: String] = [:]
        if client.mediaUserAgent {
            headers["User-Agent"] = client.userAgent
            headers["Accept"] = "*/*"
        }
        let loudness = (response.o("playerConfig")?.o("audioConfig")?["loudnessDb"] as? NSNumber)?.doubleValue
        func make(_ format: JSON, _ kind: String) -> ResolvedStream? {
            guard let url = format.s("url").flatMap(URL.init(string:)) else { return nil }
            let itag = format.int("itag").map(String.init) ?? "?"
            let kbps = (format.int("averageBitrate") ?? format.int("bitrate")).map { " \($0 / 1000) kbps" } ?? ""
            let label = kind == "audio/mp4" ? "AAC\(kbps)" : "AAC ~96 kbps (vidéo)"
            return ResolvedStream(url: url, headers: headers, isHLS: false, client: client.label,
                                  format: "\(label) · itag \(itag)", isBestAudio: kind == "audio/mp4",
                                  loudnessDb: loudness)
        }

        // 1. Audio-only AAC in MP4: what AVPlayer plays natively (not Opus/WebM).
        let audio = data.a("adaptiveFormats")
            .filter { ($0.s("mimeType") ?? "").hasPrefix("audio/mp4") && $0.s("url") != nil }
            .sorted { ($0.int("bitrate") ?? 0) > ($1.int("bitrate") ?? 0) }
        // Under a ceiling (Low), the best rung beneath it; the lightest when none is.
        let capped = maxKbps == .max ? audio.first
            : audio.first(where: { ($0.int("bitrate") ?? 0) <= maxKbps * 1000 }) ?? audio.last
        if let best = capped, let stream = make(best, "audio/mp4") { return stream }

        // 2. Progressive MP4 (video + AAC audio in one file), e.g. itag 18.
        let progressive = data.a("formats")
            .filter { ($0.s("mimeType") ?? "").hasPrefix("video/mp4") && $0.s("url") != nil }
            .sorted { ($0.int("bitrate") ?? 0) < ($1.int("bitrate") ?? 0) }
        if let lightest = progressive.first, let stream = make(lightest, "video/mp4") { return stream }

        // 3. HLS, which AVPlayer reads directly.
        if let hls = data.s("hlsManifestUrl").flatMap(URL.init(string:)) {
            return ResolvedStream(url: hls, headers: headers, isHLS: true, client: client.label, format: "AAC (HLS)",
                                  loudnessDb: loudness)
        }
        return nil
    }

    /// A music video's picture at each height AVPlayer can decode (H.264 in
    /// MP4), lowest first; the progressive file stands in when there is none.
    static func videoRenditions(from response: JSON, client: ClientInfo) -> [VideoRendition] {
        guard response.o("playabilityStatus")?.s("status") == "OK",
              let data = response.o("streamingData") else { return [] }
        var headers: [String: String] = [:]
        if client.mediaUserAgent {
            headers["User-Agent"] = client.userAgent
            headers["Accept"] = "*/*"
        }
        func rendition(_ format: JSON) -> VideoRendition? {
            guard let url = format.s("url").flatMap(URL.init(string:)),
                  let height = format.int("height"), let width = format.int("width"), height > 0 else { return nil }
            return VideoRendition(url: url, width: width, height: height, headers: headers)
        }
        let adaptive = data.a("adaptiveFormats")
            .filter { format in
                let mime = format.s("mimeType") ?? ""
                return mime.hasPrefix("video/mp4") && mime.contains("avc1")
            }
            .sorted { ($0.int("bitrate") ?? 0) < ($1.int("bitrate") ?? 0) }
            .compactMap(rendition)
        var byHeight: [Int: VideoRendition] = [:]
        for candidate in adaptive where byHeight[candidate.height] == nil { byHeight[candidate.height] = candidate }
        if byHeight.isEmpty {
            for format in data.a("formats") where (format.s("mimeType") ?? "").hasPrefix("video/mp4") {
                if let candidate = rendition(format), byHeight[candidate.height] == nil { byHeight[candidate.height] = candidate }
            }
        }
        return byHeight.values.sorted { $0.height < $1.height }
    }

    /// The rendition to hold under `maxHeight`: the tallest beneath it, the lowest when none is.
    static func pick(_ renditions: [VideoRendition], maxHeight: Int) -> VideoRendition? {
        renditions.last(where: { $0.height <= maxHeight }) ?? renditions.first
    }

    /// Why a response gave nothing usable, in a few words.
    static func explain(_ response: JSON) -> String {
        let status = response.o("playabilityStatus")
        let state = status?.s("status") ?? "?"
        if state != "OK" {
            return [state, status?.s("reason")].compactMap { $0 }.joined(separator: " – ")
        }
        guard let data = response.o("streamingData") else { return "OK mais aucun streamingData" }
        let adaptive = data.a("adaptiveFormats")
        let plain = adaptive.filter { $0.s("url") != nil }.count
        let ciphered = adaptive.filter { $0["signatureCipher"] != nil }.count
        let sabr = data.s("serverAbrStreamingUrl") != nil
        return "OK mais rien de lisible (\(adaptive.count) formats, \(plain) en clair, \(ciphered) chiffrés"
            + (sabr ? ", SABR seul" : "") + ")"
    }
}
