import Foundation

/// A stretch of a credit line: a credited name, or the joiner between two.
struct CreditSegment: Hashable {
    var text: String
    var credit: ArtistRef? = nil
}

/// The credits to draw for a track, and the line cut into stretches that each
/// open their own artist (ArtistCredits.kt).
enum ArtistCredits {
    /// The marks a byline joins credits with (CreditJoiner).
    static let joiner = #"\s*,\s*|\s*，\s*|\s+&\s+|\s+＆\s+|\s*•\s*|\s*·\s*|\s*・\s*|\s*、\s*"#

    /// The linked artists first; failing those, the line split on its joiners,
    /// with the track's own artist id kept for the lead and nobody else.
    static func credits(artist: String, artists: [ArtistRef]?, primaryArtistId: String?) -> [ArtistRef] {
        let stated = (artists ?? []).filter { !$0.name.trimmingCharacters(in: .whitespaces).isEmpty }
        if !stated.isEmpty { return stated }
        return split(artist, primaryArtistId: primaryArtistId)
    }

    static func credits(_ song: Song) -> [ArtistRef] {
        credits(artist: song.artist, artists: song.artists, primaryArtistId: song.artistId)
    }

    private static func split(_ artist: String, primaryArtistId: String?) -> [ArtistRef] {
        let text = artist.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return [] }
        guard let regex = try? NSRegularExpression(pattern: joiner) else {
            return [ArtistRef(name: text, browseId: primaryArtistId)]
        }
        let ns = text as NSString
        var out: [ArtistRef] = []
        var start = 0
        for cut in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let name = ns.substring(with: NSRange(location: start, length: cut.range.location - start))
                .trimmingCharacters(in: .whitespaces)
            if !name.isEmpty {
                out.append(ArtistRef(name: name, browseId: out.isEmpty ? primaryArtistId : nil))
            }
            start = cut.range.location + cut.range.length
        }
        let tail = ns.substring(from: start).trimmingCharacters(in: .whitespaces)
        if !tail.isEmpty { out.append(ArtistRef(name: tail, browseId: out.isEmpty ? primaryArtistId : nil)) }
        return out.isEmpty ? [ArtistRef(name: text, browseId: primaryArtistId)] : out
    }

    /// `text` as drawn, cut into the credited names (matched ignoring case,
    /// longest first) and the plain stretches between them (creditSegments).
    static func segments(_ text: String, _ credits: [ArtistRef]) -> [CreditSegment] {
        guard !text.isEmpty else { return [] }
        var seen = Set<String>()
        let names = credits
            .filter { !$0.name.isEmpty && seen.insert($0.name.lowercased()).inserted }
            .sorted { $0.name.count > $1.name.count }
        guard !names.isEmpty else { return [CreditSegment(text: text)] }
        var out: [CreditSegment] = []
        var plain = ""
        var index = text.startIndex
        while index < text.endIndex {
            let rest = text[index...]
            if let hit = names.first(where: { rest.range(of: $0.name, options: [.caseInsensitive, .anchored]) != nil }),
               let range = rest.range(of: hit.name, options: [.caseInsensitive, .anchored]) {
                if !plain.isEmpty {
                    out.append(CreditSegment(text: plain))
                    plain = ""
                }
                // The line's own spelling, not the credit's.
                out.append(CreditSegment(text: String(text[range]), credit: hit))
                index = range.upperBound
            } else {
                plain.append(text[index])
                index = text.index(after: index)
            }
        }
        if !plain.isEmpty { out.append(CreditSegment(text: plain)) }
        return out
    }
}
