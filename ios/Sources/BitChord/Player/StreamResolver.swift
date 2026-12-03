import Foundation

struct ResolvedStream {
    let url: URL
    /// Headers the media request must repeat: googlevideo checks that the
    /// client fetching the bytes is the one that asked for the URL.
    let headers: [String: String]
    let isHLS: Bool
    let client: String
}

/// Finds a URL AVPlayer can play for a video id, without NewPipe.
///
/// Hypothesis to confirm on a device: the IOS client's HLS manifest plays
/// as-is in AVPlayer, and the ANDROID_VR client's plain audio/mp4 (AAC) URLs
/// serve as a fallback. Both are among the clients the Android app tries.
enum StreamResolver {
    static let clients: [ClientInfo] = [.ios, .androidVR]

    static func resolve(videoId: String, excluding: Set<String> = []) async throws -> ResolvedStream {
        var reasons: [String] = []
        for client in clients where !excluding.contains(client.name) {
            do {
                let response = try await InnerTube.shared.player(videoId: videoId, client: client)
                if let stream = stream(from: response, client: client) { return stream }
                reasons.append("\(client.name) : \(playability(response))")
            } catch {
                reasons.append("\(client.name) : \(error.localizedDescription)")
            }
        }
        throw InnerTubeError.noStream(reasons.joined(separator: " ; "))
    }

    private static func stream(from response: JSON, client: ClientInfo) -> ResolvedStream? {
        guard let data = response.o("streamingData") else { return nil }
        let headers = ["User-Agent": client.userAgent]
        let hls = data.s("hlsManifestUrl").flatMap(URL.init(string:))

        // The iOS client's direct URLs want a PO token; its HLS manifest does not.
        if client.name == "IOS", let hls {
            return ResolvedStream(url: hls, headers: headers, isHLS: true, client: client.name)
        }

        // AAC in MP4 is what AVPlayer plays natively; Opus/WebM it does not.
        let audio = data.a("adaptiveFormats")
            .filter { ($0.s("mimeType") ?? "").hasPrefix("audio/mp4") && $0.s("url") != nil }
            .sorted { ($0.int("bitrate") ?? 0) > ($1.int("bitrate") ?? 0) }
        if let best = audio.first, let url = best.s("url").flatMap(URL.init(string:)) {
            return ResolvedStream(url: url, headers: headers, isHLS: false, client: client.name)
        }
        if let hls {
            return ResolvedStream(url: hls, headers: headers, isHLS: true, client: client.name)
        }
        return nil
    }

    private static func playability(_ response: JSON) -> String {
        let status = response.o("playabilityStatus")
        return [status?.s("status"), status?.s("reason")].compactMap { $0 }.joined(separator: " – ")
    }
}
