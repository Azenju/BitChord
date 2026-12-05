import Foundation

// More of "Recommandations personnalisées": the station leaning with the
// moment, Home's shelves in the listener's order, and the daily mixes.

/// What the moment asks of the station. There is no audio analysis to read a
/// track's energy from, so it is guessed from its genres and its title.
enum MomentMood: Equatable {
    case calm, lively, neutral

    /// Late at night calm; on the road, or on the way to work, lively.
    static func of(_ context: ListeningContext) -> MomentMood {
        if context.route == .car { return .lively }
        if context.hour >= 22 || context.hour < 6 { return .calm }
        if !context.weekend, context.route == .headphones, (7..<10).contains(context.hour) { return .lively }
        return .neutral
    }

    static let calmWords = [
        "acoustic", "acoustique", "ambient", "ballad", "ballade", "bossa", "chill", "classical", "classique",
        "folk", "jazz", "lofi", "lo-fi", "lullaby", "piano", "singer-songwriter", "sleep", "slowed", "soul",
        "unplugged", "instrumental", "new age", "easy listening", "bolero", "chanson",
    ]
    static let livelyWords = [
        "dance", "edm", "electro", "house", "techno", "trance", "drum and bass", "dnb", "dubstep", "hardstyle",
        "metal", "punk", "rock", "hip hop", "hip-hop", "rap", "trap", "drill", "reggaeton", "funk", "disco",
        "workout", "remix", "club", "sped up", "phonk", "pop punk", "grime",
    ]

    /// From -1 (calm) to 1 (lively); 0 when nothing says.
    static func energy(title: String, genres: [String]) -> Double {
        var calm = 0, lively = 0
        let texts = genres.map { $0.lowercased() } + [title.lowercased()]
        for text in texts {
            if calmWords.contains(where: { text.contains($0) }) { calm += 1 }
            if livelyWords.contains(where: { text.contains($0) }) { lively += 1 }
        }
        let total = calm + lively
        return total == 0 ? 0 : Double(lively - calm) / Double(total)
    }

    /// How well a track of that energy fits the moment, -1 to 1.
    func fit(_ energy: Double) -> Double {
        switch self {
        case .calm: return -energy
        case .lively: return energy
        case .neutral: return 0
        }
    }

    var reason: String {
        switch self {
        case .calm: return "Plus calme, pour la fin de soirée"
        case .lively: return "Plus énergique, pour la route"
        case .neutral: return "Pour ce moment"
        }
    }
}

extension TasteRanker {
    /// How much the listener is drawn to a card: its artists (learned,
    /// chosen, or neighbours of loved ones) and, for a track, the track.
    func appeal(artist: String, videoId: String?, loved: [(key: String, value: Double)]) -> Double {
        let keys = QueueBuilder.artistSet(artist).sorted()
        guard !keys.isEmpty else { return 0 }
        var best = 0.0
        for key in keys {
            var v = state.artists[key]?.value(at: now, halfLife: TasteDecay.artist) ?? 0
            if state.chosenArtists?[key] != nil { v += Self.chosenAffinity }
            if state.blockedArtists[key] != nil { v -= 6 }
            best = abs(v) > abs(best) ? v : best
        }
        let song = Song(videoId: videoId ?? "", title: "", artist: artist)
        let near = neighbourTerm(song, loved: loved).0
        let track = videoId.flatMap { state.songs[$0]?.value(at: now, halfLife: TasteDecay.song) } ?? 0
        return soft(best, 4) + soft(near, 1.5) * 0.6 + soft(track, 3) * 0.5
    }

    /// A shelf's pull: its best few cards, as a shelf is judged at a glance.
    func appeal(_ shelf: HomeShelf, loved: [(key: String, value: Double)]) -> Double {
        let year = Calendar(identifier: .gregorian).component(.year, from: Date(timeIntervalSince1970: now))
        let values = shelf.items.prefix(12)
            .map { item -> Double in
                let pull = appeal(artist: item.subtitle, videoId: item.videoId, loved: loved)
                // A release of this year by an artist the listener is drawn to: fresh.
                let fresh = pull > 0.3 && TopPicks.yearOf(item.subtitle) >= year
                return pull + (fresh ? 0.3 : 0)
            }
            .sorted(by: >)
        let top = values.prefix(5)
        return top.isEmpty ? 0 : top.reduce(0, +) / Double(top.count)
    }

    /// Home's shelves, those the listener is drawn to first. A stable sort:
    /// shelves that say nothing keep YouTube's order between them; `keepFirst`
    /// leaves the lead shelf (YouTube's own picks) where it is.
    func ordered(_ shelves: [HomeShelf], keepFirst: Bool) -> [HomeShelf] {
        guard shelves.count > 1 else { return shelves }
        let loved = lovedArtists
        let head = keepFirst ? Array(shelves.prefix(1)) : []
        let rest = Array(shelves.dropFirst(head.count))
        // Bucketed, so near-equal shelves keep their order.
        let scored = rest.enumerated().map { (index: $0.offset, shelf: $0.element,
                                              bucket: (appeal($0.element, loved: loved) * 4).rounded()) }
        let sorted = scored.sorted { $0.bucket != $1.bucket ? $0.bucket > $1.bucket : $0.index < $1.index }
        // Cards by blocked artists are left out.
        let cleaned = sorted.map { entry -> HomeShelf in
            var shelf = entry.shelf
            shelf.items.removeAll { item in
                QueueBuilder.artistSet(item.subtitle).contains { state.blockedArtists[$0] != nil }
            }
            return shelf
        }
        return head + cleaned.filter { !$0.items.isEmpty }
    }
}

/// "Mix du jour": a handful of the listener's favourite artists, their close
/// neighbours, and tracks the radio finds around them (Daily Mix).
struct DailyMix: Codable, Equatable, Identifiable {
    var number: Int
    /// The artists it is made of, as shown.
    var artists: [String]
    var keys: [String]
    /// Tracks already loved by those artists.
    var familiar: [Song]
    var artworkURLs: [URL]

    var id: Int { number }
    var title: String { "Mix du jour \(number)" }
    var subtitle: String {
        switch artists.count {
        case 0: return ""
        case 1: return artists[0]
        case 2: return "\(artists[0]) et \(artists[1])"
        default: return "\(artists[0]), \(artists[1]) et plus"
        }
    }
}

extension TasteRanker {
    static let maxMixes = 4

    /// The listener's taste groups, one mix each. Greedy clustering of the
    /// loved artists: the strongest not yet placed leads, the loved artists
    /// most related to it (named together, or heard together) join it, then
    /// its closest neighbours, heard or not.
    func dailyMixes(pool: [Song]) -> [DailyMix] {
        let loved = lovedArtists
        var used = Set<String>()
        var mixes: [DailyMix] = []
        var seen = Set<String>()
        let songs = pool.filter { seen.insert($0.videoId).inserted && !isFiltered($0) }
        // Everyone the profile links to anyone, as candidate neighbours.
        let linked = Set((state.links ?? [:]).keys.flatMap { $0.split(separator: "|").map(String.init) })
            .union((state.cooc ?? [:]).keys)

        for (lead, _) in loved where !used.contains(lead) {
            guard mixes.count < Self.maxMixes else { break }
            var keys = [lead]
            let lovedNear = loved.map(\.key)
                .filter { $0 != lead && !used.contains($0) }
                .map { ($0, relatedness(lead, $0)) }
                .filter { $0.1 > 0.3 }
                .sorted { $0.1 > $1.1 }
                .prefix(3)
                .map(\.0)
            keys += lovedNear
            let neighbours = linked
                .filter { !keys.contains($0) && !used.contains($0) && state.blockedArtists[$0] == nil }
                .map { ($0, relatedness(lead, $0)) }
                .filter { $0.1 > 0.45 }
                .sorted { $0.1 > $1.1 }
                .prefix(2)
                .map(\.0)
            keys += neighbours
            let familiar = songs
                .filter { !Set(TasteProfile.artistKeys($0)).isDisjoint(with: keys) }
                .map { ($0, state.songs[$0.videoId]?.value(at: now, halfLife: TasteDecay.song) ?? 0) }
                .filter { $0.1 > 0 }
                .sorted { $0.1 > $1.1 }
                .prefix(20)
                .map(\.0)
            // A mix needs something to start from: a loved track, or an artist picked by hand.
            guard !familiar.isEmpty || state.chosenArtists?[lead] != nil else { continue }
            used.formUnion(keys)
            let names = keys.map { key in
                state.chosenArtists?[key]?.name
                    ?? songs.first { TasteProfile.artistKeys($0) == [key] }?.artist
                    ?? key.capitalized
            }
            var art = familiar.compactMap(\.thumbnailURL)
            if let chosen = state.chosenArtists?[lead]?.thumbnailURL { art.insert(chosen, at: 0) }
            mixes.append(DailyMix(number: mixes.count + 1, artists: names, keys: keys, familiar: Array(familiar),
                                  artworkURLs: Array(art.prefix(4))))
        }
        return mixes
    }

    /// How alike two tracks are, for the diversity: the same artist is the
    /// same, otherwise as related as their artists are.
    func trackLikeness(_ a: Song, _ b: Song) -> Double {
        let ka = TasteProfile.artistKeys(a), kb = TasteProfile.artistKeys(b)
        if !Set(ka).isDisjoint(with: kb) { return 1 }
        var best = 0.0
        for x in ka { for y in kb { best = max(best, relatedness(x, y)) } }
        return best
    }

    /// Picks in order by Maximal Marginal Relevance: each next track as
    /// relevant as can be, less what it shares with the last few picked;
    /// never the artist just played while another will do.
    func diversified(_ candidates: [(song: Song, relevance: Double)], length: Int, lambda: Double = 0.7,
                     balance: ((Song) -> Int)? = nil) -> [Song] {
        var pool = candidates
        var out: [Song] = []
        var lastGroup: Int?
        while out.count < length, !pool.isEmpty {
            var bestIndex = 0, bestValue = -Double.infinity
            let window = out.suffix(4)
            for (i, item) in pool.enumerated() {
                let similar = window.map { trackLikeness($0, item.song) }.max() ?? 0
                var value = lambda * item.relevance - (1 - lambda) * similar
                if let last = out.last, !Set(TasteProfile.artistKeys(last)).isDisjoint(with: TasteProfile.artistKeys(item.song)) {
                    value -= Self.backToBack
                }
                // Known and new by turns, when the caller tells them apart.
                if let balance, let lastGroup, balance(item.song) == lastGroup { value -= 0.25 }
                if value > bestValue { bestValue = value; bestIndex = i }
            }
            let chosen = pool.remove(at: bestIndex)
            lastGroup = balance?(chosen.song)
            out.append(chosen.song)
        }
        return out
    }

    /// One mix's tracks: its loved tracks (in a new order every day) and what
    /// the radio found around them, in the listener's order, spread by MMR.
    func mixTracks(_ mix: DailyMix, radio: [Song], day: Int, length: Int = 30) -> [Song] {
        var seen = Set<String>()
        let familiar = mix.familiar.filter { seen.insert($0.videoId).inserted }
        var generator = DayGenerator(seed: UInt64(day * 31 + mix.number))
        let known = familiar.shuffled(using: &generator)
        let fresh = rank(radio.filter { song in !familiar.contains { QueueBuilder.isSameRecording($0, song) } })
            .filter { seen.insert($0.song.videoId).inserted }
        let knownIds = Set(known.map(\.videoId))
        let candidates: [(song: Song, relevance: Double)] = known.enumerated().map { (song: $0.element, relevance: 0.9 - Double($0.offset) * 0.01) }
            + fresh.map { (song: $0.song, relevance: soft($0.score, 3)) }
        return diversified(candidates, length: length, balance: { knownIds.contains($0.videoId) ? 0 : 1 })
    }

    /// Three skips running: which way to turn. Each taste group the skips
    /// did not touch, nor anything close to them, is a direction; a draw from
    /// how its artists have fared (Thompson sampling, at this moment of the
    /// day too) picks one, and its best loved track not heard lately starts
    /// the station again. With it, the skipped artists' close neighbours to
    /// set aside as well, so the station really turns.
    func newDirection(pool: [Song], skipped: [Song]) -> (seed: Song, label: String, avoid: Set<String>)? {
        let skippedKeys = Set(skipped.flatMap(TasteProfile.artistKeys))
        guard !skippedKeys.isEmpty else { return nil }
        let near = Set(lovedArtists.map(\.key).filter { key in skippedKeys.contains { relatedness($0, key) > 0.6 } })
        let avoid = skippedKeys.union(near)
        var best: (Double, Song, DailyMix)?
        for mix in dailyMixes(pool: pool) where Set(mix.keys).isDisjoint(with: avoid) {
            var stat = BetaStat()
            for key in mix.keys {
                let v = state.artists[key]?.value(at: now, halfLife: TasteDecay.artist) ?? 0
                stat.a += max(v, 0) / 2
                stat.b += max(-v, 0) / 2
                if let context, let c = state.contextArtists["\(context.key)#\(key)"]?.value(at: now, halfLife: TasteDecay.context) {
                    stat.a += max(c, 0) / 2
                    stat.b += max(-c, 0) / 2
                }
            }
            guard let seed = mix.familiar.first(where: { song in
                !skipped.contains { QueueBuilder.isSameRecording($0, song) }
                    && (state.lastPlayed[song.videoId].map { now - $0 > TasteDecay.day } ?? true)
            }) else { continue }
            let draw = stat.sample(random)
            if best == nil || draw > best!.0 { best = (draw, seed, mix) }
        }
        guard let best else { return nil }
        return (best.1, best.2.artists.first ?? best.1.artist, avoid)
    }
}

/// A plain seeded generator, so a day's shuffle is the same all day.
struct DayGenerator: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed &+ 0x9E3779B97F4A7C15 }
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}

extension TasteProfile {
    /// Home's shelves in the listener's order, while the option is on.
    func orderShelves(_ shelves: [HomeShelf], keepFirst: Bool, now: Date = Date()) -> [HomeShelf] {
        guard TasteSettings.enabled, !snapshot().isEmpty else { return shelves }
        return TasteRanker(state: snapshot(), now: now.timeIntervalSince1970, context: nil,
                           discovery: TasteSettings.discovery)
            .ordered(shelves, keepFirst: keepFirst)
    }
}
