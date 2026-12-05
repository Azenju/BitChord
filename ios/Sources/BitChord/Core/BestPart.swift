import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// YouTube's "Most replayed" curve for a video: how much each `segmentMs`
/// stretch of it gets replayed, 0…1, start to end.
struct Heatmap: Equatable {
    var segmentMs: Int
    var intensity: [Double]
    var durationMs: Int { segmentMs * intensity.count }
}

/// Where a song's best part starts, and what said so.
struct BestPartStart: Equatable {
    enum Source { case heatmap, lyrics, fallback }
    var startMs: Int
    var source: Source
}

/// Where a song's best part starts (BestPart.kt), from what listeners do
/// with it and from its words, never from its audio: the bump above the
/// falling trend of the "Most replayed" curve, else the chorus's first
/// time round in the synced lyrics.
enum BestPart {
    static let skipHeadMs = 5_000
    static let skipTailMs = 30_000
    static let minSongMs = 60_000
    static let minMarkers = 10
    static let minRise = 0.08
    static let minLift = 0.03
    static let smoothHalfMs = 4_500.0
    static let trendHalfMs = 45_000.0
    static let trendFloor = 0.05
    static let fallbackShare = 0.30
    static let fallbackMinMs = 20_000
    static let fallbackUnknownMs = 45_000

    // MARK: The heat curve

    /// The heat markers in a youtube.com `next` answer, wherever its
    /// framework updates put them, or nil when the video has none.
    static func parseHeatmap(_ root: JSON) -> Heatmap? {
        guard let entity = JSONWalk.collect(root, "macroMarkersListEntity")
            .first(where: { $0.o("markersList")?.s("markerType") == "MARKER_TYPE_HEATMAP" }) else { return nil }
        func text(_ marker: JSON, _ key: String) -> String? {
            if let value = marker.s(key) { return value }
            return (marker[key] as? NSNumber)?.stringValue
        }
        let markers = (entity.o("markersList")?.a("markers") ?? []).compactMap { marker -> (Int, Int, Double)? in
            guard let start = text(marker, "startMillis").flatMap({ Int($0) }),
                  let length = text(marker, "durationMillis").flatMap({ Int($0) }),
                  let heat = text(marker, "intensityScoreNormalized").flatMap({ Double($0) }) else { return nil }
            return (start, length, min(max(heat, 0), 1))
        }.sorted { $0.0 < $1.0 }
        guard markers.count >= minMarkers else { return nil }
        let segment = markers.map(\.1).sorted()[markers.count / 2]
        guard segment > 0 else { return nil }
        return Heatmap(segmentMs: segment, intensity: markers.map(\.2))
    }

    /// Where the most replayed stretch begins, or nil when nothing stands
    /// out or the song is too short. Each moment is measured against the
    /// median of the curve around it, and the biggest rise wins; the start is
    /// walked back to where the heat starts climbing towards it.
    static func peakMs(_ heat: Heatmap, durationMs: Int = 0) -> Int? {
        let duration = durationMs > 0 ? durationMs : heat.durationMs
        let n = heat.intensity.count
        guard duration >= minSongMs, n >= minMarkers else { return nil }
        let seg = heat.segmentMs
        let half = max(Int((smoothHalfMs / Double(seg)).rounded()), 1)
        let smooth = (0..<n).map { i -> Double in
            let window = heat.intensity[max(i - half, 0)...min(i + half, n - 1)]
            return window.reduce(0, +) / Double(window.count)
        }
        let wide = max(Int((trendHalfMs / Double(seg)).rounded()), 3)
        let trend = (0..<n).map { i -> Double in
            // The opening segment is everyone pressing play.
            let from = max(i - wide, 1), to = min(i + wide, n - 1)
            guard from <= to else { return smooth[i] }
            let window = (from...to).map { smooth[$0] }.sorted()
            return window[window.count / 2]
        }
        func rise(_ i: Int) -> Double { smooth[i] / max(trend[i], trendFloor) - 1 }
        let head = max(skipHeadMs, 2 * seg)
        let candidates = (0..<n).filter { $0 * seg >= head && $0 * seg <= duration - skipTailMs }
        guard let peak = candidates.max(by: { rise($0) < rise($1) }),
              rise(peak) >= minRise, smooth[peak] - trend[peak] >= minLift else { return nil }
        let floor = rise(peak) * 0.5
        let allowed = Set(candidates)
        var start = peak
        while allowed.contains(start - 1), rise(start - 1) >= floor { start -= 1 }
        var jump = start
        for i in start...peak where heat.intensity[i] / max(trend[i], trendFloor) - 1 >= floor {
            jump = i
            break
        }
        return jump * seg
    }

    // MARK: The words

    /// The first time the chorus comes round: the earliest line of the most
    /// repeated lyric, walked back over the lines of its block before it.
    static func chorusMs(_ lines: [LyricLine], durationMs: Int) -> Int? {
        if durationMs > 0 && durationMs < minSongMs { return nil }
        let timed = lines.filter { $0.timeMs >= 0 && !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }
        guard timed.count >= 4 else { return nil }
        let keys = timed.map { String($0.text.lowercased().filter { $0.isLetter || $0.isNumber }) }
        var counts: [String: Int] = [:]
        for key in keys where key.count >= 4 { counts[key, default: 0] += 1 }
        guard let most = counts.values.max(), most >= 2 else { return nil }
        let limit = durationMs > 0 ? durationMs - skipTailMs : Int.max
        guard let first = keys.indices.first(where: { i in
            counts[keys[i]] == most && timed[i].timeMs >= skipHeadMs && timed[i].timeMs <= limit
        }) else { return nil }
        var start = first
        while start - 1 >= 0 {
            let count = counts[keys[start - 1]] ?? 0
            if count < 2 || count < most - 1 { break }
            if timed[start - 1].timeMs < skipHeadMs || first - start >= 4 { break }
            start -= 1
        }
        return timed[start].timeMs
    }

    /// `targetMs` pulled back to a lyric line starting near it, else a second
    /// before it, so a jump doesn't land mid-word.
    static func snap(_ targetMs: Int, lineStarts: [Int]) -> Int {
        let near = lineStarts.filter { $0 >= targetMs - 4_000 && $0 <= targetMs + 1_500 }
            .min { abs($0 - targetMs) + ($0 > targetMs ? 1_500 : 0) < abs($1 - targetMs) + ($1 > targetMs ? 1_500 : 0) }
        if let near { return max(near - 250, 0) }
        return max(targetMs - 1_000, 0)
    }

    static func fallbackMs(_ durationMs: Int) -> Int {
        if durationMs <= 0 { return fallbackUnknownMs }
        if durationMs < minSongMs { return 0 }
        return min(max(fallbackMinMs, Int(Double(durationMs) * fallbackShare)), durationMs - skipTailMs)
    }

    static func pick(_ heat: Heatmap?, lines: [LyricLine], durationMs: Int) -> BestPartStart {
        let starts = lines.filter { $0.timeMs >= 0 && !$0.text.isEmpty }.map(\.timeMs)
        if let heat, let peak = peakMs(heat, durationMs: durationMs) {
            return BestPartStart(startMs: snap(peak, lineStarts: starts), source: .heatmap)
        }
        if let chorus = chorusMs(lines, durationMs: durationMs) {
            return BestPartStart(startMs: snap(chorus, lineStarts: starts), source: .lyrics)
        }
        return BestPartStart(startMs: fallbackMs(durationMs), source: .fallback)
    }

    // MARK: Fetching

    private static let curves = Locked([String: Heatmap?]())

    /// A YouTube video id rather than a file or an addon's key.
    static func isYouTubeId(_ id: String) -> Bool {
        id.count == 11 && id.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-") }
    }

    /// The curve for `videoId`, asked of youtube.com once per run; a failed
    /// request is not remembered.
    static func heatmap(for videoId: String) async -> Heatmap? {
        guard isYouTubeId(videoId) else { return nil }
        if let known = curves.withLock({ $0[videoId] }) { return known }
        guard let root = try? await InnerTube.shared.webNext(videoId: videoId) else { return nil }
        let heat = parseHeatmap(root)
        curves.withLock { $0[videoId] = .some(heat) }
        return heat
    }
}
