import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// The lock screen's animated artwork (iOS 26, MPMediaItemAnimatedArtwork)
// only takes a video file on the phone, never a stream. Motion artwork comes
// as HLS (Apple) or as an MP4 (Tidal): an MP4 is fetched as it is, an HLS
// clip in fragmented MP4 is fetched piece by piece (its init segment, then
// every fragment) into one file, which plays as an MP4. A clip cut in MPEG-TS
// or encrypted is left alone: the lock screen keeps the still art.

enum MotionClipFile {
    /// One piece of the media playlist: a URL and, for a byte range, its bytes.
    struct Piece: Equatable {
        var url: URL
        var range: ClosedRange<Int>?
    }

    struct Variant: Equatable {
        var url: URL
        var width: Int
        var height: Int
        var bandwidth: Int
    }

    /// Wider than this is more than the lock screen needs, on cellular too.
    static let preferredWidth = 1080

    /// The renditions a master playlist lists, or nil if this is not one.
    static func variants(_ text: String, base: URL) -> [Variant]? {
        let lines = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
        guard lines.contains(where: { $0.hasPrefix("#EXT-X-STREAM-INF") }) else { return nil }
        var out: [Variant] = []
        var pending: (Int, Int, Int)?
        for line in lines where !line.isEmpty {
            if line.hasPrefix("#EXT-X-STREAM-INF:") {
                let attributes = attributeList(String(line.dropFirst("#EXT-X-STREAM-INF:".count)))
                let size = (attributes["RESOLUTION"] ?? "").lowercased().split(separator: "x").compactMap { Int($0) }
                pending = (size.first ?? 0, size.count > 1 ? size[1] : 0,
                           Int(attributes["AVERAGE-BANDWIDTH"] ?? attributes["BANDWIDTH"] ?? "") ?? 0)
            } else if !line.hasPrefix("#"), let (w, h, b) = pending {
                if let url = URL(string: line, relativeTo: base)?.absoluteURL {
                    out.append(Variant(url: url, width: w, height: h, bandwidth: b))
                }
                pending = nil
            }
        }
        return out
    }

    /// The widest rendition up to `preferredWidth`, else the narrowest.
    static func pick(_ variants: [Variant]) -> Variant? {
        let fitting = variants.filter { $0.width > 0 && $0.width <= preferredWidth }
        if let best = fitting.max(by: { ($0.width, $0.bandwidth) < ($1.width, $1.bandwidth) }) { return best }
        return variants.min { ($0.width, $0.bandwidth) < ($1.width, $1.bandwidth) }
    }

    /// What to fetch, in order, to make one playable file; nil when the clip
    /// cannot be one (MPEG-TS fragments, encryption).
    static func pieces(_ text: String, base: URL) -> [Piece]? {
        let lines = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
        var map: Piece?
        var segments: [Piece] = []
        /// A byte range waits for the URL on the line after it.
        var pendingSpec: String?
        var lastEnd: [URL: Int] = [:]

        func range(_ spec: String, for url: URL) -> ClosedRange<Int>? {
            let parts = spec.split(separator: "@")
            guard let length = Int(parts.first ?? ""), length > 0 else { return nil }
            let start = parts.count > 1 ? Int(parts[1]) ?? 0 : lastEnd[url] ?? 0
            lastEnd[url] = start + length
            return start...(start + length - 1)
        }

        for line in lines where !line.isEmpty {
            if line.hasPrefix("#EXT-X-KEY:") {
                let method = attributeList(String(line.dropFirst("#EXT-X-KEY:".count)))["METHOD"] ?? "NONE"
                if method.uppercased() != "NONE" { return nil }
            } else if line.hasPrefix("#EXT-X-MAP:") {
                let attributes = attributeList(String(line.dropFirst("#EXT-X-MAP:".count)))
                guard let uri = attributes["URI"], let url = URL(string: uri, relativeTo: base)?.absoluteURL else { return nil }
                map = Piece(url: url, range: attributes["BYTERANGE"].flatMap { range($0, for: url) })
            } else if line.hasPrefix("#EXT-X-BYTERANGE:") {
                pendingSpec = String(line.dropFirst("#EXT-X-BYTERANGE:".count))
            } else if !line.hasPrefix("#") {
                guard let url = URL(string: line, relativeTo: base)?.absoluteURL else { continue }
                segments.append(Piece(url: url, range: pendingSpec.flatMap { range($0, for: url) }))
                pendingSpec = nil
            }
        }
        guard !segments.isEmpty else { return nil }
        if let map {
            // An init segment over fragments in MPEG-TS is not a thing; fragments are MP4.
            return [map] + segments
        }
        // No init segment: only a single MP4 addressed by byte ranges is one file already.
        let files = Set(segments.map(\.url))
        if files.count == 1, let only = files.first, only.pathExtension.lowercased() != "ts" {
            return [Piece(url: only, range: nil)]
        }
        return nil
    }

    // MARK: Fetching

    /// Where the clips are kept, a few at a time.
    static var folder: URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("LockScreenMotion", isDirectory: true)
    }

    /// Kept: the lock screen may still hold the last ones.
    static let keep = 6

    /// A file name for a clip's URL, the same on every launch.
    static func fileName(_ url: URL) -> String {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in url.absoluteString.utf8 { hash = (hash ^ UInt64(byte)) &* 0x100000001b3 }
        return String(hash, radix: 16) + ".mp4"
    }

    /// The clip as a file on the phone, fetched if it is not there yet; nil if
    /// it cannot be one. Clips larger than `maxBytes` are given up on.
    static func localFile(for remote: URL, maxBytes: Int = 40 << 20) async -> URL? {
        guard let folder else { return nil }
        let target = folder.appendingPathComponent(fileName(remote))
        if FileManager.default.fileExists(atPath: target.path) {
            try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: target.path)
            return target
        }
        guard let pieces = await plan(remote) else { return nil }
        var data = Data()
        for piece in pieces {
            guard !Task.isCancelled, let bytes = await fetch(piece) else { return nil }
            data.append(bytes)
            if data.count > maxBytes { return nil }
        }
        guard !data.isEmpty else { return nil }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let partial = target.appendingPathExtension("part")
        guard (try? data.write(to: partial, options: .atomic)) != nil else { return nil }
        try? FileManager.default.removeItem(at: target)
        guard (try? FileManager.default.moveItem(at: partial, to: target)) != nil else { return nil }
        prune(folder, keeping: target)
        return target
    }

    /// What to fetch for a clip: an MP4 whole, an HLS clip by its pieces.
    private static func plan(_ remote: URL) async -> [Piece]? {
        let ext = remote.pathExtension.lowercased()
        if ext == "mp4" || ext == "m4v" || ext == "mov" { return [Piece(url: remote, range: nil)] }
        guard let text = await text(remote) else { return nil }
        if !text.hasPrefix("#EXTM3U") { return [Piece(url: remote, range: nil)] }
        if let variants = variants(text, base: remote) {
            guard let chosen = pick(variants), let media = await self.text(chosen.url) else { return nil }
            return pieces(media, base: chosen.url)
        }
        return pieces(text, base: remote)
    }

    private static func text(_ url: URL) async -> String? {
        guard let data = await fetch(Piece(url: url, range: nil)), data.count < 2 << 20 else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func fetch(_ piece: Piece) async -> Data? {
        var request = URLRequest(url: piece.url)
        request.timeoutInterval = 20
        if let range = piece.range {
            request.setValue("bytes=\(range.lowerBound)-\(range.upperBound)", forHTTPHeaderField: "Range")
        }
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let status = (response as? HTTPURLResponse)?.statusCode, (200..<300).contains(status) else { return nil }
        return data
    }

    /// The oldest clips go once there are more than `keep`.
    private static func prune(_ folder: URL, keeping current: URL) {
        let manager = FileManager.default
        guard let files = try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
        let dated = files.map { url -> (URL, Date) in
            let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return (url, date)
        }.sorted { $0.1 > $1.1 }
        for (url, _) in dated.dropFirst(keep) where url != current { try? manager.removeItem(at: url) }
    }

    /// `KEY=VALUE,KEY="VALUE, with commas"` into a dictionary.
    static func attributeList(_ text: String) -> [String: String] {
        var out: [String: String] = [:]
        var key = "", value = "", inKey = true, quoted = false
        func flush() {
            let k = key.trimmingCharacters(in: .whitespaces)
            if !k.isEmpty { out[k] = value }
            key = ""; value = ""; inKey = true
        }
        for ch in text {
            if inKey {
                if ch == "=" { inKey = false } else if ch == "," { flush() } else { key.append(ch) }
            } else if ch == "\"" {
                quoted.toggle()
            } else if ch == ",", !quoted {
                flush()
            } else {
                value.append(ch)
            }
        }
        flush()
        return out
    }
}
