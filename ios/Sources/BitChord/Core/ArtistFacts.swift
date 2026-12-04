import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// What the Replay knows about an artist beyond their name (ArtistFacts.kt):
/// their picture and page, off a YouTube Music artist search, and what kind
/// of music they make, off Last.fm's `artist.getTopTags` when "Déterminer
/// les genres" is on. Only the artist's name is sent. Each artist is asked
/// once and kept on this device; a miss is asked again after two weeks.
final class ArtistFacts: @unchecked Sendable {
    static let shared = ArtistFacts(file: ArtistFacts.defaultFile)

    /// "Déterminer les genres" (replayGenres).
    static let genresKey = "replay.genres"

    static let maxNameLength = 120
    static let maxGenresPerArtist = 2
    static let maxArtists = 4_000
    static let retryInterval: TimeInterval = 14 * 24 * 3600
    static let spacingNanos: UInt64 = 1_500_000_000

    struct Stored: Codable, Equatable {
        var key: String
        var genres: [String] = []
        var genresAt: Double = 0
        var image: String?
        var browseId: String?
        var cardAt: Double = 0
    }

    private struct State {
        var known: [String: Stored] = [:]
        var queued: Set<String> = []
        var pending: [String] = []
        var working = false
        var loaded = false
        var dirty = false
    }

    let file: URL
    private let state = Locked(State())
    /// Told when an answer lands, so an open Replay draws it.
    var onChange: (@Sendable () -> Void)?
    /// Set by the app at launch: until then nothing is asked (tools and
    /// tests read the stats without reaching the network).
    var lookupsEnabled = false

    init(file: URL) {
        self.file = file
    }

    static var defaultFile: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return base.appendingPathComponent("artist_facts.json")
    }

    static var lastfmKey: String? {
        let key = UserDefaults.standard.string(forKey: ScrobblePrefs.lastfmApiKey)?.trimmingCharacters(in: .whitespaces)
        return key?.isEmpty == false ? key : nil
    }

    /// Whether a genre chart can be drawn: the setting on, and a Last.fm key to ask with.
    static var genresAvailable: Bool {
        UserDefaults.standard.bool(forKey: genresKey) && lastfmKey != nil
    }

    static func key(_ artist: String) -> String {
        artist.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    // MARK: Reading (never the network)

    func genres(for artist: String) -> [String] {
        guard Self.genresAvailable else { return [] }
        loadIfNeeded()
        return state.withLock { $0.known[Self.key(artist)]?.genres ?? [] }
    }

    func image(for artist: String) -> URL? {
        loadIfNeeded()
        return state.withLock { $0.known[Self.key(artist)]?.image }.flatMap(URL.init(string:))
    }

    func browseId(for artist: String) -> String? {
        loadIfNeeded()
        return state.withLock { $0.known[Self.key(artist)]?.browseId }
    }

    // MARK: Asking

    /// An artist was played, or shown without a picture: looked up if anything is missing.
    func noticed(_ artist: String, now: Date = Date()) {
        let key = Self.key(artist)
        guard lookupsEnabled, !key.isEmpty, key.count <= Self.maxNameLength else { return }
        loadIfNeeded()
        let genresWanted = Self.genresAvailable
        let start = state.withLock { state -> Bool in
            if let entry = state.known[key], !Self.wants(entry, genres: genresWanted, now: now) { return false }
            guard state.queued.insert(key).inserted else { return false }
            state.pending.append(artist.trimmingCharacters(in: .whitespacesAndNewlines))
            guard !state.working else { return false }
            state.working = true
            return true
        }
        if start { Task.detached(priority: .background) { [self] in await self.work() } }
    }

    static func wants(_ entry: Stored, genres: Bool, now: Date) -> Bool {
        let age = now.timeIntervalSince1970
        let card = entry.browseId == nil && age - entry.cardAt > retryInterval
        let tags = genres && entry.genres.isEmpty && age - entry.genresAt > retryInterval
        return card || tags
    }

    /// One artist at a time, spaced out: background enrichment never gets in
    /// the way of a stream.
    private func work() async {
        while true {
            let next = state.withLock { state -> String? in
                guard !state.pending.isEmpty else {
                    state.working = false
                    return nil
                }
                return state.pending.removeFirst()
            }
            guard let name = next else { break }
            let key = Self.key(name)
            let existing = state.withLock { $0.known[key] }
            if existing?.browseId == nil { await fetchCard(name) }
            if Self.genresAvailable, existing?.genres.isEmpty != false, let apiKey = Self.lastfmKey {
                await fetchGenres(name, apiKey: apiKey)
            }
            save()
            onChange?()
            try? await Task.sleep(nanoseconds: Self.spacingNanos)
        }
    }

    /// The picture and page, only when the top artist hit is this name:
    /// a stranger's photograph is worse than the sleeve.
    private func fetchCard(_ name: String) async {
        let page = try? await InnerTube.shared.searchPage(name, filter: .artists)
        let hit = page?.rows.lazy.compactMap { row -> BrowseItem? in
            if case .browse(let item) = row, item.browseId.hasPrefix("UC") { return item }
            return nil
        }.first
        let same = hit.map { $0.title.compare(name, options: [.caseInsensitive]) == .orderedSame } ?? false
        let key = Self.key(name)
        state.withLock { state in
            var entry = state.known[key] ?? Stored(key: key)
            if same, let hit {
                entry.image = hit.thumbnailURL?.absoluteString ?? entry.image
                entry.browseId = hit.browseId
            }
            entry.cardAt = Date().timeIntervalSince1970
            state.known[key] = entry
            state.dirty = true
        }
    }

    private func fetchGenres(_ name: String, apiKey: String) async {
        var components = URLComponents(string: "https://ws.audioscrobbler.com/2.0/")!
        components.queryItems = [
            URLQueryItem(name: "method", value: "artist.gettoptags"),
            URLQueryItem(name: "artist", value: name),
            URLQueryItem(name: "api_key", value: apiKey),
            URLQueryItem(name: "autocorrect", value: "1"),
            URLQueryItem(name: "format", value: "json"),
        ]
        guard let url = components.url else { return }
        var request = URLRequest(url: url)
        request.setValue("BitChord-iOS", forHTTPHeaderField: "User-Agent")
        let answer = try? await URLSession.shared.data(for: request)
        guard let answer, let http = answer.1 as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { return }
        let genres = Self.genres(fromTopTags: answer.0)
        let key = Self.key(name)
        state.withLock { state in
            var entry = state.known[key] ?? Stored(key: key)
            entry.genres = genres
            entry.genresAt = Date().timeIntervalSince1970
            state.known[key] = entry
            state.dirty = true
        }
    }

    /// The first two tags that are genres, in Last.fm's order.
    static func genres(fromTopTags data: Data) -> [String] {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? JSON,
              let tags = root.o("toptags")?["tag"] as? [Any] else { return [] }
        var out: [String] = []
        for case let tag as JSON in tags {
            guard let name = tag.s("name"), let genre = canonical(name), !out.contains(genre) else { continue }
            out.append(genre)
            if out.count == maxGenresPerArtist { break }
        }
        return out
    }

    // MARK: Persistence

    private struct File: Codable {
        var version = 2
        var artists: [Stored] = []
    }

    private func loadIfNeeded() {
        let needed = state.withLock { state -> Bool in
            guard !state.loaded else { return false }
            state.loaded = true
            return true
        }
        guard needed, let data = try? Data(contentsOf: file),
              let stored = try? JSONDecoder().decode(File.self, from: data) else { return }
        state.withLock { state in
            for artist in stored.artists where state.known[artist.key] == nil { state.known[artist.key] = artist }
        }
    }

    private func save() {
        let snapshot = state.withLock { state -> [Stored]? in
            guard state.dirty else { return nil }
            state.dirty = false
            return Array(state.known.values)
        }
        guard let snapshot else { return }
        let kept = snapshot.sorted { max($0.cardAt, $0.genresAt) > max($1.cardAt, $1.genresAt) }.prefix(Self.maxArtists)
        guard let data = try? JSONEncoder().encode(File(artists: Array(kept))) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
    }

    // MARK: The vocabulary

    /// A tag as a genre, or nil: Last.fm tags are folksonomy ("seen live",
    /// "awesome"), so only a fixed list of real genres is taken.
    static func canonical(_ tag: String) -> String? {
        var cleaned = tag.trimmingCharacters(in: .whitespaces).lowercased()
            .replacingOccurrences(of: "-", with: " ")
            .replacingOccurrences(of: "&", with: "and")
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789 ")
        cleaned = String(cleaned.unicodeScalars.filter { allowed.contains($0) }.map(Character.init))
        cleaned = cleaned.split(separator: " ").joined(separator: " ")
        guard !cleaned.isEmpty else { return nil }
        if let genre = vocabulary[cleaned] { return genre }
        return aliases[cleaned].flatMap { vocabulary[$0] }
    }

    static let spellings: [String: String] = [
        "randb": "R&B", "edm": "EDM", "lo fi": "Lo-Fi", "hip hop": "Hip-Hop", "k pop": "K-Pop",
        "j pop": "J-Pop", "j rock": "J-Rock", "c pop": "C-Pop", "drum and bass": "Drum & Bass",
        "singer songwriter": "Singer-Songwriter", "post punk": "Post-Punk", "post rock": "Post-Rock",
        "bossa nova": "Bossa Nova",
    ]

    static let vocabulary: [String: String] = {
        let names = [
            "pop", "rock", "hip hop", "rap", "randb", "soul", "funk", "jazz", "blues",
            "country", "folk", "indie", "indie pop", "indie rock", "alternative",
            "alternative rock", "metal", "heavy metal", "punk", "punk rock", "hardcore",
            "electronic", "house", "deep house", "techno", "trance", "dubstep",
            "drum and bass", "edm", "ambient", "lo fi", "synthpop", "disco",
            "classical", "opera", "soundtrack", "instrumental", "acoustic",
            "reggae", "reggaeton", "dancehall", "ska", "latin", "salsa", "bossa nova",
            "afrobeats", "afrobeat", "k pop", "j pop", "j rock", "c pop",
            "bollywood", "punjabi", "desi", "bhangra", "hindi", "sufi", "ghazal",
            "singer songwriter", "emo", "grunge", "shoegaze", "psychedelic",
            "progressive rock", "hard rock", "garage rock", "post punk", "new wave",
            "gospel", "christian", "world", "experimental", "trap", "drill", "grime",
            "phonk", "hyperpop", "chillout", "downtempo", "jungle", "garage",
            "bluegrass", "americana", "swing", "big band", "motown", "britpop",
            "dream pop", "art pop", "noise", "industrial", "gothic", "doom metal",
            "black metal", "death metal", "thrash metal", "metalcore", "post rock",
            "math rock", "jam band", "surf rock", "rockabilly", "boom bap",
            "cloud rap", "conscious hip hop", "west coast rap", "east coast rap",
        ]
        var out: [String: String] = [:]
        for name in names {
            out[name] = spellings[name] ?? name.split(separator: " ").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
        }
        return out
    }()

    static let aliases: [String: String] = [
        "rnb": "randb", "r and b": "randb", "rhythm and blues": "randb", "contemporary randb": "randb",
        "hiphop": "hip hop", "hip hop rap": "hip hop", "lofi": "lo fi", "lo fi hip hop": "lo fi",
        "chillhop": "lo fi", "kpop": "k pop", "jpop": "j pop", "jrock": "j rock", "cpop": "c pop",
        "korean": "k pop", "dnb": "drum and bass", "drum n bass": "drum and bass",
        "drumandbass": "drum and bass", "electronica": "electronic", "electro": "electronic",
        "dance": "electronic", "electropop": "synthpop", "synth pop": "synthpop",
        "indierock": "indie rock", "indiepop": "indie pop", "alt rock": "alternative rock",
        "altrock": "alternative rock", "singersongwriter": "singer songwriter", "female vocalists": "pop",
        "hindi pop": "bollywood", "indian": "desi", "filmi": "bollywood", "afro beats": "afrobeats",
        "afropop": "afrobeats", "amapiano": "afrobeats", "regueton": "reggaeton", "latin pop": "latin",
        "trip hop": "downtempo", "nu metal": "metal", "classic rock": "rock", "soft rock": "rock",
        "pop rock": "rock", "pop punk": "punk", "hardcore punk": "hardcore", "orchestral": "classical",
        "film score": "soundtrack", "score": "soundtrack", "ost": "soundtrack", "chill": "chillout",
        "chillwave": "chillout", "worship": "christian", "rap rock": "rap", "gangsta rap": "rap",
        "underground hip hop": "hip hop",
    ]
}
