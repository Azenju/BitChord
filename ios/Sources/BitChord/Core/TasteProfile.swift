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

    var isEmpty: Bool { songs.isEmpty && artists.isEmpty && blockedArtists.isEmpty }
}

enum TasteDecay {
    static let day: Double = 24 * 3600
    static let song = 60 * day
    static let artist = 45 * day
    static let album = 45 * day
    static let genre = 60 * day
    static let context = 30 * day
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

    private let lock = NSLock()
    private var state = TasteState()
    private let file: URL?
    private let writer = DispatchQueue(label: "bitchord.taste", qos: .utility)
    private var writeScheduled = false
    /// Why each track the station offered is there, for "Pourquoi ce titre ?".
    private var reasons: [String: String] = [:]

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
        let w = signal.weight
        lock.lock()
        state.songs[song.videoId, default: Affinity()].add(w, at: t, halfLife: TasteDecay.song)
        let artists = Self.artistKeys(song)
        for artist in artists {
            state.artists[artist, default: Affinity()].add(w * 0.6, at: t, halfLife: TasteDecay.artist)
            if let context, signal.isListening {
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
        if signal.isListening { state.lastPlayed[song.videoId] = t }
        trim(now: t)
        lock.unlock()
        scheduleWrite()
    }

    /// The station YouTube Music offered, in the listener's order, with the
    /// tracks they turned down taken out; why each one is there is kept.
    func rerank(_ candidates: [Song], _ request: TasteRequest, now: Date = Date()) -> [Song] {
        guard !candidates.isEmpty else { return candidates }
        let ranked = TasteRanker(state: snapshot(), now: now.timeIntervalSince1970, context: request.context,
                                 discovery: TasteSettings.discovery, avoidArtists: request.avoidArtists,
                                 seedTitle: request.seedTitle,
                                 genres: { ArtistFacts.shared.genres(for: $0) })
            .rank(candidates)
        lock.lock()
        if reasons.count > 2_000 { reasons = [:] }
        for item in ranked { reasons[item.song.videoId] = item.reason }
        lock.unlock()
        return ranked.map(\.song)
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
        state = TasteState()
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

    /// A track heard this recently is held back (unless it is a favourite).
    static let recentWindow: Double = 3 * TasteDecay.day
    /// Below this a track is not offered again.
    static let rejectedBelow: Double = -3

    struct Scored {
        var song: Song
        var score: Double
        var reason: String
    }

    private func soft(_ value: Double, _ scale: Double) -> Double { tanh(value / scale) }

    private func artistTerms(_ song: Song) -> (affinity: Double, context: Double, known: Bool, name: String) {
        var best = -Double.infinity, bestContext = 0.0, known = false
        for key in TasteProfile.artistKeys(song) {
            if let a = state.artists[key] {
                known = known || a.count > 0
                best = max(best, a.value(at: now, halfLife: TasteDecay.artist))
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
        // YouTube's order is how close the track is to the seed: it stays the backbone.
        let prior = count > 1 ? 1 - Double(position) / Double(count - 1) : 1
        let songValue = state.songs[song.videoId]?.value(at: now, halfLife: TasteDecay.song) ?? 0
        let artist = artistTerms(song)
        let albumValue = TasteProfile.albumKey(song).flatMap { state.albums[$0] }?.value(at: now, halfLife: TasteDecay.album) ?? 0
        let (genreValue, genreName) = genreTerm(song)

        let songTerm = soft(songValue, 3) * 1.6
        let artistTerm = soft(artist.affinity, 4) * 1.4
        let albumTerm = soft(albumValue, 4) * 0.5
        let contextTerm = soft(artist.context, 3) * 0.8
        let genreTerm = soft(genreValue, 5) * 0.6
        let familiar = songTerm + artistTerm + albumTerm + contextTerm + genreTerm
        let liked = max(familiar, 0), disliked = min(familiar, 0)
        let novelty: Double = artist.known ? (state.songs[song.videoId] == nil ? 0.3 : 0) : 1

        var total = prior + disliked * 1.5
            + (1 - discovery) * liked * 1.5
            + discovery * (novelty * 1.3 + liked * 0.3)
        if TasteProfile.artistKeys(song).contains(where: avoidArtists.contains) { total -= 1.5 }
        if let heard = state.lastPlayed[song.videoId], songValue < 3 {
            let ago = now - heard
            if ago < TasteDecay.day { total -= 2 } else if ago < Self.recentWindow { total -= 1 }
        }

        let reason: String
        if songTerm > 0.8 {
            reason = "Vous écoutez souvent ce titre"
        } else if contextTerm > 0.35, let context {
            reason = "Vous écoutez souvent \(artist.name) \(context.label)"
        } else if artistTerm > 0.5 {
            reason = "Vous aimez \(artist.name)"
        } else if genreTerm > 0.25, let genreName {
            reason = "Proche de ce que vous écoutez : \(genreName)"
        } else if !artist.known && discovery >= 0.4 {
            reason = "Découverte : un artiste que vous n'avez pas encore écouté"
        } else if let seedTitle {
            reason = "Dans la radio de « \(seedTitle) »"
        } else {
            reason = "Suggéré par la radio YouTube Music"
        }
        return Scored(song: song, score: total, reason: reason)
    }

    /// The station in the listener's order: rejected tracks out, then a greedy
    /// pick that spreads the artists and keeps genres flowing from one to the next.
    func rank(_ candidates: [Song]) -> [Scored] {
        var genreCache: [String: Set<String>] = [:]
        for song in candidates where genreCache[song.artist] == nil {
            genreCache[song.artist] = Set(genres(song.artist).map { $0.lowercased() })
        }
        var pool = candidates.enumerated()
            .filter { !isFiltered($0.element) }
            .map { score($0.element, position: $0.offset, count: candidates.count) }
        var picked: [Scored] = []
        var perArtist: [String: Int] = [:]
        var lastGenres: Set<String> = []
        while !pool.isEmpty {
            var bestIndex = 0, bestValue = -Double.infinity
            for (i, item) in pool.enumerated() {
                var value = item.score
                let keys = TasteProfile.artistKeys(item.song)
                let repeats = keys.map { perArtist[$0] ?? 0 }.max() ?? 0
                value -= 0.6 * Double(repeats)
                if !lastGenres.isEmpty, !lastGenres.isDisjoint(with: genreCache[item.song.artist] ?? []) {
                    value += 0.3
                }
                if value > bestValue { bestValue = value; bestIndex = i }
            }
            let chosen = pool.remove(at: bestIndex)
            for key in TasteProfile.artistKeys(chosen.song) { perArtist[key, default: 0] += 1 }
            lastGenres = genreCache[chosen.song.artist] ?? []
            picked.append(chosen)
        }
        return picked
    }
}
