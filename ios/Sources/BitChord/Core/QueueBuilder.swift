import Foundation

/// Builds the station that plays on after a song (QueueBuilder.kt).
///
/// YouTube's watch queues carry the same recording twice (the official audio
/// and the music video under different ids), so songs are matched on a
/// normalised title plus artist rather than on id alone; and a radio leans
/// hard on the seed's artist, so each artist's share of a batch is capped.
enum QueueBuilder {
    /// No more than this many tracks by one artist in a single batch.
    static let perArtistLimit = 2
    /// The artist the station was seeded on gets more room, but not the run of it.
    static let seedArtistLimit = 4
    /// Fewer videos than this in a mix and a video station plays on with its songs too.
    static let minVideoStation = 3

    /// The subset of `candidates` worth appending after `existing`: nothing
    /// already queued, nothing repeated, at most `limit` tracks.
    static func extend(_ existing: [Song], _ candidates: [Song], limit: Int, preferVideos: Bool = false) -> [Song] {
        var taken = existing
        var perArtist: [String: Int] = [:]
        let seedArtists = existing.last.map { artistSet($0.artist) } ?? []
        var out: [Song] = []

        // The catalogue cut is the one a music app wants; videos only stand
        // in when there is nothing else.
        let songsOnly = candidates.filter { !$0.isVideo }
        let videosOnly = candidates.filter(\.isVideo)
        let ordered: [Song]
        if preferVideos && videosOnly.count >= minVideoStation {
            ordered = videosOnly
        } else if preferVideos {
            ordered = candidates
        } else {
            ordered = songsOnly.isEmpty ? candidates : songsOnly
        }

        for candidate in ordered {
            if out.count >= limit { break }
            if taken.contains(where: { isSameRecording($0, candidate) }) { continue }
            let artists = artistSet(candidate.artist)
            if let key = artists.min() {
                let cap = artists.contains(where: seedArtists.contains) ? seedArtistLimit : perArtistLimit
                let played = perArtist[key] ?? 0
                if played >= cap { continue }
                perArtist[key] = played + 1
            }
            taken.append(candidate)
            out.append(candidate)
        }
        return out
    }

    /// Whether two entries are the same recording: ids differ between the
    /// audio and video cuts of a track, which id equality misses.
    static func isSameRecording(_ a: Song, _ b: Song) -> Bool {
        if a.videoId == b.videoId { return true }
        let title = normalisedTitle(a.title)
        if title.isEmpty || title != normalisedTitle(b.title) { return false }
        // One shared name is enough: the two cuts get billed in any order.
        let left = artistSet(a.artist), right = artistSet(b.artist)
        return left.isEmpty || right.isEmpty || !left.isDisjoint(with: right)
    }

    /// `Kesariya (From "Brahmastra") | Official Video` and `Kesariya` are one
    /// recording; remix and cover markers are left in.
    static func normalisedTitle(_ raw: String) -> String {
        var text = raw.lowercased()
        if let bar = text.range(of: " | ") { text = String(text[..<bar.lowerBound]) }
        text = text.replacingOccurrences(of: noise, with: " ", options: [.regularExpression, .caseInsensitive])
        return collapse(text)
    }

    /// The cast behind a credit, split out so billing order stops mattering.
    static func artistSet(_ raw: String) -> Set<String> {
        let text = raw.lowercased().replacingOccurrences(of: #"\s*-\s*topic\b"#, with: " ",
                                                        options: [.regularExpression, .caseInsensitive])
        return Set(split(text, by: [",", "&", "·", "•", ";", " feat", " ft.", " ft ", " x ", " with "])
            .map(collapse)
            .filter { !$0.isEmpty })
    }

    private static let noise =
        #"\((?:official|lyric|lyrics|lyrical|audio|video|visuali[sz]er|full song|hd|4k)[^)]*\)"#
        + #"|\(from[^)]*\)"#
        + #"|\[[^\]]*\]"#
        + #"|\b(?:official (?:video|audio|music video)|lyrical video|full video|4k video)\b"#

    /// Punctuation to spaces, runs of spaces to one, trimmed.
    private static func collapse(_ text: String) -> String {
        text.replacingOccurrences(of: #"[^\p{L}\p{N}]+"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }

    /// Kotlin's split on several delimiters: at each position the first listed one that matches.
    private static func split(_ text: String, by delimiters: [String]) -> [String] {
        var parts: [String] = []
        var current = ""
        var index = text.startIndex
        outer: while index < text.endIndex {
            for delimiter in delimiters where text[index...].hasPrefix(delimiter) {
                parts.append(current)
                current = ""
                index = text.index(index, offsetBy: delimiter.count)
                continue outer
            }
            current.append(text[index])
            index = text.index(after: index)
        }
        parts.append(current)
        return parts
    }
}
