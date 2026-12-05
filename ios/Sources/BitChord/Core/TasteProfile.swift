import Foundation

// "Recommandations personnalisées": an option on top of Android's station
// (QueueBuilder), off by default. What the listener does with each track is
// learned on the phone, and the radio YouTube Music offers is re-ranked and
// filtered with it before QueueBuilder takes its pick. Nothing leaves the phone.

/// The option and its slider, read where they are needed.
enum TasteSettings {
    static let enabledKey = "recs.enabled"
    static let discoveryKey = "recs.discovery"
    static let defaultDiscovery = 0.3

    /// "Recommandations personnalisées": off unless turned on.
    static var enabled: Bool { UserDefaults.standard.bool(forKey: enabledKey) }

    /// "Familier ↔ Découverte", 0 to 1.
    static var discovery: Double {
        let value = UserDefaults.standard.object(forKey: discoveryKey) as? Double ?? defaultDiscovery
        return min(max(value, 0), 1)
    }
}

/// What the station is asked for: the moment, and the session's mood.
struct TasteRequest: Sendable {
    var context: ListeningContext?
    /// Artists the listener has just skipped several times in a row.
    var avoidArtists: Set<String> = []
    var seedTitle: String?
    /// The seed's credit: the station's artists are learned as its neighbours.
    var seedArtist: String?
    /// The last tracks before the batch (the queue's tail): its first track
    /// should not be by the same artist.
    var recent: [Song] = []
}

/// An artist picked in "Artistes que vous aimez".
struct ChosenArtist: Codable, Equatable, Hashable {
    var name: String
    var browseId: String?
    var thumbnailURL: URL?
}

/// What the listener did with a track, and how much it says.
enum TasteSignal: String, Codable, CaseIterable {
    /// Skipped in its first 10 seconds.
    case skippedEarly
    /// Skipped between 10 and 30 seconds in.
    case skippedLate
    /// Heard to the end (or nearly).
    case completed
    /// Started again, by hand or on repeat.
    case replayed
    /// Picked from a search.
    case searched
    /// Added to a playlist.
    case playlisted
    /// Starred.
    case liked
    /// Taken back a little to hear a bit again.
    case seekedBack
    /// Turned up while it played.
    case louder
    /// Taken out of the queue.
    case removed
    /// "Pas intéressé", or "Je n'aime pas".
    case notInterested

    var weight: Double {
        switch self {
        case .skippedEarly: return -3
        case .skippedLate: return -1
        case .completed: return 1
        case .replayed: return 2.5
        case .searched: return 2
        case .playlisted: return 2.5
        case .liked: return 3
        case .seekedBack: return 0.6
        case .louder: return 0.4
        case .removed: return -2
        case .notInterested: return -4
        }
    }

    /// Signals that come from listening, which say something about the moment
    /// (the hour, the day, the output) and not only about the track.
    var isListening: Bool {
        switch self {
        case .skippedEarly, .skippedLate, .completed, .replayed, .seekedBack, .louder: return true
        default: return false
        }
    }
}

/// Where the sound goes.
enum ListeningRoute: String, Codable {
    case headphones, speaker, car, other
}

/// When and how the listener is listening.
struct ListeningContext: Equatable, Codable {
    var hour: Int
    var weekend: Bool
    var route: ListeningRoute

    /// Night (0–5), morning (6–11), afternoon (12–17), evening (18–23).
    var slot: String {
        switch hour {
        case 0..<6: return "night"
        case 6..<12: return "morning"
        case 12..<18: return "afternoon"
        default: return "evening"
        }
    }

    var key: String { "\(slot)|\(weekend ? "weekend" : "week")|\(route.rawValue)" }

    /// The words "Pourquoi ce titre ?" uses for this moment.
    var label: String {
        let when: String
        switch slot {
        case "night": when = "la nuit"
        case "morning": when = "le matin"
        case "afternoon": when = "l'après-midi"
        default: when = "le soir"
        }
        switch route {
        case .headphones: return "\(when), au casque"
        case .car: return "\(when), en voiture"
        case .speaker: return "\(when), sur le haut-parleur"
        case .other: return weekend ? "\(when), le week-end" : when
        }
    }

    static func at(_ date: Date, route: ListeningRoute, calendar: Calendar = .current) -> ListeningContext {
        let hour = calendar.component(.hour, from: date)
        let weekday = calendar.component(.weekday, from: date)
        return ListeningContext(hour: hour, weekend: weekday == 1 || weekday == 7, route: route)
    }
}

/// A score that fades: halved every `halfLife` seconds since it last moved.
struct Affinity: Codable, Equatable {
    var score: Double = 0
    /// When it last moved (seconds since 1970).
    var at: Double = 0
    var count: Int = 0

    func value(at now: Double, halfLife: Double) -> Double {
        guard score != 0 else { return 0 }
        return score * pow(0.5, max(now - at, 0) / halfLife)
    }

    mutating func add(_ amount: Double, at now: Double, halfLife: Double) {
        score = value(at: now, halfLife: halfLife) + amount
        at = now
        count += 1
    }
}

/// Everything learned, as it is saved.
struct TasteState: Codable, Equatable {
    var songs: [String: Affinity] = [:]
    var artists: [String: Affinity] = [:]
    var albums: [String: Affinity] = [:]
    var genres: [String: Affinity] = [:]
    /// An artist in one listening moment: "<context key>#<artist key>".
    var contextArtists: [String: Affinity] = [:]
    /// When each track was last heard (seconds since 1970).
    var lastPlayed: [String: Double] = [:]
    /// Never recommended again: artist key → the name as it was shown.
    var blockedArtists: [String: String] = [:]
    /// Whether the profile was started from the stars and Replay (once).
    var seeded: Bool? = nil
    /// Artists heard as neighbours, "a|b" (keys in order): found together in
    /// a station, confirmed by listening, or named by YouTube's "Fans might
    /// also like". It stands in for genres when there are none.
    var links: [String: Affinity]? = nil
    /// "Artistes que vous aimez": artist key → the artist. They do not fade.
    var chosenArtists: [String: ChosenArtist]? = nil
    /// How the tracks the algorithm picked fared, week by week ("2026-W49").
    var weekly: [String: WeekStat]? = nil
    /// Artists heard close together in the listening, a few tracks apart:
    /// artist key → artist key → weight. Its rows, compared by cosine, are
    /// the artists' learned likeness (item2vec's idea, kept to counts).
    var cooc: [String: [String: Double]]? = nil
    /// Tracks the station put near the front without them being played.
    var offered: [String: Affinity]? = nil
    /// How the discoveries fared: heard through or skipped.
    var exploration: BetaStat? = nil

    var isEmpty: Bool {
        songs.isEmpty && artists.isEmpty && blockedArtists.isEmpty
            && (chosenArtists ?? [:]).isEmpty && (links ?? [:]).isEmpty
    }
}

/// A success rate learned from few trials: Beta(a, b), drawn from for
/// Thompson sampling. Kept to about 60 trials so it follows the listener.
struct BetaStat: Codable, Equatable {
    var a: Double = 1
    var b: Double = 1

    var mean: Double { a / (a + b) }

    mutating func record(_ success: Bool) {
        if success { a += 1 } else { b += 1 }
        let total = a + b
        if total > 60 { a *= 60 / total; b *= 60 / total }
    }

    /// One draw: the mean, spread as much as the trials leave in doubt
    /// (the normal approximation of the Beta, plenty here).
    func sample(_ random: () -> Double) -> Double {
        let n = a + b
        let sd = (a * b / (n * n * (n + 1))).squareRoot()
        let u1 = max(random(), 1e-9), u2 = random()
        let z = (-2 * log(u1)).squareRoot() * cos(2 * .pi * u2)
        return min(max(mean + sd * z, 0), 1)
    }
}

/// One week of the algorithm's picks: heard through, or skipped.
struct WeekStat: Codable, Equatable {
    var completed = 0
    var skipped = 0

    var total: Int { completed + skipped }
    /// Share heard through, once there is enough to say.
    var rate: Double? { total >= 5 ? Double(completed) / Double(total) : nil }
}

enum TasteDecay {
    static let day: Double = 24 * 3600
    static let song = 60 * day
    static let artist = 45 * day
    static let album = 45 * day
    static let genre = 60 * day
    static let context = 30 * day
    static let link = 120 * day
    static let offered = 30 * day
}

/// The listener's taste, kept in a file next to the listening history.
final class TasteProfile: @unchecked Sendable {
    static let shared = TasteProfile(file: TasteProfile.defaultFile)

    static var defaultFile: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("taste-profile.json")
    }

    /// Kept to this many entries each, the faintest let go first.
    static let maxSongs = 3_000
    static let maxArtists = 1_500
    static let maxContext = 3_000
    static let maxLinks = 5_000

    private let lock = NSLock()
    private var state = TasteState()
    private let file: URL?
    private let writer = DispatchQueue(label: "bitchord.taste", qos: .utility)
    private var writeScheduled = false
    /// Why each track the station offered is there, for "Pourquoi ce titre ?".
    private var reasons: [String: String] = [:]
    /// The seed artists of the station each track came from, for the links.
    private var stationSeeds: [String: [String]] = [:]
    /// The artists of the last tracks heard through, for the co-occurrences.
    private var recentHeard: [[String]] = []
    /// Tracks heard this many apart or closer count as heard together.
    static let coocWindow = 3
    static let maxCoocRow = 30

    init(file: URL?) {
        self.file = file
        if let file, let data = try? Data(contentsOf: file),
           let saved = try? JSONDecoder().decode(TasteState.self, from: data) {
            state = saved
        }
    }

    /// The artists a credit names, as keys (QueueBuilder's split).
    static func artistKeys(_ song: Song) -> [String] {
        QueueBuilder.artistSet(song.artist).sorted()
    }

    static func albumKey(_ song: Song) -> String? {
        if let id = song.albumId, !id.isEmpty { return id }
        guard let album = song.album?.trimmingCharacters(in: .whitespaces), !album.isEmpty else { return nil }
        return album.lowercased() + "|" + (artistKeys(song).first ?? "")
    }

    func snapshot() -> TasteState {
        lock.lock(); defer { lock.unlock() }
        return state
    }

    /// Learns from one thing the listener did, while the option is on.
    func learn(_ signal: TasteSignal, song: Song, context: ListeningContext? = nil) {
        guard TasteSettings.enabled else { return }
        record(signal, song: song, genres: ArtistFacts.shared.genres(for: song.artist), context: context)
    }

    /// Learns from one thing the listener did.
    func record(_ signal: TasteSignal, song: Song, genres: [String] = [], context: ListeningContext? = nil,
                now: Date = Date()) {
        let t = now.timeIntervalSince1970
        lock.lock()
        apply(signal.weight, song: song, genres: genres, context: signal.isListening ? context : nil, at: t)
        if signal.isListening {
            state.lastPlayed[song.videoId] = t
            state.offered?[song.videoId] = nil
        }
        if signal == .completed || signal == .replayed { noteHeard(Self.artistKeys(song)) }
        // A discovery: whether it was a good one tunes how much to explore.
        if let why = reasons[song.videoId], why.hasPrefix(TasteRanker.discoveryReason) {
            var stat = state.exploration ?? BetaStat()
            switch signal {
            case .completed, .replayed, .liked, .playlisted: stat.record(true)
            case .skippedEarly, .notInterested: stat.record(false)
            default: break
            }
            state.exploration = stat
        }
        // A track the algorithm put there: how it fared counts for the week.
        if reasons[song.videoId] != nil {
            let key = Self.weekKey(now)
            var weeks = state.weekly ?? [:]
            switch signal {
            case .completed: weeks[key, default: WeekStat()].completed += 1
            case .skippedEarly, .skippedLate, .notInterested: weeks[key, default: WeekStat()].skipped += 1
            default: break
            }
            if weeks.count > 60 {
                weeks = Dictionary(uniqueKeysWithValues: weeks.sorted { $0.key > $1.key }.prefix(52).map { ($0.key, $0.value) })
            }
            state.weekly = weeks
        }
        // Heard through or turned down off a station: its seed and this artist
        // are neighbours, or less so.
        if let seeds = stationSeeds[song.videoId] {
            let amount: Double
            switch signal {
            case .completed, .replayed, .liked, .playlisted: amount = 0.6
            case .skippedEarly, .notInterested: amount = -0.4
            default: amount = 0
            }
            if amount != 0 { link(seeds, Self.artistKeys(song), amount, at: t) }
        }
        trim(now: t)
        lock.unlock()
        scheduleWrite()
    }

    /// Heard through: its artists and those of the last few tracks heard
    /// count as heard together. Under the lock.
    private func noteHeard(_ keys: [String]) {
        guard !keys.isEmpty else { return }
        var rows = state.cooc ?? [:]
        for (distance, earlier) in recentHeard.reversed().enumerated() {
            let w = 1 / Double(distance + 1)
            for a in keys {
                for b in earlier where a != b {
                    rows[a, default: [:]][b, default: 0] += w
                    rows[b, default: [:]][a, default: 0] += w
                }
            }
        }
        for key in Set(keys + recentHeard.flatMap { $0 }) {
            if let row = rows[key], row.count > Self.maxCoocRow + 5 {
                rows[key] = Dictionary(uniqueKeysWithValues: row.sorted { $0.value > $1.value }.prefix(Self.maxCoocRow).map { ($0.key, $0.value) })
            }
        }
        if rows.count > Self.maxArtists + 100 {
            let kept = rows.sorted { $0.value.values.reduce(0, +) > $1.value.values.reduce(0, +) }.prefix(Self.maxArtists)
            rows = Dictionary(uniqueKeysWithValues: kept.map { ($0.key, $0.value) })
        }
        state.cooc = rows
        recentHeard.append(keys)
        if recentHeard.count > Self.coocWindow { recentHeard.removeFirst() }
    }

    /// A run of tracks heard through, as from the listening (tests, imports).
    func recordSequence(_ songs: [Song], now: Date = Date()) {
        lock.lock()
        for song in songs { noteHeard(Self.artistKeys(song)) }
        lock.unlock()
        scheduleWrite()
    }

    /// One signal's weight spread over the track, its artists, album and genres. Under the lock.
    private func apply(_ w: Double, song: Song, genres: [String], context: ListeningContext?, at t: Double) {
        state.songs[song.videoId, default: Affinity()].add(w, at: t, halfLife: TasteDecay.song)
        for artist in Self.artistKeys(song) {
            state.artists[artist, default: Affinity()].add(w * 0.6, at: t, halfLife: TasteDecay.artist)
            if let context {
                state.contextArtists["\(context.key)#\(artist)", default: Affinity()]
                    .add(w * 0.5, at: t, halfLife: TasteDecay.context)
            }
        }
        if let album = Self.albumKey(song) {
            state.albums[album, default: Affinity()].add(w * 0.4, at: t, halfLife: TasteDecay.album)
        }
        for genre in genres.prefix(2) {
            state.genres[genre.lowercased(), default: Affinity()].add(w * 0.3, at: t, halfLife: TasteDecay.genre)
        }
    }

    static func linkKey(_ a: String, _ b: String) -> String { a < b ? "\(a)|\(b)" : "\(b)|\(a)" }

    /// Every artist of `left` a neighbour of every artist of `right`. Under the lock.
    private func link(_ left: [String], _ right: [String], _ amount: Double, at t: Double) {
        for a in left {
            for b in right where a != b {
                state.links = state.links ?? [:]
                state.links![Self.linkKey(a, b), default: Affinity()].add(amount, at: t, halfLife: TasteDecay.link)
            }
        }
    }

    /// Neighbours by name, from outside a station: YouTube's "Fans might also like".
    func linkArtists(_ name: String, to related: [String], amount: Double = 1, now: Date = Date()) {
        let left = QueueBuilder.artistSet(name).sorted()
        let right = related.flatMap { QueueBuilder.artistSet($0) }
        guard !left.isEmpty, !right.isEmpty else { return }
        lock.lock()
        link(left, right, amount, at: now.timeIntervalSince1970)
        trim(now: now.timeIntervalSince1970)
        lock.unlock()
        scheduleWrite()
    }

    /// "Artistes que vous aimez": picked or let go.
    func choose(_ artist: ChosenArtist, _ chosen: Bool) {
        let keys = QueueBuilder.artistSet(artist.name).sorted()
        guard !keys.isEmpty else { return }
        lock.lock()
        var map = state.chosenArtists ?? [:]
        for key in keys { map[key] = chosen ? artist : nil }
        state.chosenArtists = map
        if chosen { for key in keys { state.blockedArtists[key] = nil } }
        lock.unlock()
        scheduleWrite()
    }

    var chosenArtists: [ChosenArtist] {
        Array(Set((snapshot().chosenArtists ?? [:]).values)).sorted { $0.name.localizedCompare($1.name) == .orderedAscending }
    }

    /// Weight of a track Replay counted `plays` times: a play is a listen,
    /// up to about the weight of a star and a half.
    static func seedWeight(plays: Int) -> Double { min(Double(max(plays, 0)), 10) * 0.45 }

    /// The first time the option is on, the profile starts from what the app
    /// already knows: the starred tracks and Replay's most played. Not again,
    /// not even after a reset. Whether it ran.
    @discardableResult
    func seedIfNeeded(liked: [Song], played: [(song: Song, plays: Int)],
                      genres: (String) -> [String] = { ArtistFacts.shared.genres(for: $0) },
                      now: Date = Date()) -> Bool {
        if snapshot().seeded == true { return false }
        let t = now.timeIntervalSince1970
        let likedGenres = liked.prefix(300).map { ($0, genres($0.artist)) }
        let playedGenres = played.prefix(200).map { ($0.song, $0.plays, genres($0.song.artist)) }
        lock.lock()
        guard state.seeded != true else { lock.unlock(); return false }
        for (song, names) in likedGenres {
            apply(TasteSignal.liked.weight, song: song, genres: names, context: nil, at: t)
        }
        for (song, plays, names) in playedGenres where plays > 0 {
            apply(Self.seedWeight(plays: plays), song: song, genres: names, context: nil, at: t)
        }
        state.seeded = true
        trim(now: t)
        lock.unlock()
        scheduleWrite()
        return true
    }

    /// The station YouTube Music offered, in the listener's order, with the
    /// tracks they turned down taken out; why each one is there is kept.
    func rerank(_ candidates: [Song], _ request: TasteRequest, now: Date = Date()) -> [Song] {
        guard !candidates.isEmpty else { return candidates }
        let ranked = TasteRanker(state: snapshot(), now: now.timeIntervalSince1970, context: request.context,
                                 discovery: TasteSettings.discovery, avoidArtists: request.avoidArtists,
                                 seedTitle: request.seedTitle,
                                 genres: { ArtistFacts.shared.genres(for: $0) }, recent: request.recent)
            .rank(candidates)
        let seeds = request.seedArtist.map { QueueBuilder.artistSet($0).sorted() } ?? []
        let t = now.timeIntervalSince1970
        lock.lock()
        if reasons.count > 2_000 { reasons = [:] }
        if stationSeeds.count > 2_000 { stationSeeds = [:] }
        for item in ranked { reasons[item.song.videoId] = item.reason }
        // Near the front of the station: offered. Once a half-day at most.
        var offered = state.offered ?? [:]
        for item in ranked.prefix(10) where state.lastPlayed[item.song.videoId] == nil {
            let last = offered[item.song.videoId]?.at ?? 0
            if t - last > TasteDecay.day / 2 { offered[item.song.videoId, default: Affinity()].add(1, at: t, halfLife: TasteDecay.offered) }
        }
        if offered.count > Self.maxSongs { offered = offered.filter { $0.value.value(at: t, halfLife: TasteDecay.offered) > 0.5 } }
        state.offered = offered
        if !seeds.isEmpty {
            // YouTube put them in one station: neighbours, a little.
            for item in ranked.prefix(25) {
                stationSeeds[item.song.videoId] = seeds
                link(seeds, Self.artistKeys(item.song), 0.08, at: t)
            }
            trim(now: t)
        }
        lock.unlock()
        scheduleWrite()
        return ranked.map(\.song)
    }

    /// "2026-W49": the ISO week a date falls in.
    static func weekKey(_ date: Date) -> String {
        let calendar = Calendar(identifier: .iso8601)
        let parts = calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: date)
        return String(format: "%04d-W%02d", parts.yearForWeekOfYear ?? 0, parts.weekOfYear ?? 0)
    }

    /// The last `count` weeks, oldest first, this one last (empty weeks too).
    func weeklyStats(_ count: Int = 8, now: Date = Date()) -> [(week: String, stat: WeekStat)] {
        let weeks = snapshot().weekly ?? [:]
        return (0..<count).reversed().map { back in
            let date = now.addingTimeInterval(-Double(back) * 7 * TasteDecay.day)
            let key = Self.weekKey(date)
            return (key, weeks[key] ?? WeekStat())
        }
    }

    func noteReason(_ reason: String, for videoId: String) {
        lock.lock()
        reasons[videoId] = reason
        lock.unlock()
    }

    /// Why the station offered this track, if it did.
    func reason(for videoId: String) -> String? {
        lock.lock(); defer { lock.unlock() }
        return reasons[videoId]
    }

    /// The artists the profile leans on most, strongest first, for "Pourquoi ce titre ?".
    func topArtists(_ count: Int, now: Date = Date()) -> [(key: String, value: Double)] {
        let t = now.timeIntervalSince1970
        return snapshot().artists
            .map { (key: $0.key, value: $0.value.value(at: t, halfLife: TasteDecay.artist)) }
            .filter { $0.value > 0.5 }
            .sorted { $0.value > $1.value }
            .prefix(count)
            .map { $0 }
    }

    func block(_ song: Song) {
        lock.lock()
        let names = song.artist
        for key in Self.artistKeys(song) { state.blockedArtists[key] = names }
        lock.unlock()
        scheduleWrite()
    }

    func unblock(_ key: String) {
        lock.lock()
        state.blockedArtists[key] = nil
        lock.unlock()
        scheduleWrite()
    }

    /// "Réinitialiser le profil": everything learned goes, the blocked artists with it.
    func reset() {
        lock.lock()
        // From zero, as the dialog says: not started again from the stars.
        state = TasteState(seeded: true)
        reasons = [:]
        lock.unlock()
        scheduleWrite()
    }

    private func trim(now: Double) {
        func keep(_ map: inout [String: Affinity], _ limit: Int, _ halfLife: Double) {
            guard map.count > limit + limit / 10 else { return }
            let kept = map.sorted { abs($0.value.value(at: now, halfLife: halfLife)) > abs($1.value.value(at: now, halfLife: halfLife)) }
                .prefix(limit)
            map = Dictionary(uniqueKeysWithValues: kept.map { ($0.key, $0.value) })
        }
        keep(&state.songs, Self.maxSongs, TasteDecay.song)
        keep(&state.artists, Self.maxArtists, TasteDecay.artist)
        keep(&state.albums, Self.maxArtists, TasteDecay.album)
        keep(&state.genres, 300, TasteDecay.genre)
        keep(&state.contextArtists, Self.maxContext, TasteDecay.context)
        if var links = state.links {
            keep(&links, Self.maxLinks, TasteDecay.link)
            state.links = links
        }
        if state.lastPlayed.count > Self.maxSongs + Self.maxSongs / 10 {
            let kept = state.lastPlayed.sorted { $0.value > $1.value }.prefix(Self.maxSongs)
            state.lastPlayed = Dictionary(uniqueKeysWithValues: kept.map { ($0.key, $0.value) })
        }
    }

    /// Written a moment later, once, however many signals came in meanwhile.
    private func scheduleWrite() {
        guard let file else { return }
        lock.lock()
        let already = writeScheduled
        writeScheduled = true
        lock.unlock()
        if already { return }
        writer.asyncAfter(deadline: .now() + 2) { [self] in
            lock.lock()
            let copy = state
            writeScheduled = false
            lock.unlock()
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let data = try? JSONEncoder().encode(copy) { try? data.write(to: file, options: .atomic) }
        }
    }
}

/// The station, re-ranked for the listener.
struct TasteRanker {
    let state: TasteState
    let now: Double
    let context: ListeningContext?
    /// 0 sticks to what is known, 1 leans on what has never been heard.
    let discovery: Double
    /// Artists the listener has just been skipping: the session's mood moved away from them.
    var avoidArtists: Set<String> = []
    /// The track the station grew from, for "Pourquoi ce titre ?".
    var seedTitle: String? = nil
    var genres: (String) -> [String] = { _ in [] }
    /// The tracks just before the batch, oldest first: the batch does not
    /// open on their artist.
    var recent: [Song] = []
    /// Where the exploration's dice come from (fixed in the tests).
    var random: () -> Double = { Double.random(in: 0..<1) }

    /// The start of every discovery's reason, how its outcome is told apart.
    static let discoveryReason = "Découverte"

    /// How often a slot goes to an artist never heard (epsilon-greedy): the
    /// slider sets it, and a draw from how the discoveries fared moves it,
    /// up when they are liked, down when they are skipped (Thompson).
    var exploreRate: Double {
        let stat = state.exploration ?? BetaStat()
        let luck = min(max(stat.sample(random) / 0.5, 0.3), 1.6)
        return min(max(discovery * 0.5 * luck, 0), 0.6)
    }

    /// How alike two artists are from the listening: the cosine of their
    /// co-occurrence rows, each counting itself, so being heard together
    /// and being heard with the same others both bring them close.
    func likeness(_ a: String, _ b: String) -> Double {
        guard a != b, let rows = state.cooc, let ra = rows[a], let rb = rows[b] else { return a == b ? 1 : 0 }
        let selfA = ra.values.max() ?? 1, selfB = rb.values.max() ?? 1
        var dot = (ra[b] ?? 0) * selfB + (rb[a] ?? 0) * selfA
        for (key, v) in ra where key != b { if let w = rb[key], key != a { dot += v * w } }
        let na = (ra.values.reduce(0) { $0 + $1 * $1 } + selfA * selfA).squareRoot()
        let nb = (rb.values.reduce(0) { $0 + $1 * $1 } + selfB * selfB).squareRoot()
        return na > 0 && nb > 0 ? dot / (na * nb) : 0
    }

    /// Neighbours by either road: named together (links) or heard together (likeness).
    func relatedness(_ a: String, _ b: String) -> Double {
        let link = state.links?[TasteProfile.linkKey(a, b)]?.value(at: now, halfLife: TasteDecay.link) ?? 0
        return max(soft(max(link, 0), 1), likeness(a, b))
    }

    /// A track heard this recently is held back (unless it is a favourite).
    static let recentWindow: Double = 3 * TasteDecay.day
    /// Below this a track is not offered again.
    static let rejectedBelow: Double = -3
    /// What following the last track's artist costs: more than any score gap
    /// but a real one, so it only happens when every track left is theirs.
    static let backToBack: Double = 6

    struct Scored {
        var song: Song
        var score: Double
        var reason: String
    }

    func soft(_ value: Double, _ scale: Double) -> Double { tanh(value / scale) }

    /// An artist picked in "Artistes que vous aimez" counts as one loved, for good.
    static let chosenAffinity: Double = 4

    /// The artists the listener loves most, with how much: chosen ones and the strongest learned.
    var lovedArtists: [(key: String, value: Double)] {
        var out: [String: Double] = [:]
        for key in (state.chosenArtists ?? [:]).keys { out[key] = Self.chosenAffinity }
        for (key, a) in state.artists {
            let v = a.value(at: now, halfLife: TasteDecay.artist)
            if v > 1 { out[key] = max(out[key] ?? 0, v) }
        }
        return out.sorted { $0.value > $1.value }.prefix(40).map { (key: $0.key, value: $0.value) }
    }

    /// How close an artist sits to the ones the listener loves (the links), and the closest one.
    func neighbourTerm(_ song: Song, loved: [(key: String, value: Double)]) -> (Double, String?) {
        guard !(state.links ?? [:]).isEmpty || !(state.cooc ?? [:]).isEmpty else { return (0, nil) }
        let keys = TasteProfile.artistKeys(song)
        var total = 0.0, best: (Double, String)? = nil
        for (lovedKey, love) in loved where !keys.contains(lovedKey) {
            for key in keys {
                let r = relatedness(lovedKey, key)
                guard r > 0.05 else { continue }
                let part = r * soft(love, 4)
                total += part
                if best == nil || part > best!.0 { best = (part, lovedKey) }
            }
        }
        // Named as it was picked, or from the key.
        return (total, best.map { state.chosenArtists?[$0.1]?.name ?? $0.1.capitalized })
    }

    private func artistTerms(_ song: Song) -> (affinity: Double, context: Double, known: Bool, name: String) {
        var best = -Double.infinity, bestContext = 0.0, known = false
        for key in TasteProfile.artistKeys(song) {
            if state.chosenArtists?[key] != nil {
                known = true
                best = max(best, Self.chosenAffinity)
            }
            if let a = state.artists[key] {
                known = known || a.count > 0
                best = max(best, a.value(at: now, halfLife: TasteDecay.artist) + (state.chosenArtists?[key] != nil ? Self.chosenAffinity : 0))
            }
            if let context, let c = state.contextArtists["\(context.key)#\(key)"] {
                bestContext = max(bestContext, c.value(at: now, halfLife: TasteDecay.context))
            }
        }
        return (best == -.infinity ? 0 : best, bestContext, known, song.artist)
    }

    private func genreTerm(_ song: Song) -> (Double, String?) {
        let names = genres(song.artist)
        var total = 0.0, top: (Double, String)? = nil
        for name in names {
            let v = state.genres[name.lowercased()]?.value(at: now, halfLife: TasteDecay.genre) ?? 0
            total += v
            if top == nil || v > top!.0 { top = (v, name) }
        }
        return (names.isEmpty ? 0 : total / Double(names.count), top?.1)
    }

    /// Whether a track is kept out of the station altogether.
    func isFiltered(_ song: Song) -> Bool {
        if TasteProfile.artistKeys(song).contains(where: { state.blockedArtists[$0] != nil }) { return true }
        let songValue = state.songs[song.videoId]?.value(at: now, halfLife: TasteDecay.song) ?? 0
        return songValue <= Self.rejectedBelow
    }

    /// One track's score at `position` of `count` in YouTube's own order.
    func score(_ song: Song, position: Int, count: Int) -> Scored {
        score(song, position: position, count: count, loved: lovedArtists)
    }

    private func score(_ song: Song, position: Int, count: Int, loved: [(key: String, value: Double)]) -> Scored {
        // YouTube's order is how close the track is to the seed: it stays the backbone.
        let prior = count > 1 ? 1 - Double(position) / Double(count - 1) : 1
        let songValue = state.songs[song.videoId]?.value(at: now, halfLife: TasteDecay.song) ?? 0
        let artist = artistTerms(song)
        let albumValue = TasteProfile.albumKey(song).flatMap { state.albums[$0] }?.value(at: now, halfLife: TasteDecay.album) ?? 0
        let (genreValue, genreName) = genreTerm(song)

        let songTerm = soft(songValue, 3) * 1.6
        let artistTerm = soft(artist.affinity, 4) * 1.4
        let albumTerm = soft(albumValue, 4) * 0.5
        let contextTerm = soft(artist.context, 3) * 1.0
        let genreTerm = soft(genreValue, 5) * 0.6
        let (neighbourValue, neighbourOf) = self.neighbourTerm(song, loved: loved)
        let nearTerm = soft(neighbourValue, 1.5) * 0.9
        let familiar = songTerm + artistTerm + albumTerm + contextTerm + genreTerm + nearTerm
        let liked = max(familiar, 0), disliked = min(familiar, 0)
        let novelty: Double = artist.known ? (state.songs[song.videoId] == nil ? 0.3 : 0) : 1
        // Something new from an artist the listener loves: a track never
        // heard, off an album never heard (a new release, most of the time).
        let albumHeard = TasteProfile.albumKey(song).map { state.albums[$0] != nil } ?? false
        let fresh = artist.affinity > 1.5 && state.songs[song.videoId] == nil && !albumHeard
        let freshTerm = fresh ? 0.45 * (1 - discovery * 0.3) : 0
        // Put near the front time and again and never played: it is not drawing them.
        let offeredCount = state.offered?[song.videoId]?.value(at: now, halfLife: TasteDecay.offered) ?? 0
        let ignoredTerm = songValue == 0 && offeredCount >= 3 ? -0.2 * min(offeredCount - 2, 4) : 0

        var total = prior + disliked * 1.5 + freshTerm + ignoredTerm
            + (1 - discovery) * liked * 1.5
            + discovery * (novelty * 1.3 + liked * 0.3)
        if TasteProfile.artistKeys(song).contains(where: avoidArtists.contains) { total -= 1.5 }
        // The moment: calmer late at night, livelier on the road.
        let mood = context.map(MomentMood.of) ?? .neutral
        let moodTerm = mood.fit(MomentMood.energy(title: song.title, genres: genres(song.artist))) * 0.4
        total += moodTerm
        // Picked by hand: room for them whatever YouTube's order, less toward discovery.
        if TasteProfile.artistKeys(song).contains(where: { state.chosenArtists?[$0] != nil }) {
            total += 0.5 * (1 - discovery * 0.5)
        }
        if let heard = state.lastPlayed[song.videoId], songValue < 3 {
            let ago = now - heard
            if ago < TasteDecay.day { total -= 2 } else if ago < Self.recentWindow { total -= 1 }
        }

        let reason: String
        if songTerm > 0.8 {
            reason = "Vous écoutez souvent ce titre"
        } else if contextTerm > 0.35, let context {
            reason = "Vous écoutez souvent \(artist.name) \(context.label)"
        } else if fresh {
            reason = "Du nouveau de \(artist.name), que vous aimez"
        } else if artistTerm > 0.5 {
            reason = "Vous aimez \(artist.name)"
        } else if moodTerm > 0.2 {
            reason = mood.reason
        } else if nearTerm > 0.25, let neighbourOf {
            reason = "Proche de \(neighbourOf), que vous aimez"
        } else if genreTerm > 0.25, let genreName {
            reason = "Proche de ce que vous écoutez : \(genreName)"
        } else if !artist.known && discovery >= 0.4 {
            reason = "\(Self.discoveryReason) : un artiste que vous n'avez pas encore écouté"
        } else if let seedTitle {
            reason = "Dans la radio de « \(seedTitle) »"
        } else {
            reason = "Suggéré par la radio YouTube Music"
        }
        return Scored(song: song, score: total, reason: reason)
    }

    /// Below this a track is not a favourite.
    static let favouriteFloor: Double = 2

    /// The listener's favourites from `pool` that sit well next to `station`:
    /// by an artist the station plays, or of a genre it plays, or by an artist
    /// they listen to at this moment. Never one heard in the last three days,
    /// already queued, turned down or set aside this session. Best first.
    func favourites(_ pool: [Song], near station: [Song], excluding: [Song]) -> [Song] {
        let stationArtists = Set(station.flatMap(TasteProfile.artistKeys))
        let stationGenres = Set(station.flatMap { genres($0.artist).map { $0.lowercased() } })
        var seen = Set<String>()
        var scored: [(Song, Double)] = []
        for song in pool where seen.insert(song.videoId).inserted {
            guard !isFiltered(song), !excluding.contains(where: { QueueBuilder.isSameRecording($0, song) }) else { continue }
            if let heard = state.lastPlayed[song.videoId], now - heard < Self.recentWindow { continue }
            let keys = TasteProfile.artistKeys(song)
            if keys.contains(where: avoidArtists.contains) { continue }
            let value = state.songs[song.videoId]?.value(at: now, halfLife: TasteDecay.song) ?? 0
            guard value >= Self.favouriteFloor else { continue }
            var fit = 0.0
            if keys.contains(where: stationArtists.contains) { fit += 2 }
            if !stationGenres.isDisjoint(with: genres(song.artist).map { $0.lowercased() }) { fit += 1 }
            if let links = state.links, keys.contains(where: { key in
                stationArtists.contains { (links[TasteProfile.linkKey($0, key)]?.value(at: now, halfLife: TasteDecay.link) ?? 0) > 0.5 }
            }) { fit += 1 }
            if let context {
                let moment = keys.compactMap { state.contextArtists["\(context.key)#\($0)"]?.value(at: now, halfLife: TasteDecay.context) }.max() ?? 0
                if moment > 1 { fit += 1 }
            }
            guard fit > 0 else { continue }
            scored.append((song, fit * 2 + soft(value, 4)))
        }
        return scored.sorted { $0.1 > $1.1 }.map(\.0)
    }

    /// How many station tracks between two favourites: more the more familiar
    /// the slider, none near the discovery end.
    static func favouriteInterval(discovery: Double) -> Int? {
        discovery >= 0.9 ? nil : 4 + Int((discovery * 8).rounded())
    }

    /// The station in the listener's order: rejected tracks out, then a greedy
    /// pick that spreads the artists and keeps genres flowing from one to the next.
    func rank(_ candidates: [Song]) -> [Scored] {
        var genreCache: [String: Set<String>] = [:]
        for song in candidates where genreCache[song.artist] == nil {
            genreCache[song.artist] = Set(genres(song.artist).map { $0.lowercased() })
        }
        let loved = lovedArtists
        var pool = candidates.enumerated()
            .filter { !isFiltered($0.element) }
            .map { score($0.element, position: $0.offset, count: candidates.count, loved: loved) }
        var lastArtists: [String] = recent.last.map(TasteProfile.artistKeys) ?? []
        var beforeLast: [String] = recent.count > 1 ? TasteProfile.artistKeys(recent[recent.count - 2]) : []
        var picked: [Scored] = []
        var perArtist: [String: Int] = [:]
        var lastGenres: Set<String> = []
        let epsilon = exploreRate
        let unknown: (Scored) -> Bool = { item in
            !TasteProfile.artistKeys(item.song).contains { key in
                state.artists[key] != nil || state.chosenArtists?[key] != nil
            }
        }
        while !pool.isEmpty {
            var bestIndex = 0, bestValue = -Double.infinity
            // Now and then the slot goes to a discovery, the best one there is.
            let exploring = random() < epsilon && pool.contains(where: unknown)
            for (i, item) in pool.enumerated() {
                if exploring && !unknown(item) { continue }
                var value = item.score
                let keys = TasteProfile.artistKeys(item.song)
                let repeats = keys.map { perArtist[$0] ?? 0 }.max() ?? 0
                value -= 0.6 * Double(repeats)
                // Never the same artist twice in a row while another will do,
                // and rarely one track apart.
                if keys.contains(where: lastArtists.contains) { value -= Self.backToBack }
                if keys.contains(where: beforeLast.contains) { value -= 0.8 }
                if !lastGenres.isEmpty, !lastGenres.isDisjoint(with: genreCache[item.song.artist] ?? []) {
                    value += 0.3
                } else if let links = state.links, !lastArtists.isEmpty,
                          lastArtists.contains(where: { last in
                              keys.contains { (links[TasteProfile.linkKey(last, $0)]?.value(at: now, halfLife: TasteDecay.link) ?? 0) > 0.5 }
                          }) {
                    // No genres to go by: an artist heard as a neighbour of the last one flows as well.
                    value += 0.3
                }
                if value > bestValue { bestValue = value; bestIndex = i }
            }
            var chosen = pool.remove(at: bestIndex)
            if exploring { chosen.reason = "\(Self.discoveryReason) : un artiste que vous n'avez pas encore écouté" }
            for key in TasteProfile.artistKeys(chosen.song) { perArtist[key, default: 0] += 1 }
            lastGenres = genreCache[chosen.song.artist] ?? []
            beforeLast = lastArtists
            lastArtists = TasteProfile.artistKeys(chosen.song)
            picked.append(chosen)
        }
        return picked
    }
}
