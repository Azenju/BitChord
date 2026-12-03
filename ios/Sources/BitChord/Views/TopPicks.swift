import SwiftUI

// "Top Picks for You" and "Find Your Mood" (TopPicksShelf.kt, TopPicks.kt):
// the Apple Music-style row at the head of Android's home.

struct Mood: Identifiable, Hashable {
    let id: String
    let title: String
    let line: String
    /// The YouTube Music mood category it plays from.
    let params: String
    /// Words that pick the right playlist inside a broad category.
    var words: [String] = []
    let background: Color
    let stroke: Color
    var period: Double = 4

    var eyebrow: Color { stroke.opacity(0.9) }

    private static let chill = "ggMPOg1uX1JOQWZFeDByc2Jm"
    private static let commute = "ggMPOg1uX044Z2o5WERLckpU"
    private static let energize = "ggMPOg1uX2lRZUZiMnNrQnJW"
    private static let feelGood = "ggMPOg1uXzZQbDB5eThLRTQ3"
    private static let focus = "ggMPOg1uX0NvNGNhWThMYWRh"
    private static let party = "ggMPOg1uX0pmQ0s2V0JRclZs"
    private static let romance = "ggMPOg1uX0FzQ2FhZWtUY211"
    private static let sad = "ggMPOg1uX0JLQ0gySWZKZVY1"
    private static let sleep = "ggMPOg1uX1MxaFQ3Z0JMZkN4"
    private static let workout = "ggMPOg1uX09LWkhnTjRGRUJh"

    /// Apple's seven "Find Your Mood" stations.
    static let core: [Mood] = [
        Mood(id: "energy", title: "Énergie", line: "Des titres survoltés pour bouger.", params: energize,
             background: Color(argb: 0xFF1EBD38), stroke: Color(argb: 0xFFE2F6A2), period: 3),
        Mood(id: "relax", title: "Détente", line: "Des sons doux pour ralentir.", params: chill,
             words: ["unwind", "peaceful", "relaxing", "laidback"],
             background: Color(argb: 0xFF31AFF3), stroke: Color(argb: 0xFFB4E9FF), period: 5.6),
        Mood(id: "blue", title: "Coup de blues", line: "Des chansons tristes quand il le faut.", params: sad,
             words: ["sad", "melanchol", "lonely"],
             background: Color(argb: 0xFF253AB2), stroke: Color(argb: 0xFF6CC4FF), period: 3.7),
        Mood(id: "feelgood", title: "Bonne humeur", line: "Des titres solaires pour égayer la journée.", params: feelGood,
             background: Color(argb: 0xFFF2A900), stroke: Color(argb: 0xFFFFE8A0)),
        Mood(id: "focus", title: "Concentration", line: "Une musique posée pour rester dans la zone.", params: focus,
             background: Color(argb: 0xFFF28400), stroke: Color(argb: 0xFFFFD6A4), period: 3.6),
        Mood(id: "heartbreak", title: "Cœur brisé", line: "Des hymnes de rupture, larme après larme.", params: sad,
             words: ["heartbreak", "breakup", "break-up", "broken", "heartache"],
             background: Color(argb: 0xFFEA3520), stroke: Color(argb: 0xFFFFA690), period: 2.7),
        Mood(id: "love", title: "Amour", line: "Des chansons romantiques pour l'instant présent.", params: romance,
             background: Color(argb: 0xFFF34CA0), stroke: Color(argb: 0xFFFFB8DC), period: 1.7),
    ]

    /// Moods and activities, after the core seven.
    static let activities: [Mood] = [
        Mood(id: "afterhours", title: "After Hours", line: "Des grooves nocturnes quand la ville se tait.", params: chill,
             words: ["deep grooves", "electronic", "jazz", "r&b"],
             background: Color(argb: 0xFF3A1F78), stroke: Color(argb: 0xFFC9B6FF), period: 4.5),
        Mood(id: "chill", title: "Chill", line: "Des sons tranquilles pour se poser.", params: chill,
             words: ["chill", "chilled"], background: Color(argb: 0xFF138A86), stroke: Color(argb: 0xFFA6F0E6), period: 5),
        Mood(id: "commuting", title: "Trajets", line: "La bonne bande-son pour la route.", params: commute,
             background: Color(argb: 0xFF17855F), stroke: Color(argb: 0xFFA8EFD0), period: 2.4),
        Mood(id: "fitness", title: "Sport", line: "Des titres qui cognent pour aller plus loin.", params: workout,
             words: ["gym", "cardio", "essentials"], background: Color(argb: 0xFF8DB014), stroke: Color(argb: 0xFFEFFFA8), period: 2),
        Mood(id: "party", title: "Soirée", line: "De quoi faire danser tout le monde.", params: party,
             background: Color(argb: 0xFFC2287A), stroke: Color(argb: 0xFFFFC0E0), period: 3),
        Mood(id: "sleep", title: "Sommeil", line: "Des sons calmes pour s'endormir.", params: sleep,
             background: Color(argb: 0xFF26266E), stroke: Color(argb: 0xFFC2C6FF), period: 4.5),
        Mood(id: "work", title: "Travail", line: "De quoi garder le rythme.", params: focus,
             words: ["flow", "instrumental", "reading"], background: Color(argb: 0xFF3E63C9), stroke: Color(argb: 0xFFC4D2FF), period: 2),
        Mood(id: "evening", title: "Soirée tranquille", line: "Des chansons douces pour finir la journée.", params: chill,
             words: ["unwind", "acoustic", "laidback", "jazz"], background: Color(argb: 0xFF2A3A8C), stroke: Color(argb: 0xFFB8C6FF), period: 6),
    ]

    /// The mood of the day for Top Picks, so the row changes from one day to the next.
    static var ofTheDay: Mood {
        let day = Calendar.current.ordinality(of: .day, in: .era, for: Date()) ?? 0
        return core[day % core.count]
    }
}

enum TopPick: Identifiable {
    case personal, discovery
    case mood(Mood)
    case release(ShelfItem)

    var id: String {
        switch self {
        case .personal: return "personal"
        case .discovery: return "discovery"
        case .mood(let mood): return "mood-\(mood.id)"
        case .release(let item): return "release-\(item.browseId ?? item.title)"
        }
    }
}

/// Starts what a Top Pick or a mood tile stands for.
@MainActor
enum StationLauncher {
    static func personal(player: PlayerModel, library: LibraryStore) {
        if let seed = library.history.first ?? library.liked.first {
            player.startRadio(from: seed, source: "Ta station")
        }
    }

    static func discovery(player: PlayerModel, library: LibraryStore) {
        let pool = Array(library.liked.dropFirst(3)) + Array(library.history.dropFirst(10))
        if let seed = pool.randomElement() ?? library.liked.randomElement() ?? library.history.randomElement() {
            player.startRadio(from: seed, source: "Station découverte")
        }
    }

    /// A mood category holds playlists; play the one that fits, shuffled.
    static func mood(_ mood: Mood, player: PlayerModel) async throws {
        let category = try await InnerTube.shared.page(
            BrowseRoute(browseId: "FEmusic_moods_and_genres_category", params: mood.params, title: mood.title)
        )
        let playlists = category.shelves.flatMap(\.items).filter { $0.browseId != nil }
        let lowered = mood.words.map { $0.lowercased() }
        let chosen = playlists.first { item in lowered.contains { item.title.lowercased().contains($0) } }
            ?? playlists.first
        guard let browseId = chosen?.browseId else { throw InnerTubeError.malformed }
        let page = try await InnerTube.shared.page(BrowseRoute(browseId: browseId, title: chosen?.title ?? mood.title))
        guard !page.songs.isEmpty else { throw InnerTubeError.malformed }
        player.shuffle(page.songs, source: mood.title)
    }
}

struct TopPicksShelf: View {
    let picks: [TopPick]
    @EnvironmentObject private var player: PlayerModel
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var account: AccountStore
    @State private var loadingMood: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHeader(title: "Top Picks pour toi")
            GeometryReader { geo in
                let width = min(geo.size.width * 0.6, 280)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 12) {
                        ForEach(picks) { pick in
                            card(pick).frame(width: width, height: width / 0.75)
                        }
                    }
                    .padding(.horizontal, Theme.gutter)
                    .scrollTargetLayout()
                }
                .scrollTargetBehavior(.viewAligned)
            }
            .frame(height: min(UIScreen.main.bounds.width * 0.6, 280) / 0.75)
        }
        .padding(.bottom, 26)
    }

    @ViewBuilder private func card(_ pick: TopPick) -> some View {
        switch pick {
        case .release(let item):
            NavigationLink(value: BrowseRoute(browseId: item.browseId ?? "", title: item.title)) {
                ReleasePickCard(item: item)
            }
            .buttonStyle(.plain)
        default:
            Button {
                launch(pick)
            } label: {
                BrandedPickCard(pick: pick, listener: account.session?.name, loading: loadingMood == pick.id)
            }
            .buttonStyle(.plain)
        }
    }

    private func launch(_ pick: TopPick) {
        switch pick {
        case .personal: StationLauncher.personal(player: player, library: library)
        case .discovery: StationLauncher.discovery(player: player, library: library)
        case .mood(let mood):
            loadingMood = pick.id
            Task {
                do { try await StationLauncher.mood(mood, player: player) } catch {
                    player.errorMessage = "Impossible de lancer « \(mood.title) » : \(error.localizedDescription)"
                }
                loadingMood = nil
            }
        case .release: break
        }
    }
}

/// Stations and moods: a colour field with moving lines and the BitChord mark.
struct BrandedPickCard: View {
    let pick: TopPick
    let listener: String?
    var loading = false

    private var style: (colors: [Color], stroke: Color, eyebrow: Color, period: Double) {
        switch pick {
        case .personal:
            return ([Color(argb: 0xFFF7334F), Color(argb: 0xFFFA6094), Color(argb: 0xFFF02A4A), Color(argb: 0xFFEE213D)],
                    .white, Color(argb: 0xFFFFD2DA), 4)
        case .discovery:
            return ([Color(argb: 0xFF3A2496), Color(argb: 0xFF2F4FB0), Color(argb: 0xFF2E7FB8), Color(argb: 0xFF27988A)],
                    Color(argb: 0xFFCDBDFF), Color(argb: 0xFFCDBDFF), 5)
        case .mood(let mood):
            return ([mood.background, mood.background], mood.stroke, mood.eyebrow, mood.period)
        case .release:
            return ([.gray], .white, .white, 4)
        }
    }

    private var text: (eyebrow: String, title: String, subtitle: String) {
        switch pick {
        case .personal:
            let first = listener?.split(separator: " ").first.map(String.init)
            return ("Fait pour toi", first.map { "Station de \($0)" } ?? "Ta station", "")
        case .discovery: return ("Fait pour toi", "Station découverte", "")
        case .mood(let mood): return ("Ton humeur", mood.title, mood.line)
        case .release(let item): return ("", item.title, item.subtitle)
        }
    }

    var body: some View {
        let look = style, caption = text
        ZStack(alignment: .bottomLeading) {
            LinearGradient(colors: look.colors, startPoint: .topLeading, endPoint: .bottomTrailing)
            FlowingLines(color: look.stroke, period: look.period)
            BitChordMark()
                .fill(.white)
                .frame(width: 15 * BitChordMark.aspect, height: 15)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                .padding(12)
            PickCaption(eyebrow: caption.eyebrow, title: caption.title, subtitle: caption.subtitle, eyebrowColor: look.eyebrow)
            if loading {
                ProgressView().tint(.white).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

/// A release, as Apple Music draws it: the cover square on top, its lower edge
/// running on out of focus behind the caption.
private struct ReleasePickCard: View {
    let item: ShelfItem

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .bottomLeading) {
                Artwork(url: item.thumbnailURL, cornerRadius: 0)
                    .frame(width: geo.size.width, height: geo.size.height)
                    .blur(radius: 30)
                    .overlay(Color.black.opacity(0.25))
                Artwork(url: item.thumbnailURL, cornerRadius: 0)
                    .frame(width: geo.size.width, height: geo.size.width)
                    .mask(LinearGradient(stops: [.init(color: .black, location: 0.7), .init(color: .clear, location: 1)],
                                         startPoint: .top, endPoint: .bottom))
                    .frame(maxHeight: .infinity, alignment: .top)
                PickCaption(eyebrow: "Nouveauté", title: item.title, subtitle: item.subtitle,
                            eyebrowColor: .white.opacity(0.62))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

private struct PickCaption: View {
    let eyebrow: String
    let title: String
    let subtitle: String
    let eyebrowColor: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            if !eyebrow.isEmpty {
                Text(eyebrow).font(.system(size: 13)).foregroundStyle(eyebrowColor).lineLimit(1)
            }
            Text(title).font(.system(size: 17, weight: .semibold)).foregroundStyle(.white).lineLimit(2)
            if !subtitle.isEmpty {
                Text(subtitle).font(.system(size: 13)).foregroundStyle(.white.opacity(0.86)).lineLimit(2)
            }
        }
        .multilineTextAlignment(.leading)
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Slow sine strokes drifting across a card, after the Android stations' art.
struct FlowingLines: View {
    let color: Color
    var period: Double = 4

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30)) { context in
            let t = context.date.timeIntervalSinceReferenceDate / period
            Canvas { canvas, size in
                for line in 0..<5 {
                    var path = Path()
                    let offset = Double(line) * 0.19
                    let baseY = size.height * (0.18 + 0.13 * Double(line))
                    let amplitude = size.height * 0.07
                    for step in 0...40 {
                        let x = size.width * Double(step) / 40
                        let y = baseY + amplitude * sin(2 * .pi * (Double(step) / 40 * 1.3 + t + offset))
                        if step == 0 { path.move(to: CGPoint(x: x, y: y)) } else { path.addLine(to: CGPoint(x: x, y: y)) }
                    }
                    canvas.stroke(path, with: .color(color.opacity(0.55 - Double(line) * 0.07)), lineWidth: 2.2)
                }
            }
        }
        .allowsHitTesting(false)
    }
}

/// "Find Your Mood": square tiles that start a mood station.
struct FindYourMoodShelf: View {
    @EnvironmentObject private var player: PlayerModel
    @State private var loading: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHeader(title: "Trouve ton humeur")
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 14) {
                    ForEach(Mood.core + Mood.activities) { mood in
                        Button { start(mood) } label: { MoodTile(mood: mood, loading: loading == mood.id) }
                            .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, Theme.gutter)
            }
        }
        .padding(.bottom, 26)
    }

    private func start(_ mood: Mood) {
        loading = mood.id
        Task {
            do { try await StationLauncher.mood(mood, player: player) } catch {
                player.errorMessage = "Impossible de lancer « \(mood.title) » : \(error.localizedDescription)"
            }
            loading = nil
        }
    }
}

struct MoodTile: View {
    let mood: Mood
    var loading = false
    var size: CGFloat = 150

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .bottomLeading) {
                mood.background
                FlowingLines(color: mood.stroke, period: mood.period)
                BitChordMark().fill(.white)
                    .frame(width: 13 * BitChordMark.aspect, height: 13)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .padding(10)
                Text(mood.title)
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(12)
                if loading { ProgressView().tint(.white).frame(maxWidth: .infinity, maxHeight: .infinity) }
            }
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            Text(mood.line)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .frame(width: size, alignment: .leading)
        }
    }
}
