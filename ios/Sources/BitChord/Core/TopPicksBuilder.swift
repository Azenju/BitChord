import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// Home's "Top Picks for You", ported from the Android app's data/TopPicks.kt
// and model/TopPicks.kt: the row is built out of what the account already
// tells YouTube Music, and the queue behind a card is fetched only on a tap.

/// A YouTube Music watch queue to start: what `next` is asked for when a
/// station card is tapped. An artist's Mix and Shuffle carry a seed and params.
struct WatchTarget: Codable, Hashable {
    var playlistId: String
    var videoId: String? = nil
    var params: String? = nil
}

/// The cards of the row. Each kind has its own artwork and its own line above the title.
enum TopPickKind: String, Codable {
    /// The newest single or album from one of the listener's top artists. Opens the release.
    case latestRelease
    /// The account's own station: YouTube's My Supermix.
    case personalStation
    /// A mood station, chosen for the time of day.
    case mood
    /// An artist's Mix: the artist and the people their fans also play.
    case artistAndSimilar
    /// One artist on their own, their catalogue shuffled.
    case featuredArtist
    /// YouTube's New Release Mix.
    case newReleaseMix
    /// Music the listener hasn't played yet: YouTube's Discover Mix.
    case discoveryStation
}

/// Apple Music's moods: the first seven are its "Find Your Mood" stations, the
/// rest its activities. Each plays from one of YouTube Music's mood
/// categories, by id; `shelfWords` steer it to the shelves inside that fit.
enum TopPickMood: String, Codable, CaseIterable, Identifiable {
    // Find Your Mood
    case energy, relax, feelingBlue, feelGood, focus, heartbreak, love
    // Moods and Activities
    case afterHours, aloneTime, chill, commuting, eatingCooking, evening, fitness, gaming, home, morning,
         motivation, outdoors, party, sleep, social, sports, summertime, holiday, weekend, wellbeing, work

    var id: String { rawValue }

    static let categoryBrowseId = "FEmusic_moods_and_genres_category"

    private static let chillCategory = "ggMPOg1uX1JOQWZFeDByc2Jm"
    private static let commute = "ggMPOg1uX044Z2o5WERLckpU"
    private static let energize = "ggMPOg1uX2lRZUZiMnNrQnJW"
    private static let feelGoodCategory = "ggMPOg1uXzZQbDB5eThLRTQ3"
    private static let focusCategory = "ggMPOg1uX0NvNGNhWThMYWRh"
    private static let gamingCategory = "ggMPOg1uX3NmUVV4Vzl3WGQ0"
    private static let partyCategory = "ggMPOg1uX0pmQ0s2V0JRclZs"
    private static let romance = "ggMPOg1uX0FzQ2FhZWtUY211"
    private static let sad = "ggMPOg1uX0JLQ0gySWZKZVY1"
    private static let sleepCategory = "ggMPOg1uX1MxaFQ3Z0JMZkN4"
    private static let workout = "ggMPOg1uX09LWkhnTjRGRUJh"

    var params: String {
        switch self {
        case .energy, .motivation, .sports: return Self.energize
        case .relax, .afterHours, .aloneTime, .chill, .eatingCooking, .evening, .home, .wellbeing: return Self.chillCategory
        case .feelingBlue, .heartbreak: return Self.sad
        case .feelGood, .morning, .summertime, .holiday: return Self.feelGoodCategory
        case .focus, .work: return Self.focusCategory
        case .love: return Self.romance
        case .commuting: return Self.commute
        case .fitness, .outdoors: return Self.workout
        case .gaming: return Self.gamingCategory
        case .party, .social, .weekend: return Self.partyCategory
        case .sleep: return Self.sleepCategory
        }
    }

    var shelfWords: [String] {
        switch self {
        case .relax: return ["unwind", "peaceful", "relaxing", "laidback"]
        case .feelingBlue: return ["sad", "melanchol", "lonely"]
        case .heartbreak: return ["heartbreak", "breakup", "break-up", "broken", "heartache"]
        case .afterHours: return ["deep grooves", "electronic", "jazz", "r&b"]
        case .aloneTime: return ["mellow", "acoustic", "laidback"]
        case .chill: return ["chill", "chilled"]
        case .eatingCooking: return ["coffee", "soul", "jazz", "r&b"]
        case .evening: return ["unwind", "acoustic", "laidback", "jazz"]
        case .fitness: return ["gym", "cardio", "essentials"]
        case .home: return ["coffee shop", "chill pop", "laidback"]
        case .morning: return ["happy", "confident", "pop"]
        case .motivation: return ["motivation", "power", "beast"]
        case .outdoors: return ["outdoor", "running"]
        case .social: return ["party today", "chill party", "throwback"]
        case .sports: return ["beast", "power", "hip-hop"]
        case .summertime: return ["dance", "kicking back", "feel-good pop"]
        case .holiday: return ["throwback", "happy"]
        case .weekend: return ["party today", "dance"]
        case .wellbeing: return ["mindfulness", "meditation", "yoga"]
        case .work: return ["flow", "instrumental", "reading"]
        default: return []
        }
    }

    /// One of Apple's seven "Find Your Mood" stations, rather than an activity.
    var isCoreMood: Bool { Self.core.contains(self) }

    static let core: [TopPickMood] = [.energy, .relax, .feelingBlue, .feelGood, .focus, .heartbreak, .love]

    var title: String {
        switch self {
        case .energy: return "Énergie"
        case .relax: return "Détente"
        case .feelingBlue: return "Coup de blues"
        case .feelGood: return "Bonne humeur"
        case .focus: return "Concentration"
        case .heartbreak: return "Cœur brisé"
        case .love: return "Amour"
        case .afterHours: return "After Hours"
        case .aloneTime: return "Moment à soi"
        case .chill: return "Chill"
        case .commuting: return "Trajets"
        case .eatingCooking: return "Cuisine et repas"
        case .evening: return "Soirée"
        case .fitness: return "Fitness"
        case .gaming: return "Gaming"
        case .home: return "À la maison"
        case .morning: return "Matin"
        case .motivation: return "Motivation"
        case .outdoors: return "Plein air"
        case .party: return "Fête"
        case .sleep: return "Sommeil"
        case .social: return "Entre amis"
        case .sports: return "Sport"
        case .summertime: return "Sons de l'été"
        case .holiday: return "Fêtes de fin d'année"
        case .weekend: return "Week-end"
        case .wellbeing: return "Bien-être"
        case .work: return "Travail"
        }
    }

    var line: String {
        switch self {
        case .energy: return "Des titres survoltés pour rester en mouvement."
        case .relax: return "Des sons doux et apaisants pour ralentir."
        case .feelingBlue: return "Des chansons tristes, quand il en faut."
        case .feelGood: return "Des titres lumineux pour égayer la journée."
        case .focus: return "Une musique posée pour rester concentré."
        case .heartbreak: return "Des hymnes de rupture, une larme à la fois."
        case .love: return "Des chansons romantiques pour l'instant présent."
        case .afterHours: return "Des grooves nocturnes quand la ville s'endort."
        case .aloneTime: return "Des chansons douces pour un moment à soi."
        case .chill: return "Des sons tranquilles pour se poser."
        case .commuting: return "La bonne bande-son pour la route."
        case .eatingCooking: return "Une musique chaleureuse pour la cuisine et la table."
        case .evening: return "Des chansons douces pour finir la journée."
        case .fitness: return "Des titres percutants pour aller plus loin."
        case .gaming: return "Des bandes-son pour passer au niveau supérieur."
        case .home: return "Une écoute facile pour une journée à la maison."
        case .morning: return "Des chansons lumineuses pour bien commencer la journée."
        case .motivation: return "Des hymnes pour se lever et avancer."
        case .outdoors: return "De la musique pour l'air frais et les grands espaces."
        case .party: return "Des tubes pour faire durer la nuit."
        case .sleep: return "Des sons doux et calmes pour s'endormir."
        case .social: return "Des chansons que tout le monde connaît."
        case .sports: return "L'énergie des jours de match, du début à la fin."
        case .summertime: return "Des chansons ensoleillées pour les longues journées chaudes."
        case .holiday: return "Les classiques festifs de la saison."
        case .weekend: return "De la bonne humeur pour vos jours de repos."
        case .wellbeing: return "Une musique calme pour la pleine conscience et le yoga."
        case .work: return "Des instrumentaux réguliers pour avancer."
        }
    }
}

/// One card of the row: only what the card shows and what a tap needs.
struct TopPick: Codable, Hashable, Identifiable {
    var kind: TopPickKind
    /// The release, artist or mix name. Empty where the card names itself.
    var title = ""
    /// The line under the title: the release's artist, or the artists a mix is made of.
    var subtitle = ""
    /// The artist a card is billed under.
    var artistName: String? = nil
    var artistBrowseId: String? = nil
    /// The release cover or artist photo first; an artist-and-similar card adds up to two related artists.
    var images: [String] = []
    /// The page a tap opens, for a release.
    var browseId: String? = nil
    /// The queue a tap starts, for a station.
    var watch: WatchTarget? = nil
    var mood: TopPickMood? = nil
    /// For a Discovery Station built off an artist's Mix: tracks already heard, left out.
    var exclude: [String] = []
    /// Words that steer a mood station toward the listener's own scene.
    var hints: [String] = []

    var id: String { "\(kind.rawValue):\(title):\(mood?.rawValue ?? ""):\(watch?.playlistId ?? browseId ?? "")" }
}

/// An artist's landing page, as much as a Top Picks card needs (ArtistPage).
struct ArtistLanding {
    var name: String?
    var songs: [Song]
    var sections: [HomeShelf]
    var thumbnailURL: URL?
    var subscriberCountText: String?
    var monthlyListenerCount: String?
    /// The header's Mix button (an RDEM… radio).
    var radio: WatchTarget?
    /// The header's Shuffle button (RDAO…).
    var shuffle: WatchTarget?
}

/// One credited artist, and the channel they open when YouTube linked one.
struct ArtistRef: Hashable, Codable {
    var name: String
    var browseId: String?
}

/// A value behind a lock, for caches shared across tasks.
final class Locked<Value>: @unchecked Sendable {
    private var value: Value
    private let lock = NSLock()

    init(_ value: Value) { self.value = value }

    func withLock<T>(_ body: (inout Value) -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body(&value)
    }
}

struct TopPicksError: LocalizedError {
    var message: String
    var errorDescription: String? { message }
}

/// Folds case, accents and repeated spaces (normalizedArtistName).
func normalizedArtistName(_ raw: String) -> String {
    let stripped = String(String.UnicodeScalarView(
        raw.decomposedStringWithCanonicalMapping.unicodeScalars.filter { !(0x0300...0x036F).contains($0.value) }
    ))
    return stripped.lowercased()
        .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        .trimmingCharacters(in: .whitespacesAndNewlines)
}

enum TopPicks {
    /// How many artists get a page fetched, and so a card.
    static let artists = 3
    /// How far down the listener's chart those artists are drawn from.
    static let artistPool = 10
    /// Below this, a filtered station would be over before it got going.
    static let minFilteredQueue = 12
    static let seedPool = 40
    static let seedRadios = 3
    static let stationFromMix = 30
    static let stationSize = 60
    static let relatedCandidates = 4
    static let photoLookupsAtOnce = 4
    static let moodPlaylists = 3
    static let moodQueueSize = 60

    /// What this app knows about the listener's taste without asking YouTube.
    struct LocalTaste {
        var artists: [ArtistRef] = []
        var songs: [Song] = []
        var genres: [String] = []
    }

    // MARK: Build

    static func build(homeShelves: [HomeShelf], local: LocalTaste, now: Date = Date()) async -> [TopPick] {
        async let historyTask: [Song] = (try? await InnerTube.shared.recentHistory()) ?? []
        async let mixesTask: [Mix: ShelfItem] = findMixes(homeShelves)

        let history = await historyTask
        let ranked = weightedSample(Array(rankArtists(history, local.artists).prefix(artistPool)), count: artists)
        let pages: [ArtistLanding?] = await withTaskGroup(of: (Int, ArtistLanding?).self) { group in
            for (index, ref) in ranked.enumerated() {
                guard let id = ref.browseId else { continue }
                group.addTask { (index, try? await InnerTube.shared.artistLanding(id)) }
            }
            var out = [ArtistLanding?](repeating: nil, count: ranked.count)
            for await result in group { out[result.0] = result.1 }
            return out
        }
        var seenNames = Set<String>()
        let cards: [ArtistCard] = zip(ranked, pages).compactMap { pair -> ArtistCard? in
            guard var page = pair.1, let id = pair.0.browseId else { return nil }
            if page.name == nil { page.name = pair.0.name }
            return ArtistCard(page: page, browseId: id)
        }
        // One person can be two channels; two would be the same face twice.
        .filter { seenNames.insert(normalizedArtistName($0.name)).inserted }

        let photos = await applePhotos(cards)
        let mixes = await mixesTask

        // The first card is always the new release when there is one; the
        // rest come in a different order every build.
        let lead = latestRelease(cards)
        var rest: [TopPick] = []
        if let pick = personalStation(mixes, history, local) { rest.append(pick) }
        rest.append(moodPick(now, local))
        if cards.count > 0, let pick = andSimilar(cards[0], photos) { rest.append(pick) }
        if cards.count > 1, let pick = featured(cards[1], photos) { rest.append(pick) }
        if let mix = mixes[.newRelease] {
            rest.append(TopPick(kind: .newReleaseMix, title: mix.title, subtitle: mix.subtitle,
                                images: mix.thumbnailURL.map { [$0.absoluteString] } ?? [],
                                watch: watchTarget(mix)))
        }
        if cards.count > 2, let pick = andSimilar(cards[2], photos) { rest.append(pick) }
        if let pick = discoveryStation(mixes, cards, history) { rest.append(pick) }
        return (lead.map { [$0] } ?? []) + rest.shuffled()
    }

    /// `count` of `ranked` at random, the higher an artist sits the likelier.
    static func weightedSample<T>(_ ranked: [T], count: Int) -> [T] {
        var pool = Array(ranked.enumerated())
        var picked: [T] = []
        while picked.count < count && !pool.isEmpty {
            let weights = pool.map { Double(ranked.count - $0.offset) }
            var roll = Double.random(in: 0..<1) * weights.reduce(0, +)
            var index = 0
            for (i, weight) in weights.enumerated() {
                roll -= weight
                if roll <= 0 { index = i; break }
            }
            picked.append(pool.remove(at: index).element)
        }
        return picked
    }

    // MARK: Queues

    /// The queue a card starts. Never called for a latest release, which opens a page.
    static func queue(_ pick: TopPick) async throws -> [Song] {
        if pick.kind == .mood { return try await moodQueue(pick) }
        guard let target = pick.watch else { throw TopPicksError(message: "Aucune file derrière cette carte.") }
        if pick.kind == .personalStation || pick.kind == .discoveryStation {
            return try await freshStation(pick, target)
        }
        return try await InnerTube.shared.watchQueue(target)
    }

    /// A Made for You station that sounds different on every tap: a random
    /// half of the mix blended with the radios of a few tracks from the
    /// listener's history, all shuffled. A Discovery Station leaves out what
    /// the listener has already heard.
    static func freshStation(_ pick: TopPick, _ target: WatchTarget) async throws -> [Song] {
        let mixTask = Task { try await InnerTube.shared.watchQueue(target) }
        let history = (try? await InnerTube.shared.recentHistory()) ?? []
        let seeds = Array(Array(history.prefix(seedPool)).shuffled().prefix(seedRadios))
        let around: [Song] = await withTaskGroup(of: (Int, [Song]).self) { group in
            for (index, seed) in seeds.enumerated() {
                group.addTask {
                    let radio = WatchTarget(playlistId: "RDAMVM\(seed.videoId)", videoId: seed.videoId)
                    return (index, (try? await InnerTube.shared.watchQueue(radio)) ?? [])
                }
            }
            var out = [[Song]](repeating: [], count: seeds.count)
            for await result in group { out[result.0] = result.1 }
            return out.flatMap { $0 }
        }
        let mix: [Song]
        switch await mixTask.result {
        case .success(let songs): mix = songs
        case .failure(let error):
            if seeds.isEmpty { throw error }
            mix = []
        }

        let discovery = pick.kind == .discoveryStation
        let heard: Set<String> = discovery ? Set(history.map(\.videoId) + pick.exclude) : []
        let seedArtist = discovery ? pick.artistName?.lowercased() : nil
        let keep: (Song) -> Bool = { song in
            !heard.contains(song.videoId) && (seedArtist == nil || !song.artist.lowercased().contains(seedArtist!))
        }
        let core = Array(mix.filter(keep).shuffled().prefix(stationFromMix))
        let coreIds = Set(core.map(\.videoId))
        var extraSeen = Set<String>()
        let extra = Array(around.filter { keep($0) && !coreIds.contains($0.videoId) }
            .filter { extraSeen.insert($0.videoId).inserted }
            .shuffled()
            .prefix(max(0, stationSize - core.count)))
        let station = (core + extra).shuffled()
        if station.count >= minFilteredQueue { return station }
        if !mix.isEmpty { return mix.shuffled() }
        throw TopPicksError(message: "La station est vide.")
    }

    /// A mood's queue: the mood's own playlists, played as they are and
    /// shuffled together (not a playlist radio, which drifts off the mood).
    static func moodQueue(_ pick: TopPick) async throws -> [Song] {
        guard let mood = pick.mood else { throw TopPicksError(message: "Humeur inconnue.") }
        let shelves = try await InnerTube.shared.moodShelves(mood.params)
        let playlists: (HomeShelf) -> [ShelfItem] = { shelf in shelf.items.filter { $0.browseId?.hasPrefix("VL") == true } }
        let candidates = shelves.filter { !playlists($0).isEmpty }
        let score: (HomeShelf) -> Int = { shelf in
            let title = shelf.title.lowercased()
            return 2 * mood.shelfWords.filter { title.contains($0) }.count
                + pick.hints.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty && title.contains($0) }.count
        }
        guard let best = candidates.map(score).max(),
              let shelf = candidates.filter({ score($0) == best }).randomElement()
        else { throw TopPicksError(message: "Aucune playlist pour « \(mood.title) ».") }
        let chosen = Array(Array(playlists(shelf).prefix(6)).shuffled().prefix(moodPlaylists))
        let lists: [[Song]] = await withTaskGroup(of: (Int, [Song]).self) { group in
            for (index, item) in chosen.enumerated() {
                guard let browseId = item.browseId else { continue }
                group.addTask {
                    let playlistId = String(browseId.dropFirst(2))
                    // As a watch queue, so YouTube hands over each official
                    // video's song version directly.
                    if let songs = try? await InnerTube.shared.playlistAsAudio(playlistId), !songs.isEmpty {
                        return (index, songs)
                    }
                    let page = try? await InnerTube.shared.page(BrowseRoute(browseId: browseId, title: item.title))
                    return (index, page?.songs ?? [])
                }
            }
            var out = [[Song]](repeating: [], count: chosen.count)
            for await result in group { out[result.0] = result.1 }
            return out
        }
        var seen = Set<String>()
        let songs = Array(lists.flatMap { $0 }.filter { seen.insert($0.videoId).inserted }.shuffled().prefix(moodQueueSize))
        if songs.isEmpty { throw TopPicksError(message: "Les playlists « \(mood.title) » sont vides.") }
        return songs
    }

    /// A mood station for a Find Your Mood tile: the same queue the Mood for You card plays.
    static func moodStation(_ mood: TopPickMood, hints: [String] = regionHints()) -> TopPick {
        TopPick(kind: .mood, mood: mood, hints: hints)
    }

    static func regionHints() -> [String] {
        switch Locale.current.region?.identifier ?? "" {
        case "IN": return ["bollywood", "indian", "hindi", "punjabi", "desi"]
        case "PK": return ["pakistani", "urdu", "punjabi"]
        case "KR": return ["k-pop", "korean"]
        case "JP": return ["j-pop", "japanese"]
        case "BR": return ["brazil", "sertanejo", "funk"]
        case "MX", "ES", "AR", "CO", "CL", "PE": return ["latin", "latino", "reggaeton"]
        default: return []
        }
    }

    // MARK: Cards

    final class ArtistCard {
        let page: ArtistLanding
        let browseId: String
        /// "Fans might also like", by name → channel, without the artist themselves and without repeats.
        let related: [(name: String, channel: String)]

        var name: String { page.name ?? "" }

        init(page: ArtistLanding, browseId: String) {
            self.page = page
            self.browseId = browseId
            let own = normalizedArtistName(page.name ?? "")
            let shelf = page.sections.first { shelf in
                !shelf.items.isEmpty && shelf.items.allSatisfy { $0.browseId?.hasPrefix("UC") == true }
            }
            var seen = Set<String>()
            related = Array((shelf?.items ?? [])
                .filter { $0.browseId != browseId }
                .filter { item in
                    let key = normalizedArtistName(item.title)
                    return !key.isEmpty && key != own && seen.insert(key).inserted
                }
                .prefix(TopPicks.relatedCandidates)
                .compactMap { item -> (name: String, channel: String)? in
                    guard let channel = item.browseId else { return nil }
                    return (item.title, channel)
                })
        }
    }

    /// Apple Music photos for the artists and the people their fans also play, by name.
    static func applePhotos(_ cards: [ArtistCard]) async -> [String: String] {
        var order: [String] = []
        var catalogues: [String: () async -> [String]] = [:]
        func add(_ name: String, _ catalogue: @escaping () async -> [String]) {
            guard catalogues[name] == nil else { return }
            order.append(name)
            catalogues[name] = catalogue
        }
        for card in cards {
            let page = card.page
            add(card.name) { AppleCatalogue.titlesOf(page) }
        }
        for card in cards {
            for entry in card.related {
                let channel = entry.channel
                add(entry.name) {
                    guard let page = try? await InnerTube.shared.artistLanding(channel) else { return [] }
                    return AppleCatalogue.titlesOf(page)
                }
            }
        }
        return await withTaskGroup(of: (String, String?).self) { group in
            var next = 0
            func launch() {
                guard next < order.count else { return }
                let name = order[next]
                let catalogue = catalogues[name]!
                next += 1
                group.addTask { (name, await AppleArtistPhotos.photoFor(name, catalogue: catalogue)) }
            }
            for _ in 0..<photoLookupsAtOnce { launch() }
            var photos: [String: String] = [:]
            for await result in group {
                if let photo = result.1 { photos[result.0] = photo }
                launch()
            }
            return photos
        }
    }

    static func latestRelease(_ cards: [ArtistCard]) -> TopPick? {
        struct Candidate { var rank: Int; var card: ArtistCard; var item: ShelfItem; var year: Int; var single: Bool }
        var candidates: [Candidate] = []
        for (rank, card) in cards.enumerated() {
            // The release shelves are the ones of albums (MPRE… pages), newest first.
            for shelf in card.page.sections {
                guard let item = shelf.items.first, item.browseId?.hasPrefix("MPRE") == true else { continue }
                let single = item.subtitle.range(of: #"\b(Single|EP)\b"#, options: .regularExpression) != nil
                candidates.append(Candidate(rank: rank, card: card, item: item, year: yearOf(item.subtitle), single: single))
            }
        }
        // Newest year first; within a year a single wins (a bare-year "album"
        // is as often one of YouTube's auto-made compilations); then rank.
        guard let best = candidates.max(by: { a, b in
            if a.year != b.year { return a.year < b.year }
            if a.single != b.single { return !a.single && b.single }
            return a.rank > b.rank
        }) else { return nil }
        return TopPick(kind: .latestRelease, title: best.item.title, subtitle: best.item.subtitle,
                       artistName: best.card.name,
                       images: best.item.thumbnailURL.map { [$0.absoluteString] } ?? [],
                       browseId: best.item.browseId)
    }

    static func yearOf(_ subtitle: String) -> Int {
        guard let regex = try? NSRegularExpression(pattern: #"\b(19|20)\d{2}\b"#) else { return 0 }
        let range = NSRange(subtitle.startIndex..., in: subtitle)
        guard let last = regex.matches(in: subtitle, range: range).last,
              let match = Range(last.range, in: subtitle) else { return 0 }
        return Int(subtitle[match]) ?? 0
    }

    static func personalStation(_ mixes: [Mix: ShelfItem], _ history: [Song], _ local: LocalTaste) -> TopPick? {
        // No Supermix: a radio off the track the listener plays most.
        let watch = mixes[.supermix].flatMap(watchTarget)
            ?? (local.songs.first ?? history.first).map { WatchTarget(playlistId: "RDAMVM\($0.videoId)", videoId: $0.videoId) }
        guard let watch else { return nil }
        return TopPick(kind: .personalStation, watch: watch)
    }

    static func moodPick(_ now: Date, _ local: LocalTaste) -> TopPick {
        var seen = Set<String>()
        let hints = (local.genres.map { $0.lowercased() } + regionHints()).filter { seen.insert($0).inserted }
        return TopPick(kind: .mood, mood: moodFor(now), hints: hints)
    }

    static func andSimilar(_ card: ArtistCard, _ photos: [String: String]) -> TopPick? {
        guard let radio = card.page.radio, let face = photos[card.name] else { return nil }
        var seen = Set<String>()
        let related = card.related.compactMap { photos[$0.name] }
            .filter { $0 != face && seen.insert($0).inserted }
            .prefix(2)
        return TopPick(kind: .artistAndSimilar, title: card.name, artistName: card.name,
                       artistBrowseId: card.browseId, images: [face] + related, watch: radio)
    }

    static func featured(_ card: ArtistCard, _ photos: [String: String]) -> TopPick? {
        guard let shuffle = card.page.shuffle ?? card.page.radio, let face = photos[card.name] else { return nil }
        return TopPick(kind: .featuredArtist, title: card.name,
                       subtitle: card.page.monthlyListenerCount ?? card.page.subscriberCountText ?? "",
                       artistName: card.name, artistBrowseId: card.browseId, images: [face], watch: shuffle)
    }

    static func discoveryStation(_ mixes: [Mix: ShelfItem], _ cards: [ArtistCard], _ history: [Song]) -> TopPick? {
        if let watch = mixes[.discover].flatMap(watchTarget) {
            return TopPick(kind: .discoveryStation, watch: watch)
        }
        // No Discover Mix: the top artist's Mix with everything already heard left out at play time.
        guard let seed = cards.first, let radio = seed.page.radio else { return nil }
        return TopPick(kind: .discoveryStation, artistName: seed.name, watch: radio,
                       exclude: history.prefix(200).map(\.videoId))
    }

    // MARK: Artists

    /// The listener's artists, best first: each history row counts once, a
    /// little more the more recent it is; the app's own chart adds a smaller
    /// share by position. Only artists with a channel take part.
    static func rankArtists(_ history: [Song], _ local: [ArtistRef]) -> [ArtistRef] {
        var order: [String] = []
        var scores: [String: (name: String, score: Double)] = [:]
        func credit(_ id: String?, _ name: String, _ weight: Double) {
            guard let id, id.hasPrefix("UC"), !name.trimmingCharacters(in: .whitespaces).isEmpty else { return }
            if name.caseInsensitiveCompare("Various Artists") == .orderedSame { return }
            if let existing = scores[id] {
                scores[id] = (existing.name, existing.score + weight)
            } else {
                order.append(id)
                scores[id] = (name, weight)
            }
        }
        for (index, song) in history.enumerated() {
            let recency = 1.0 - Double(index) / Double(max(history.count, 1))
            let lead = song.artist.components(separatedBy: ", ").first ?? song.artist
            credit(song.artistId, lead, 1.0 + recency * 0.5)
        }
        for (index, artist) in local.enumerated() {
            credit(artist.browseId, artist.name, Double(local.count - index) * 0.5)
        }
        return order.enumerated()
            .sorted { a, b in
                let sa = scores[a.element]!.score, sb = scores[b.element]!.score
                return sa != sb ? sa > sb : a.offset < b.offset
            }
            .map { ArtistRef(name: scores[$0.element]!.name, browseId: $0.element) }
    }

    // MARK: Mixes

    enum Mix { case supermix, discover, newRelease }

    /// The account's mixes. All are RDTMAK… playlists, so the id says "a mix"
    /// but not which; the title does. Failing that, the lead mix is the Supermix.
    static func findMixes(_ homeShelves: [HomeShelf]) async -> [Mix: ShelfItem] {
        var mixes = homeShelves.flatMap(\.items).filter(isMix)
        if mixes.isEmpty {
            mixes = ((try? await InnerTube.shared.mixedForYou()) ?? []).filter(isMix)
        }
        guard !mixes.isEmpty else { return [:] }
        var found: [Mix: ShelfItem] = [:]
        for item in mixes {
            let title = item.title.lowercased()
            let kind: Mix?
            if title.contains("supermix") {
                kind = .supermix
            } else if title.contains("discover") || title.contains("découverte") {
                kind = .discover
            } else if title.contains("new release") || title.contains("nouveaut") {
                kind = .newRelease
            } else {
                kind = nil
            }
            if let kind, found[kind] == nil { found[kind] = item }
        }
        if found.isEmpty { found[.supermix] = mixes[0] }
        return found
    }

    static func isMix(_ item: ShelfItem) -> Bool {
        stripVL(item.browseId)?.hasPrefix("RDTMAK") == true
    }

    static func watchTarget(_ item: ShelfItem) -> WatchTarget? {
        stripVL(item.browseId).map { WatchTarget(playlistId: $0) }
    }

    private static func stripVL(_ id: String?) -> String? {
        guard let id else { return nil }
        return id.hasPrefix("VL") ? String(id.dropFirst(2)) : id
    }

    // MARK: Moods

    /// A mood at random, leaning on the hour: most of the time one that suits
    /// it, sometimes any of Apple's seven.
    static func moodFor(_ now: Date) -> TopPickMood {
        let hour = Calendar.current.component(.hour, from: now)
        let suited: [TopPickMood]
        switch hour {
        case 5...8: suited = [.energy, .feelGood, .focus]
        case 9...11: suited = [.focus, .feelGood, .energy]
        case 12...16: suited = [.feelGood, .focus, .energy, .relax]
        case 17...19: suited = [.energy, .feelGood, .relax]
        case 20...22: suited = [.love, .relax, .heartbreak, .feelGood]
        default: suited = [.relax, .feelingBlue, .heartbreak, .love]
        }
        return (Float.random(in: 0..<1) < 0.7 ? suited.randomElement() : TopPickMood.core.randomElement()) ?? .feelGood
    }

    // MARK: Storage

    /// A row as stored, so Home can paint it before any request. A row lasts
    /// one hour of the clock; the first open in a new hour builds the next.
    struct Stored: Codable {
        var listener: String?
        /// The hour it was built in, e.g. `2026-10-21T15`.
        var day: String
        var picks: [TopPick]
        var photos: [String: String] = [:]
    }

    static func slot(_ now: Date = Date()) -> String {
        let parts = Calendar.current.dateComponents([.year, .month, .day, .hour], from: now)
        return String(format: "%04d-%02d-%02dT%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0, parts.hour ?? 0)
    }

    private static let storeKey = "topPicks.stored"

    static func loadStored(listener: String?) -> Stored? {
        guard let data = UserDefaults.standard.data(forKey: storeKey),
              let stored = try? JSONDecoder().decode(Stored.self, from: data),
              stored.listener == listener, !stored.picks.isEmpty else { return nil }
        AppleArtistPhotos.seed(stored.photos)
        return stored
    }

    static func save(_ picks: [TopPick], listener: String?, slot: String) {
        let stored = Stored(listener: listener, day: slot, picks: picks, photos: AppleArtistPhotos.snapshot())
        if let data = try? JSONEncoder().encode(stored) { UserDefaults.standard.set(data, forKey: storeKey) }
    }
}

// MARK: - Apple Music artist photos

/// Proof that an Apple Music artist found by name is the YouTube artist meant:
/// its catalogue must share a song or release title with the YouTube page.
enum AppleCatalogue {
    static let userAgent =
        "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/141.0 Safari/537.36"

    /// Case, accents and punctuation aside; a `$` reads as an S.
    static func matchKey(_ name: String) -> String {
        let folded = name.lowercased().replacingOccurrences(of: "$", with: "s").decomposedStringWithCanonicalMapping
        let kept: [Unicode.GeneralCategory] = [.uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter,
                                               .otherLetter, .decimalNumber]
        return String(String.UnicodeScalarView(folded.unicodeScalars.filter { kept.contains($0.properties.generalCategory) }))
    }

    /// A title reduced to what both services agree on; too short proves nothing.
    static func titleKey(_ title: String) -> String? {
        var base = title.components(separatedBy: " (").first ?? title
        base = base.components(separatedBy: " [").first ?? base
        for suffix in [" - Single", " - EP"] where base.hasSuffix(suffix) {
            base = String(base.dropLast(suffix.count))
        }
        let key = matchKey(base)
        return key.count >= 4 ? key : nil
    }

    static func keys(_ titles: [String]) -> Set<String> { Set(titles.compactMap(titleKey)) }

    /// Whether Apple artist `artistId` has a song or release in `keys`. A failed request counts as no.
    static func sharesTitles(_ artistId: Int64, _ keys: Set<String>) async -> Bool {
        guard !keys.isEmpty,
              let url = URL(string: "https://itunes.apple.com/lookup?id=\(artistId)&entity=song&limit=200"),
              let body = try? await AppleArtistPhotos.get(url),
              let rows = (try? JSONSerialization.jsonObject(with: body) as? [String: Any])?["results"] as? [[String: Any]]
        else { return false }
        return rows.contains { row in
            ["trackName", "collectionName"].contains { field in
                (row[field] as? String).flatMap { titleKey($0) }.map { keys.contains($0) } ?? false
            }
        }
    }

    /// The titles a YouTube artist page vouches for: its songs and its own releases.
    static func titlesOf(_ page: ArtistLanding) -> [String] {
        page.songs.map(\.title)
            + page.sections.flatMap(\.items).filter { $0.browseId?.hasPrefix("MPRE") == true }.map(\.title)
    }
}

/// An artist's photo as Apple Music shows it, found from their name: the
/// iTunes search (proved by the catalogue), then the page's `og:image`.
enum AppleArtistPhotos {
    private static let keyPrefix = "v2|"
    private static let headLimit = 64 * 1024
    private static let matchesTried = 2
    /// Normalised name → photo, or "" for an artist Apple has no proven photo of.
    private static let known = Locked([String: String]())

    static func seed(_ photos: [String: String]) {
        known.withLock { map in
            for (key, url) in photos where key.hasPrefix(keyPrefix) && (url.isEmpty || isArtistPhoto(url)) {
                if map[key] == nil { map[key] = url }
            }
        }
    }

    static func snapshot() -> [String: String] { known.withLock { $0 } }

    /// The artist's Apple Music photo, or nil. Never throws.
    static func photoFor(_ artistName: String, catalogue: () async -> [String]) async -> String? {
        let name = AppleCatalogue.matchKey(artistName)
        guard !name.isEmpty else { return nil }
        let key = keyPrefix + name
        if let hit = known.withLock({ $0[key] }) { return hit.isEmpty ? nil : hit }
        let titles = AppleCatalogue.keys(await catalogue())
        guard !titles.isEmpty else { return nil }
        // A network failure is not remembered; an answer, even "none", is.
        let found: String?
        do {
            found = try await lookup(artistName, key: name, titles: titles)
        } catch {
            return nil
        }
        let value = found ?? ""
        known.withLock { $0[key] = value }
        return value.isEmpty ? nil : value
    }

    private static func lookup(_ artistName: String, key: String, titles: Set<String>) async throws -> String? {
        guard let url = URL(string: "https://itunes.apple.com/search?term=\(LyricsHTTP.encode(artistName))&entity=musicArtist&limit=5"),
              let body = try await get(url),
              let results = (try? JSONSerialization.jsonObject(with: body) as? [String: Any])?["results"] as? [[String: Any]]
        else { return nil }
        var tried = 0
        for result in results {
            guard tried < matchesTried,
                  AppleCatalogue.matchKey(result["artistName"] as? String ?? "") == key,
                  let link = result["artistLinkUrl"] as? String, link.hasPrefix("https://music.apple.com/"),
                  let artistId = (result["artistId"] as? NSNumber)?.int64Value
            else { continue }
            guard await AppleCatalogue.sharesTitles(artistId, titles) else { continue }
            tried += 1
            let page = link.components(separatedBy: "?").first ?? link
            if let photo = try await ogImage(page) { return photo }
        }
        return nil
    }

    static func get(_ url: URL) async throws -> Data? {
        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        request.setValue(AppleCatalogue.userAgent, forHTTPHeaderField: "User-Agent")
        let result = try await URLSession.shared.data(for: request)
        guard let http = result.1 as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { return nil }
        return result.0
    }

    /// The page's `og:image`, read off its head.
    private static func ogImage(_ pageURL: String) async throws -> String? {
        guard let url = URL(string: pageURL) else { return nil }
        #if canImport(FoundationNetworking)
        guard let data = try await get(url) else { return nil }
        return parseOgImage(String(decoding: data.prefix(headLimit), as: UTF8.self))
        #else
        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        request.setValue(AppleCatalogue.userAgent, forHTTPHeaderField: "User-Agent")
        let result = try await URLSession.shared.bytes(for: request)
        guard let http = result.1 as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { return nil }
        var head = Data()
        for try await byte in result.0 {
            head.append(byte)
            if head.count % 8_192 == 0 || head.count >= headLimit {
                let text = String(decoding: head, as: UTF8.self)
                if let photo = parseOgImage(text) { return photo }
                if text.contains("</head>") || head.count >= headLimit { return nil }
            }
        }
        return parseOgImage(String(decoding: head, as: UTF8.self))
        #endif
    }

    static func parseOgImage(_ html: String) -> String? {
        guard let range = html.range(of: #"property="og:image"\s+content="([^"]+)""#, options: .regularExpression) else { return nil }
        let tag = String(html[range])
        guard let start = tag.range(of: "content=\"") else { return nil }
        let url = String(tag[start.upperBound...].dropLast())
        return isArtistPhoto(url) ? url : nil
    }

    /// A portrait rather than a record cover: Apple's artist photos live under Features… or AMCArtistImages….
    static func isArtistPhoto(_ url: String) -> Bool {
        guard let range = url.range(of: "mzstatic.com/image/thumb/") else { return false }
        let bucket = url[range.upperBound...].prefix { $0 != "/" }
        return bucket.hasPrefix("Features") || bucket.hasPrefix("AMCArtistImages")
    }
}
