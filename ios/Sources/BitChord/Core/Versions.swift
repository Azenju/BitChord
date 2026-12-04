import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// How two cuts of one track line up (VersionTimeMap): the stretches both
/// share, each as where it starts in this cut, where in the other, and how long.
struct VersionTimeMap: Equatable {
    struct Segment: Equatable {
        var fromStartMs: Int64
        var toStartMs: Int64
        var durationMs: Int64
    }

    let segments: [Segment]

    init?(_ segments: [Segment]) {
        guard !segments.isEmpty else { return nil }
        self.segments = segments.sorted { $0.fromStartMs < $1.fromStartMs }
    }

    /// Where `positionMs` of the playing cut falls in the other. Outside a
    /// shared stretch (a video's spoken intro) it lands where the music picks
    /// up again; past the last, at its end.
    func map(_ positionMs: Int64) -> Int64 {
        for segment in segments {
            if positionMs < segment.fromStartMs { return segment.toStartMs }
            let into = positionMs - segment.fromStartMs
            if into < segment.durationMs { return segment.toStartMs + into }
        }
        let last = segments[segments.count - 1]
        return last.toStartMs + last.durationMs
    }

    /// The same pairing read from the other side.
    func inverted() -> VersionTimeMap {
        VersionTimeMap(segments.map { Segment(fromStartMs: $0.toStartMs, toStartMs: $0.fromStartMs, durationMs: $0.durationMs) })!
    }

    /// A counterpart's `segmentMap`; its int64s come as strings or numbers.
    static func of(_ counterpart: JSON) -> VersionTimeMap? {
        func number(_ segment: JSON, _ key: String) -> Int64? {
            if let text = segment.s(key) { return Int64(text) }
            return (segment[key] as? NSNumber)?.int64Value
        }
        let segments = (counterpart.o("segmentMap")?.a("segment") ?? []).compactMap { segment -> Segment? in
            guard let from = number(segment, "primaryVideoStartTimeMilliseconds"),
                  let to = number(segment, "counterpartVideoStartTimeMilliseconds"),
                  let length = number(segment, "durationMilliseconds"), length > 0 else { return nil }
            return Segment(fromStartMs: from, toStartMs: to, durationMs: length)
        }
        return VersionTimeMap(segments)
    }
}

/// The other version of a track, as YouTube Music pairs it.
struct VersionPair {
    var song: Song
    var timeMap: VersionTimeMap?
}

/// A music video's song and a song's video (resolveAudio, resolveVideo):
/// YouTube Music's own pairing first, signed in, then a search held to the
/// same recording. Answers are kept, a genuine "none" too.
enum Versions {
    private struct Store {
        var audio: [String: Song] = [:]
        var video: [String: Song] = [:]
        var maps: [String: VersionTimeMap] = [:]
    }

    private static let store = Locked(Store())

    /// What to search for: the title without its packaging, with and then without the artist.
    static func queries(for song: Song) -> [String] {
        let title = AddonMatcher.cleanTitle(song.title)
        guard !title.isEmpty else { return [] }
        let artist = AddonMatcher.primaryArtist(song.artist)
        return artist.isEmpty ? [title] : ["\(title) \(artist)", title]
    }

    /// The official other cut of `song` among `candidates`: the same title
    /// once credits and packaging are off, a shared artist, and the kind
    /// wanted. Duration only ranks: a video's intro can run a minute long.
    static func official(_ candidates: [Song], for song: Song, wantAudio: Bool) -> Song? {
        let wanted = AddonMatcher.normalize(AddonMatcher.cleanTitle(song.title))
        guard !wanted.isEmpty else { return nil }
        let artists = AddonMatcher.artistSet(song.artist)
        let scored = candidates.compactMap { candidate -> (Song, Int)? in
            guard candidate.videoId != song.videoId, candidate.isVideo != wantAudio,
                  AddonMatcher.normalize(AddonMatcher.cleanTitle(candidate.title)) == wanted else { return nil }
            let theirs = AddonMatcher.artistSet(candidate.artist)
            var score = 0
            if !artists.isEmpty, !theirs.isEmpty {
                if artists.isDisjoint(with: theirs) {
                    let mine = AddonMatcher.normalize(song.artist), other = AddonMatcher.normalize(candidate.artist)
                    guard !mine.isEmpty, !other.isEmpty, mine.contains(other) || other.contains(mine) else { return nil }
                    score += 500
                } else {
                    score += 1_000
                }
            }
            if let expected = song.durationSeconds {
                score -= candidate.durationSeconds.map { Int(abs(expected - $0)) } ?? 120
            }
            return (candidate, score)
        }
        return scored.max { $0.1 < $1.1 }?.0
    }

    static func cachedAudio(_ videoId: String) -> Song? { store.withLock { $0.audio[videoId] } }
    static func cachedVideo(_ videoId: String) -> Song? { store.withLock { $0.video[videoId] } }

    /// How `from` lines up against `to`, when YouTube said.
    static func timeMap(from: String, to: String) -> VersionTimeMap? {
        store.withLock { $0.maps[from + ">" + to] }
    }

    private static func remember(_ pair: VersionPair, of song: Song, audio: Bool) {
        store.withLock { store in
            if audio { store.audio[song.videoId] = pair.song } else { store.video[song.videoId] = pair.song }
            if let map = pair.timeMap {
                store.maps[song.videoId + ">" + pair.song.videoId] = map
                store.maps[pair.song.videoId + ">" + song.videoId] = map.inverted()
            }
        }
    }

    /// The song a music video is of, or the video itself when it has none.
    static func audio(of song: Song, client: InnerTube = .shared) async -> Song {
        guard song.isVideo else { return song }
        if let known = cachedAudio(song.videoId) { return known }
        if client.session != nil, let root = try? await client.next(videoId: song.videoId),
           let pair = Parser.versionPair(root, videoId: song.videoId, wantAudio: true) {
            remember(pair, of: song, audio: true)
            return pair.song
        }
        var failed = false
        for query in queries(for: song) {
            guard let rows = try? await client.searchSongs(query) else { failed = true; continue }
            if let match = official(rows, for: song, wantAudio: true) {
                remember(VersionPair(song: match, timeMap: nil), of: song, audio: true)
                return match
            }
        }
        // A failed search may only have been the network: asked again next time.
        if !failed { store.withLock { $0.audio[song.videoId] = song } }
        return song
    }

    /// The music video of a song, or nil.
    static func video(of song: Song, client: InnerTube = .shared) async -> Song? {
        guard !song.isVideo else { return nil }
        if let known = cachedVideo(song.videoId) { return known.videoId == song.videoId ? nil : known }
        if client.session != nil, let root = try? await client.next(videoId: song.videoId),
           let pair = Parser.versionPair(root, videoId: song.videoId, wantAudio: false) {
            remember(pair, of: song, audio: false)
            return pair.song
        }
        var failed = false
        for query in queries(for: song) {
            guard let page = try? await client.searchPage(query, filter: .videos) else { failed = true; continue }
            if let match = official(page.rows.compactMap(\.song), for: song, wantAudio: false) {
                remember(VersionPair(song: match, timeMap: nil), of: song, audio: false)
                return match
            }
        }
        if !failed { store.withLock { $0.video[song.videoId] = song } }
        return nil
    }
}
