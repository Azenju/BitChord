import SwiftUI

// Home's "Top Picks for You" and "Find Your Mood", drawn as TopPicksShelf.kt
// draws them: tall 3:4 cards, each a station, a mood, an artist or a new
// release, with the two Made for You stations and the moods drawn as moving
// vector art rather than shipped as video.

// MARK: - Row state (MainViewModel.loadTopPicks)

/// The row on Home. A row lasts one hour of the clock; the first open in a new
/// hour builds the next one, and until it's ready the last row stays up.
@MainActor
final class TopPicksModel: ObservableObject {
    static let shared = TopPicksModel()

    @Published private(set) var picks: [TopPick]?
    @Published private(set) var loading = false
    private var slotShown: String?
    private var listenerShown: String??
    private var task: Task<Void, Never>?

    /// What identifies the listener the row was built for (nil signed out).
    static func listenerKey(_ session: AccountSession?) -> String? {
        guard let session else { return nil }
        return session.dataSyncId ?? session.handle ?? session.name ?? session.authUser
    }

    func load(listener: String?, shelves: [HomeShelf], local: TopPicks.LocalTaste, rebuild: Bool = false) {
        let slot = TopPicks.slot()
        if !rebuild, task != nil, listenerShown == .some(listener) { return }
        if !rebuild, listenerShown == .some(listener), slotShown == slot, picks != nil { return }
        task?.cancel()
        task = nil
        restore(listener: listener)
        if !rebuild, slotShown == slot, picks != nil {
            loading = false
            return
        }
        loading = picks == nil
        task = Task { [weak self] in
            let built = await TopPicks.build(homeShelves: shelves, local: local)
            guard let self, !Task.isCancelled, self.listenerShown == .some(listener) else { return }
            self.loading = false
            self.task = nil
            guard !built.isEmpty else {
                if self.picks == nil { self.picks = [] }
                return
            }
            self.picks = built
            self.slotShown = slot
            TopPicks.save(built, listener: listener, slot: slot)
        }
    }

    /// Paints the last row built for this listener, before any request; the
    /// skeleton stands in when there is none.
    func restore(listener: String?) {
        guard listenerShown != .some(listener) else { return }
        task?.cancel()
        task = nil
        listenerShown = .some(listener)
        if let stored = TopPicks.loadStored(listener: listener) {
            picks = stored.picks
            slotShown = stored.day
        } else {
            picks = nil
            slotShown = nil
        }
        loading = picks == nil
    }

    /// The scene words the Mood for You card was built with, for the Find Your Mood tiles.
    var moodHints: [String] {
        picks?.first { $0.kind == .mood }?.hints ?? TopPicks.regionHints()
    }

    /// This app's own chart: the artists and songs played most in the local history.
    static func localTaste(_ library: LibraryStore) -> TopPicks.LocalTaste {
        var counts: [String: (name: String, count: Int, first: Int)] = [:]
        for (index, song) in library.history.enumerated() {
            guard let id = song.artistId else { continue }
            let name = song.artist.components(separatedBy: ", ").first ?? song.artist
            let entry = counts[id] ?? (name, 0, index)
            counts[id] = (entry.name, entry.count + 1, entry.first)
        }
        let artists = counts.sorted { a, b in
            a.value.count != b.value.count ? a.value.count > b.value.count : a.value.first < b.value.first
        }
        .prefix(10)
        .map { ArtistRef(name: $0.value.name, browseId: $0.key) }
        return TopPicks.LocalTaste(artists: artists, songs: Array(library.history.prefix(5)), genres: [])
    }
}

/// Starts what a card or a mood tile stands for (openTopPick, playMood).
@MainActor
enum TopPickLauncher {
    private static var request = 0

    /// Opens the release, or loads the station's queue and only then replaces
    /// the current one, so a failed request leaves the music playing.
    static func open(_ pick: TopPick, label: String, player: PlayerModel) {
        if pick.kind == .latestRelease, let browseId = pick.browseId {
            Navigator.shared.open(BrowseRoute(browseId: browseId, title: pick.title))
            return
        }
        request += 1
        let current = request
        Task {
            let songs = (try? await TopPicks.queue(pick)) ?? []
            guard current == request else { return }
            guard !songs.isEmpty else {
                Navigator.shared.show("Impossible de charger ces titres")
                return
            }
            player.play(songs, source: label)
        }
    }

    static func playMood(_ mood: TopPickMood, player: PlayerModel) {
        open(TopPicks.moodStation(mood, hints: TopPicksModel.shared.moodHints), label: mood.title, player: player)
    }
}

// MARK: - The row

private enum PickMetrics {
    /// Width over height: Apple's cards are a 3:4 portrait.
    static let ratio: CGFloat = 0.75
    /// Share of the row a card takes, so the next one shows past it.
    static let fraction: CGFloat = 0.60
    /// Held back on a tablet, so a card doesn't blow up into a poster.
    static let maxWidth: CGFloat = 280
    static let corner: CGFloat = 12
    static let spacing: CGFloat = 14

    static func width(_ available: CGFloat) -> CGFloat { min(available * fraction, maxWidth) }
}

struct TopPicksShelf: View {
    let picks: [TopPick]
    /// The account's name, for "Station de Julien". Nil shows "Votre station".
    let listenerName: String?
    @EnvironmentObject private var player: PlayerModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHeader(title: "Top Picks pour vous")
            GeometryReader { geo in
                let width = PickMetrics.width(geo.size.width)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: PickMetrics.spacing) {
                        ForEach(Array(picks.enumerated()), id: \.offset) { _, pick in
                            let text = PickText(pick, listenerName: listenerName)
                            Button {
                                TopPickLauncher.open(pick, label: text.title, player: player)
                            } label: {
                                TopPickCard(pick: pick, text: text)
                            }
                            .buttonStyle(.plain)
                            .frame(width: width, height: width / PickMetrics.ratio)
                        }
                    }
                    .padding(.horizontal, Theme.gutter)
                    .scrollTargetLayout()
                }
                .scrollTargetBehavior(.viewAligned)
            }
            .frame(height: PickMetrics.width(UIScreen.main.bounds.width) / PickMetrics.ratio)
        }
        .padding(.bottom, 26)
    }
}

/// Stands in for the row while it is being built, at the same size.
struct TopPicksSkeleton: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHeaderSkeleton()
            GeometryReader { geo in
                let width = PickMetrics.width(geo.size.width)
                HStack(spacing: PickMetrics.spacing) {
                    ForEach(0..<2, id: \.self) { _ in
                        ShimmerBox(cornerRadius: PickMetrics.corner)
                            .frame(width: width, height: width / PickMetrics.ratio)
                    }
                }
                .padding(.horizontal, Theme.gutter)
            }
            .frame(height: PickMetrics.width(UIScreen.main.bounds.width) / PickMetrics.ratio)
        }
        .padding(.bottom, 26)
    }
}

/// What a card says: the small coloured line, the title, and an optional line under it.
struct PickText {
    var eyebrow: String
    var title: String
    var subtitle: String

    init(_ pick: TopPick, listenerName: String?) {
        let artist = pick.artistName ?? ""
        switch pick.kind {
        case .latestRelease:
            self.init(eyebrow: "Nouveauté de \(artist)", title: pick.title, subtitle: ShelfText.cardSubtitle(pick.subtitle))
        case .personalStation:
            let first = listenerName?.split(separator: " ").first.map(String.init)
            self.init(eyebrow: "Conçu pour vous",
                      title: first.flatMap { $0.isEmpty ? nil : "Station de \($0)" } ?? "Votre station",
                      subtitle: "")
        case .mood:
            let mood = pick.mood ?? .feelGood
            self.init(eyebrow: "Humeur pour vous", title: mood.title, subtitle: mood.line)
        case .artistAndSimilar:
            self.init(eyebrow: "Avec \(artist)", title: "\(artist) et artistes similaires", subtitle: "")
        case .featuredArtist:
            self.init(eyebrow: "Avec \(artist)", title: pick.title, subtitle: pick.subtitle)
        case .newReleaseMix:
            self.init(eyebrow: "Conçu pour vous", title: pick.title, subtitle: pick.subtitle)
        case .discoveryStation:
            self.init(eyebrow: "Conçu pour vous", title: "Station découverte", subtitle: "")
        }
    }

    init(eyebrow: String, title: String, subtitle: String) {
        self.eyebrow = eyebrow
        self.title = title
        self.subtitle = subtitle
    }
}

/// The line above the title on a photo card: white, let through.
private let photoEyebrow = Color.white.opacity(0.62)

struct TopPickCard: View {
    let pick: TopPick
    let text: PickText

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: PickMetrics.corner, style: .continuous)
        ZStack(alignment: .bottomLeading) {
            Theme.surfaceVariant
            art
            if branded {
                BitChordMark()
                    .fill(.white)
                    .frame(width: 15 * BitChordMark.aspect, height: 15)
                    .padding(.top, 12)
                    .padding(.trailing, 12)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            }
            PickCaption(text: text, eyebrowColor: eyebrowColor)
        }
        .clipShape(shape)
        .thumbnailBorder(cornerRadius: PickMetrics.corner)
        .contentShape(shape)
    }

    private var branded: Bool {
        switch pick.kind {
        case .personalStation, .discoveryStation, .mood, .artistAndSimilar: return true
        default: return false
        }
    }

    private var eyebrowColor: Color {
        switch pick.kind {
        case .personalStation: return Color(hex: 0xFFD2DA)
        case .discoveryStation: return Color(hex: 0xCDBDFF)
        case .mood: return MoodStyle(pick.mood ?? .feelGood).eyebrow
        case .artistAndSimilar: return CollagePalette.of(pick.artistName ?? "").eyebrow
        default: return photoEyebrow
        }
    }

    @ViewBuilder private var art: some View {
        switch pick.kind {
        case .personalStation: PersonalStationArt()
        case .discoveryStation: DiscoveryStationArt()
        case .mood: MoodArt(mood: pick.mood ?? .feelGood)
        case .artistAndSimilar: ArtistCollageArt(images: pick.images, palette: CollagePalette.of(pick.artistName ?? ""))
        case .latestRelease, .newReleaseMix: ReleaseArt(url: pick.images.first)
        case .featuredArtist:
            GeometryReader { geo in
                RemoteImage(url: croppedAt(pick.images.first, 540, 720))
                    .frame(width: geo.size.width, height: geo.size.height)
                    .clipped()
            }
            // The caption sits on the picture's own darkened foot.
            LinearGradient(stops: [
                .init(color: .clear, location: 0.45),
                .init(color: .black.opacity(0.45), location: 0.72),
                .init(color: .black.opacity(0.82), location: 1),
            ], startPoint: .top, endPoint: .bottom)
        }
    }
}

private struct PickCaption: View {
    let text: PickText
    let eyebrowColor: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(text.eyebrow)
                .font(.system(size: 13, weight: Typo.weight(400)))
                .foregroundStyle(eyebrowColor)
                .lineLimit(1)
            Text(text.title)
                .font(.system(size: 17, weight: Typo.weight(600)))
                .foregroundStyle(.white)
                .lineLimit(2)
            if !text.subtitle.trimmingCharacters(in: .whitespaces).isEmpty {
                Text(text.subtitle)
                    .font(.system(size: 13, weight: Typo.weight(400)))
                    .foregroundStyle(.white.opacity(0.86))
                    .lineLimit(2)
            }
        }
        .multilineTextAlignment(.leading)
        .padding(.horizontal, 16)
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// An image that fills its frame, cropped, with nothing drawn until it loads.
private struct RemoteImage: View {
    let url: URL?
    /// Blurred once by ImagePipeline (sigma as a fraction of the picture).
    var blur: CGFloat = 0

    var body: some View {
        CachedAsyncImage(url: url, blur: blur, transaction: Transaction(animation: .easeOut(duration: 0.2))) { phase in
            if case .success(let image) = phase {
                image.resizable().scaledToFill()
            } else {
                Color.clear
            }
        }
    }
}

/// Artwork cut to the card's shape by the image server (croppedAt).
func croppedAt(_ raw: String?, _ width: Int, _ height: Int? = nil) -> URL? {
    guard let raw else { return nil }
    let height = height ?? width
    // Apple Music's photos: the last path segment is the size; square, cropped by the card.
    if raw.contains("mzstatic.com/image/thumb/"), let slash = raw.range(of: "/", options: .backwards) {
        let side = max(width, height)
        return URL(string: String(raw[..<slash.lowerBound]) + "/\(side)x\(side)cc.jpg")
    }
    if let range = raw.range(of: #"=w\d+-h\d+[^/?]*$"#, options: .regularExpression) {
        return URL(string: raw.replacingCharacters(in: range, with: "=w\(width)-h\(height)-p-l90-rj"))
    }
    return URL(string: raw)
}

// MARK: - Release

/// A release as Apple Music draws one: the cover whole as a square at the top,
/// and under it the cover's lower edge running on out of focus.
private struct ReleaseArt: View {
    let url: String?

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            ZStack(alignment: .top) {
                Color.black
                RemoteImage(url: croppedAt(url, 160), blur: 0.1)
                    .frame(width: w, height: h * 0.42)
                    .clipped()
                    .frame(maxHeight: .infinity, alignment: .bottom)
                LinearGradient(stops: [
                    .init(color: .black.opacity(0.08), location: 0.6),
                    .init(color: .black.opacity(0.38), location: 1),
                ], startPoint: .top, endPoint: .bottom)
                RemoteImage(url: croppedAt(url, 720))
                    .frame(width: w, height: w)
                    .clipped()
                    .mask(LinearGradient(stops: [
                        .init(color: .black, location: 0.78),
                        .init(color: .clear, location: 1),
                    ], startPoint: .top, endPoint: .bottom))
            }
            .frame(width: w, height: h)
        }
    }
}

// MARK: - Motion

/// A 0→1 loop of `period` seconds, held still when Reduce Motion is on.
private struct LoopCanvas: View {
    let period: Double
    var still: Double? = nil
    let draw: (inout GraphicsContext, CGSize, CGFloat) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if let still {
            Canvas { context, size in draw(&context, size, CGFloat(still)) }
        } else {
            TimelineView(.animation(minimumInterval: 0.025, paused: reduceMotion)) { timeline in
                let t = timeline.date.timeIntervalSinceReferenceDate
                let phase = CGFloat(t.truncatingRemainder(dividingBy: period) / period)
                Canvas { context, size in draw(&context, size, phase) }
            }
        }
    }
}

private let tau = 2 * CGFloat.pi

private func wave(_ phase: CGFloat, _ offset: CGFloat) -> CGFloat { sin(tau * (phase + offset)) }

/// One full breath of the stations' motion: a cover, not a spinner.
private let stationPeriod = 9.0

private func argb(_ hex: UInt32, _ alpha: Double = 1) -> Color { Color(hex: hex & 0xFFFFFF, opacity: alpha) }

/// `a` moved toward `b` by `t`, channel by channel.
private func lerpHex(_ a: UInt32, _ b: UInt32, _ t: Double) -> UInt32 {
    func channel(_ shift: UInt32) -> UInt32 {
        let x = Double((a >> shift) & 0xFF), y = Double((b >> shift) & 0xFF)
        return UInt32((x + (y - x) * t).rounded()) << shift
    }
    return channel(16) | channel(8) | channel(0)
}

private func horizontal(_ stops: [(CGFloat, UInt32)], from x0: CGFloat = 0, to x1: CGFloat) -> GraphicsContext.Shading {
    .linearGradient(Gradient(stops: stops.map { .init(color: argb($0.1), location: $0.0) }),
                    startPoint: CGPoint(x: x0, y: 0), endPoint: CGPoint(x: x1, y: 0))
}

/// The personal station: arrows nested inside one another, warm orange in the
/// middle out to pink, their tips drifting in and out of step.
private struct PersonalStationArt: View {
    private static let layers: [(rest: CGFloat, deep: UInt32, light: UInt32)] = [
        (1.00, 0xFE5E83, 0xFA6196),
        (0.66, 0xFE5065, 0xFC657C),
        (0.43, 0xFB594C, 0xFC776D),
        (0.21, 0xFB6729, 0xF98A48),
    ]

    var body: some View {
        LoopCanvas(period: stationPeriod) { context, size, phase in
            let w = size.width, h = size.height
            context.fill(Path(CGRect(origin: .zero, size: size)),
                         with: horizontal([(0, 0xF7334F), (0.38, 0xFA6094), (0.75, 0xF02A4A), (1, 0xEE213D)], to: w))
            for (index, layer) in Self.layers.enumerated() {
                // The outer arrow is pinned to the card's edge; the inner ones swing.
                let tip = index == 0 ? layer.rest : layer.rest + 0.07 * wave(phase, CGFloat(index) * 0.19)
                var path = Path()
                path.move(to: .zero)
                path.addLine(to: CGPoint(x: w * tip, y: h / 2))
                path.addLine(to: CGPoint(x: 0, y: h))
                path.closeSubpath()
                context.fill(path, with: horizontal([(0, layer.deep), (1, layer.light)], to: w * layer.rest))
            }
        }
    }
}

/// The discovery station: a violet arrow across the card with a fan of blue,
/// indigo and teal shards opening around its tip, sweeping to and fro.
private struct DiscoveryStationArt: View {
    private static let top: [UInt32] = [0x3A2496, 0x2F4FB0, 0x3B30A0, 0x2E7FB8, 0x27988A, 0x3C8DA8]
    private static let bottom: [UInt32] = [0x3A2496, 0x333EA4, 0x2F62B6, 0x288B99, 0x3477BA, 0x42A296]
    /// Where each shard meets the edge, as a share of the width.
    private static let edges: [CGFloat] = [0, 0.24, 0.44, 0.62, 0.78, 0.91, 1.02]

    var body: some View {
        LoopCanvas(period: stationPeriod) { context, size, phase in
            let w = size.width, h = size.height
            let apex = CGPoint(x: w, y: h / 2)
            context.fill(Path(CGRect(origin: .zero, size: size)),
                         with: .linearGradient(Gradient(colors: [argb(0x2A869F), argb(0x3477BA)]),
                                               startPoint: .zero, endPoint: CGPoint(x: w, y: h)))
            func fan(_ edgeY: CGFloat, _ colors: [UInt32], _ offset: CGFloat) {
                var previous = Self.edges[0]
                for i in 1..<Self.edges.count {
                    let rest = Self.edges[i]
                    let edge = i == Self.edges.count - 1 ? rest : rest + 0.06 * wave(phase, offset + CGFloat(i) * 0.11)
                    var path = Path()
                    path.move(to: apex)
                    path.addLine(to: CGPoint(x: w * previous, y: edgeY))
                    path.addLine(to: CGPoint(x: w * edge, y: edgeY))
                    path.closeSubpath()
                    let mid = w * (Self.edges[i - 1] + Self.edges[i]) / 2
                    let base = colors[(i - 1) % colors.count]
                    context.fill(path, with: .linearGradient(
                        Gradient(colors: [argb(lerpHex(base, 0xFFFFFF, 0.10)), argb(base)]),
                        startPoint: apex, endPoint: CGPoint(x: mid, y: edgeY)))
                    previous = edge
                }
            }
            fan(0, Self.top, 0)
            fan(h, Self.bottom, 0.5)

            // The arrow itself, with a darker inner arrow that breathes.
            var arrow = Path()
            arrow.move(to: .zero)
            arrow.addLine(to: CGPoint(x: w, y: h / 2))
            arrow.addLine(to: CGPoint(x: 0, y: h))
            arrow.closeSubpath()
            context.fill(arrow, with: horizontal([(0, 0x502798), (0.55, 0x421C88), (1, 0x4A2292)], to: w))
            let inner = 0.08 + 0.04 * wave(phase, 0.25)
            var core = Path()
            core.move(to: CGPoint(x: 0, y: h * inner))
            core.addLine(to: CGPoint(x: w * (0.9 - inner), y: h / 2))
            core.addLine(to: CGPoint(x: 0, y: h * (1 - inner)))
            core.closeSubpath()
            context.fill(core, with: .color(argb(0x3C1981, 0.35)))
        }
    }
}

// MARK: - Moods

/// A mood as Apple Music draws it now: a flat colour and one pale outline
/// emblem that moves, each on the loop length of Apple's clip.
struct MoodStyle {
    var background: UInt32
    var stroke: UInt32
    var period: Double
    var eyebrowHex: UInt32

    var eyebrow: Color { argb(eyebrowHex) }

    init(_ mood: TopPickMood) {
        let style: (UInt32, UInt32, Int, UInt32?)
        switch mood {
        case .energy: style = (0x1EBD38, 0xE2F6A2, 3_000, 0xE8FF9C)
        case .relax: style = (0x31AFF3, 0xB4E9FF, 5_600, 0xD6F3FF)
        case .feelingBlue: style = (0x253AB2, 0x6CC4FF, 3_700, 0xA9DBFF)
        case .feelGood: style = (0xF2A900, 0xFFE8A0, 4_000, 0xFFF27A)
        case .focus: style = (0xF28400, 0xFFD6A4, 3_600, 0xFFE2B8)
        case .heartbreak: style = (0xEA3520, 0xFFA690, 2_700, 0xFFC9BC)
        case .love: style = (0xF34CA0, 0xFFB8DC, 1_700, 0xFFD0EA)
        case .afterHours: style = (0x3A1F78, 0xC9B6FF, 4_500, nil)
        case .aloneTime: style = (0x2C6E8C, 0xA9E2F5, 4_000, nil)
        case .chill: style = (0x138A86, 0xA6F0E6, 5_000, nil)
        case .commuting: style = (0x17855F, 0xA8EFD0, 2_400, nil)
        case .eatingCooking: style = (0xD9621A, 0xFFD3A8, 3_200, nil)
        case .evening: style = (0x2A3A8C, 0xB8C6FF, 6_000, nil)
        case .fitness: style = (0x8DB014, 0xEFFFA8, 2_000, nil)
        case .gaming: style = (0x239A2A, 0xB8FFB0, 6_000, nil)
        case .home: style = (0x0E8A6C, 0xA8F2DB, 4_000, nil)
        case .morning: style = (0xF08C1A, 0xFFE2A6, 5_000, nil)
        case .motivation: style = (0xC01E4A, 0xFFB3C6, 1_800, nil)
        case .outdoors: style = (0x4C8A1E, 0xD4F5A8, 6_000, nil)
        case .party: style = (0xC2287A, 0xFFC0E0, 3_000, nil)
        case .sleep: style = (0x26266E, 0xC2C6FF, 4_500, nil)
        case .social: style = (0xE0507A, 0xFFD0DE, 3_000, nil)
        case .sports: style = (0x1C6CD0, 0xB8D8FF, 3_000, nil)
        case .summertime: style = (0xFF8C00, 0xFFE6A8, 8_000, nil)
        case .holiday: style = (0xC62828, 0xFFC8C8, 8_000, nil)
        case .weekend: style = (0x7A3CC2, 0xE2CCFF, 2_400, nil)
        case .wellbeing: style = (0x36A98A, 0xC6F7E6, 5_000, nil)
        case .work: style = (0x3E63C9, 0xC4D2FF, 2_000, nil)
        }
        background = style.0
        stroke = style.1
        period = Double(style.2) / 1000
        eyebrowHex = style.3 ?? lerpHex(style.1, 0xFFFFFF, 0.35)
    }
}

/// A mood's artwork. `square` is a Find Your Mood tile, where the emblem sits
/// in the middle; otherwise it's a tall card and keeps above the caption.
struct MoodArt: View {
    let mood: TopPickMood
    var square = false
    /// Drawn at rest, and never asks for a frame.
    var still = false

    var body: some View {
        let style = MoodStyle(mood)
        LoopCanvas(period: style.period, still: still ? Double(stillPhase) : nil) { context, size, phase in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(argb(style.background)))
            let w = size.width, h = size.height
            let frame: EmblemFrame
            if square {
                let side = w * 0.70
                frame = EmblemFrame(left: (w - side) / 2, top: (h - side) / 2, side: side)
            } else {
                // Most of the width, but never down into the caption.
                let side = min(w * 0.84, h * 0.62)
                frame = EmblemFrame(left: (w - side) / 2, top: h * 0.37 - side / 2, side: side)
            }
            Emblem.draw(mood, in: &context, frame: frame, phase: phase, color: argb(style.stroke),
                        width: square ? 2 : 2.5)
        }
    }

    /// Where the emblem holds still: its start, but for the two only part-way drawn there.
    private var stillPhase: CGFloat {
        switch mood {
        case .fitness: return 0.55
        case .work: return 0.6
        default: return 0
        }
    }
}

/// The emblem's square, in card points; `x` and `y` take shares of its side.
struct EmblemFrame {
    var left: CGFloat
    var top: CGFloat
    var side: CGFloat

    func x(_ f: CGFloat) -> CGFloat { left + side * f }
    func y(_ f: CGFloat) -> CGFloat { top + side * f }
    func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: self.x(x), y: self.y(y)) }
    var center: CGPoint { at(0.5, 0.5) }
}

private enum Emblem {
    // swiftlint:disable:next function_body_length cyclomatic_complexity
    static func draw(_ mood: TopPickMood, in context: inout GraphicsContext, frame f: EmblemFrame,
                     phase: CGFloat, color: Color, width: CGFloat) {
        let side = f.side
        let style = StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round)
        let ctx = context
        func stroke(_ path: Path, _ alpha: CGFloat = 1, in target: GraphicsContext? = nil) {
            (target ?? ctx).stroke(path, with: .color(color.opacity(Double(max(0, min(1, alpha))))), style: style)
        }
        func line(_ a: CGPoint, _ b: CGPoint, _ alpha: CGFloat = 1, in target: GraphicsContext? = nil) {
            var path = Path()
            path.move(to: a)
            path.addLine(to: b)
            stroke(path, alpha, in: target)
        }
        func circle(_ center: CGPoint, _ r: CGFloat, _ alpha: CGFloat = 1, in target: GraphicsContext? = nil) {
            stroke(Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)), alpha, in: target)
        }
        func around(_ pivot: CGPoint, degrees: CGFloat = 0, scale: CGFloat = 1, _ base: GraphicsContext? = nil) -> GraphicsContext {
            var c = base ?? ctx
            c.translateBy(x: pivot.x, y: pivot.y)
            if degrees != 0 { c.rotate(by: .degrees(Double(degrees))) }
            if scale != 1 { c.scaleBy(x: scale, y: scale) }
            c.translateBy(x: -pivot.x, y: -pivot.y)
            return c
        }
        func polyline(_ points: [(CGFloat, CGFloat)], close: Bool = false) -> Path {
            var path = Path()
            for (index, point) in points.enumerated() {
                if index == 0 { path.move(to: f.at(point.0, point.1)) } else { path.addLine(to: f.at(point.0, point.1)) }
            }
            if close { path.closeSubpath() }
            return path
        }
        func clipped(_ rect: CGRect, _ base: GraphicsContext? = nil) -> GraphicsContext {
            var c = base ?? ctx
            c.clip(to: Path(rect))
            return c
        }

        switch mood {
        case .energy:
            let bolt = Shapes.bolt(f)
            // Every loop an echo jumps out to either side of the bolt and fades, like a strobe.
            let t = (phase - 0.28) / 0.26
            let flash = (0...1).contains(t) ? sin(.pi * t) : 0
            if flash > 0 {
                var right = ctx
                right.translateBy(x: side * 0.07 * flash, y: 0)
                stroke(bolt, 0.55 * flash, in: right)
                var left = ctx
                left.translateBy(x: -side * 0.05 * flash, y: 0)
                stroke(bolt, 0.35 * flash, in: left)
            }
            stroke(bolt)
        case .relax:
            // Three stones, balanced and swaying a little out of step.
            let stones: [(CGFloat, CGFloat, CGFloat)] = [(0.17, 0.44, 0.18), (0.38, 0.68, 0.28), (0.66, 0.84, 0.36)]
            for (index, stone) in stones.enumerated() {
                let sway = wave(phase, CGFloat(index) * 0.22)
                let center = CGPoint(x: f.x(0.5 + 0.015 * sway), y: f.y(stone.0))
                let oval = Path(ellipseIn: CGRect(x: center.x - side * stone.1 / 2, y: center.y - side * stone.2 / 2,
                                                  width: side * stone.1, height: side * stone.2))
                stroke(oval, in: around(center, degrees: 4 * sway))
            }
        case .feelingBlue:
            // Whole, then unwinding from the top, then drawn back in.
            let spiral = Shapes.spiral(f)
            let from: CGFloat, to: CGFloat
            if phase < 0.35 {
                from = 0; to = 1
            } else if phase < 0.8 {
                from = easeInOut((phase - 0.35) / 0.45); to = 1
            } else {
                from = 0; to = easeInOut((phase - 0.8) / 0.2)
            }
            if to > from { stroke(spiral.trimmedPath(from: from, to: to)) }
        case .feelGood:
            let pulse = 0.9 + 0.1 * (0.5 + 0.5 * cos(tau * phase))
            stroke(Shapes.star(f), in: around(f.center, degrees: 8 * wave(phase, 0), scale: pulse))
        case .focus:
            // Rings drawn in toward the centre.
            for i in 0..<4 {
                let share = (CGFloat(i) + 1 - phase) / 4
                circle(f.center, side * 0.5 * share, edgeFade(share))
            }
        case .heartbreak:
            let dash = side * 0.075, gap = side * 0.055
            let dashed = StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round,
                                     dash: [dash, gap], dashPhase: -phase * (dash + gap) * 2)
            ctx.stroke(Shapes.heart(f), with: .color(color), style: dashed)
        case .love:
            // Lub-dub: two quick swells, then rest.
            func bump(_ at: CGFloat) -> CGFloat {
                let d = (phase - at) / 0.06
                return exp(-d * d)
            }
            let beat = 1 + 0.07 * (bump(0.15) + 0.7 * bump(0.38))
            stroke(Shapes.heart(f), in: around(f.center, scale: beat))
        case .afterHours:
            stroke(Shapes.crescent(f, 0.42, 0.52, 0.34))
            let sparkles: [(CGFloat, CGFloat, CGFloat)] = [(0.80, 0.22, 0.07), (0.86, 0.58, 0.05), (0.68, 0.82, 0.04)]
            for (index, s) in sparkles.enumerated() {
                let twinkle = 0.25 + 0.75 * (0.5 + 0.5 * wave(phase, CGFloat(index) / 3))
                stroke(Shapes.sparkle(f.at(s.0, s.1), side * s.2), twinkle)
            }
        case .aloneTime:
            // A drop's ripples spreading out across still water.
            let center = f.at(0.5, 0.55)
            for i in 0..<4 {
                let share = (CGFloat(i) + phase) / 4
                let rx = side * 0.5 * share
                stroke(Path(ellipseIn: CGRect(x: center.x - rx, y: center.y - rx * 0.42, width: rx * 2, height: rx * 0.84)),
                       edgeFade(share))
            }
        case .chill:
            // Three waves rolling slowly sideways.
            let c = clipped(CGRect(x: f.left, y: f.top, width: side, height: side))
            for (row, y) in [CGFloat(0.32), 0.5, 0.68].enumerated() {
                var path = Path()
                for k in 0...80 {
                    let u = CGFloat(k) / 80
                    let py = y + 0.05 * sin(tau * (u / 0.33 - phase - CGFloat(row) * 0.15))
                    let point = f.at(u, py)
                    if k == 0 { path.move(to: point) } else { path.addLine(to: point) }
                }
                stroke(path, in: c)
            }
        case .commuting:
            // A road to the horizon, its centre line rushing toward you.
            line(f.at(0.06, 0.95), f.at(0.44, 0.14))
            line(f.at(0.94, 0.95), f.at(0.56, 0.14))
            line(f.at(0.15, 0.14), f.at(0.85, 0.14))
            for k in 0..<5 {
                let u = (CGFloat(k) / 5 + phase).truncatingRemainder(dividingBy: 1)
                let y0 = 0.18 + 0.77 * u * u
                let y1 = min(y0 + 0.02 + 0.08 * u, 0.95)
                line(f.at(0.5, y0), f.at(0.5, y1), edgeFade(u))
            }
        case .eatingCooking:
            // A bowl with steam curling up off it.
            var bowl = Path()
            Shapes.arc(&bowl, CGRect(x: f.x(0.12), y: f.y(0.25), width: side * 0.76, height: side * 0.70), 0, 180, move: true)
            stroke(bowl)
            line(f.at(0.05, 0.6), f.at(0.95, 0.6))
            for (index, x) in [CGFloat(0.36), 0.5, 0.64].enumerated() {
                let rise = (phase + CGFloat(index) / 3).truncatingRemainder(dividingBy: 1)
                var path = Path()
                for k in 0...30 {
                    let u = CGFloat(k) / 30
                    let point = f.at(x + 0.035 * sin(tau * (u * 1.2 + rise)), 0.5 - 0.3 * u - 0.1 * rise)
                    if k == 0 { path.move(to: point) } else { path.addLine(to: point) }
                }
                stroke(path, sin(.pi * rise))
            }
        case .evening:
            // The sun sinking behind the horizon and rising back.
            let horizon: CGFloat = 0.62
            let sink = 0.1 * (0.5 - 0.5 * cos(tau * phase))
            let sky = clipped(CGRect(x: f.left - side, y: f.top - side, width: side * 3, height: side * (1 + horizon)))
            circle(f.at(0.5, horizon - 0.02 + sink), side * 0.26, in: sky)
            line(f.at(0.04, horizon), f.at(0.96, horizon))
            line(f.at(0.2, horizon + 0.11), f.at(0.8, horizon + 0.11))
            line(f.at(0.36, horizon + 0.22), f.at(0.64, horizon + 0.22))
        case .fitness:
            // A heartbeat trace, a bright pulse running along it.
            let trace = polyline([(0, 0.55), (0.28, 0.55), (0.36, 0.42), (0.44, 0.76), (0.52, 0.18), (0.6, 0.84),
                                  (0.67, 0.55), (1, 0.55)])
            stroke(trace, 0.3)
            let head = phase * 1.4
            let from = max(head - 0.45, 0), to = min(head, 1)
            if to > from { stroke(trace.trimmedPath(from: from, to: to)) }
        case .gaming:
            // Squares inside squares, turning against each other.
            for (index, size) in [CGFloat(0.9), 0.62, 0.34].enumerated() {
                let turn = (index % 2 == 0 ? 1 : -1) * phase * 90
                let square = Path(CGRect(x: f.x(0.5 - size / 2), y: f.y(0.5 - size / 2), width: side * size, height: side * size))
                stroke(square, in: around(f.center, degrees: turn))
            }
        case .home:
            stroke(polyline([(0.5, 0.1), (0.94, 0.5), (0.82, 0.5), (0.82, 0.92), (0.18, 0.92), (0.18, 0.5), (0.06, 0.5)],
                            close: true))
            stroke(Path(CGRect(x: f.x(0.41), y: f.y(0.66), width: side * 0.18, height: side * 0.26)))
            // A lamp coming on and off in the window.
            let glow = 0.5 + 0.5 * wave(phase, 0)
            let window = Path(CGRect(x: f.x(0.27), y: f.y(0.56), width: side * 0.1, height: side * 0.1))
            ctx.fill(window, with: .color(color.opacity(Double(0.15 + 0.45 * glow))))
            stroke(window)
        case .morning:
            // The sun coming up, its rays turning.
            let horizon: CGFloat = 0.72
            let sun = f.at(0.5, horizon - 0.03 - 0.05 * (0.5 + 0.5 * wave(phase, 0)))
            let sky = clipped(CGRect(x: f.left - side, y: f.top - side, width: side * 3, height: side * (1 + horizon)))
            circle(sun, side * 0.2, in: sky)
            for k in 0..<9 {
                let angle = .pi + (CGFloat(k) + 0.5) * .pi / 9 + phase * 0.35
                line(CGPoint(x: sun.x + side * 0.28 * cos(angle), y: sun.y + side * 0.28 * sin(angle)),
                     CGPoint(x: sun.x + side * 0.38 * cos(angle), y: sun.y + side * 0.38 * sin(angle)), in: sky)
            }
            line(f.at(0.04, horizon), f.at(0.96, horizon))
        case .motivation:
            // Chevrons climbing up and out of the frame.
            for k in 0..<3 {
                let u = (CGFloat(k) / 3 + phase).truncatingRemainder(dividingBy: 1)
                let y = 0.82 - 0.66 * u
                stroke(polyline([(0.22, y + 0.17), (0.5, y), (0.78, y + 0.17)]), sin(.pi * u))
            }
        case .outdoors:
            stroke(polyline([(0.02, 0.86), (0.36, 0.36), (0.55, 0.62), (0.7, 0.44), (0.98, 0.86)]))
            line(f.at(0.02, 0.86), f.at(0.98, 0.86))
            circle(f.at(0.78 + 0.02 * wave(phase, 0.25), 0.2 + 0.02 * wave(phase, 0)), side * 0.09)
        case .party:
            // Confetti stars, spinning and popping.
            let stars: [(CGFloat, CGFloat, CGFloat)] = [(0.24, 0.24, 0.14), (0.72, 0.18, 0.11), (0.52, 0.5, 0.17),
                                                        (0.2, 0.72, 0.1), (0.8, 0.66, 0.13), (0.56, 0.88, 0.08)]
            for (index, s) in stars.enumerated() {
                let pop = 0.85 + 0.15 * wave(phase, CGFloat(index) / 6)
                let spin = (index % 2 == 0 ? 1 : -1) * phase * 360
                let center = f.at(s.0, s.1)
                stroke(Shapes.fivePointStar(center, side * s.2), in: around(center, degrees: spin, scale: pop))
            }
        case .sleep:
            // A closed eye, breathing.
            let breath = 1 + 0.04 * wave(phase, 0)
            let c = around(f.center, scale: breath)
            var lid = Path()
            Shapes.arc(&lid, CGRect(x: f.x(0.12), y: f.y(0.2), width: side * 0.76, height: side * 0.46), 10, 160, move: true)
            stroke(lid, in: c)
            for k in 0..<5 {
                let angle = (30 + CGFloat(k) * 30) * .pi / 180
                let base = CGPoint(x: f.x(0.5 + 0.38 * cos(angle)), y: f.y(0.43 + 0.23 * sin(angle)))
                line(base, CGPoint(x: base.x + side * 0.08 * cos(angle), y: base.y + side * 0.1 * sin(angle)), in: c)
            }
        case .social:
            // Two circles drifting together and apart.
            let gap = 0.12 + 0.07 * wave(phase, 0)
            circle(f.at(0.5 - gap, 0.5), side * 0.27)
            circle(f.at(0.5 + gap, 0.5), side * 0.27)
        case .sports:
            // A ball, spinning.
            let r = side * 0.44
            let center = f.center
            circle(center, r)
            var inside = ctx
            inside.clip(to: Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)))
            let spun = around(center, degrees: phase * 360, inside)
            circle(CGPoint(x: center.x - r * 1.25, y: center.y), r * 0.95, in: spun)
            circle(CGPoint(x: center.x + r * 1.25, y: center.y), r * 0.95, in: spun)
        case .summertime:
            circle(f.center, side * 0.22)
            let c = around(f.center, degrees: phase * 30)
            for k in 0..<12 {
                let angle = CGFloat(k) * tau / 12
                line(CGPoint(x: f.center.x + side * 0.31 * cos(angle), y: f.center.y + side * 0.31 * sin(angle)),
                     CGPoint(x: f.center.x + side * 0.46 * cos(angle), y: f.center.y + side * 0.46 * sin(angle)), in: c)
            }
        case .holiday:
            // A snowflake, turning.
            let c = around(f.center, degrees: phase * 60)
            for k in 0..<6 {
                let angle = CGFloat(k) * tau / 6
                func point(_ d: CGFloat) -> CGPoint {
                    CGPoint(x: f.center.x + side * d * cos(angle), y: f.center.y + side * d * sin(angle))
                }
                line(f.center, point(0.46), in: c)
                for d in [CGFloat(0.22), 0.34] {
                    let base = point(d)
                    for turn in [CGFloat(-0.785), 0.785] {
                        let a = angle + turn
                        line(base, CGPoint(x: base.x + side * 0.1 * cos(a), y: base.y + side * 0.1 * sin(a)), in: c)
                    }
                }
            }
        case .weekend:
            // A record spinning.
            circle(f.center, side * 0.46)
            circle(f.center, side * 0.16)
            let dot = side * 0.025
            ctx.fill(Path(ellipseIn: CGRect(x: f.center.x - dot, y: f.center.y - dot, width: dot * 2, height: dot * 2)),
                     with: .color(color))
            let c = around(f.center, degrees: phase * 360)
            for r in [CGFloat(0.36), 0.27] {
                let box = CGRect(x: f.center.x - side * r, y: f.center.y - side * r, width: side * r * 2, height: side * r * 2)
                var a = Path()
                Shapes.arc(&a, box, 200, 70, move: true)
                stroke(a, in: c)
                var b = Path()
                Shapes.arc(&b, box, 20, 70, move: true)
                stroke(b, in: c)
            }
        case .wellbeing:
            // A lotus, its petals opening with each breath.
            let open = 0.85 + 0.15 * wave(phase, 0)
            let base = f.at(0.5, 0.84)
            for angle in [CGFloat(-62), -31, 0, 31, 62] {
                var petal = Path()
                petal.move(to: base)
                petal.addQuadCurve(to: f.at(0.5, 0.14 + (1 - open) * 0.3), control: f.at(0.66, 0.52))
                petal.addQuadCurve(to: base, control: f.at(0.34, 0.52))
                stroke(petal, in: around(base, degrees: angle * open))
            }
        case .work:
            // A laptop, a line of text being typed and the cursor blinking.
            stroke(Path(roundedRect: CGRect(x: f.x(0.16), y: f.y(0.18), width: side * 0.68, height: side * 0.48),
                        cornerRadius: side * 0.03))
            line(f.at(0.04, 0.78), f.at(0.96, 0.78))
            line(f.at(0.16, 0.66), f.at(0.04, 0.78))
            line(f.at(0.84, 0.66), f.at(0.96, 0.78))
            let typed = 0.28 + 0.36 * min(phase * 1.25, 1)
            line(f.at(0.28, 0.36), f.at(0.64, 0.36))
            line(f.at(0.28, 0.48), f.at(typed, 0.48))
            if Int(phase * 4) % 2 == 0 {
                line(f.at(typed + 0.04, 0.43), f.at(typed + 0.04, 0.53))
            }
        }
    }

    /// Fades a ring in at the outer edge and out at the centre.
    static func edgeFade(_ share: CGFloat) -> CGFloat {
        let value: CGFloat
        if share > 0.85 { value = (1 - share) / 0.15 } else if share < 0.15 { value = share / 0.15 } else { value = 1 }
        return min(max(value, 0), 1)
    }

    static func easeInOut(_ t: CGFloat) -> CGFloat { 0.5 - 0.5 * cos(.pi * min(max(t, 0), 1)) }
}

private enum Shapes {
    /// Apple's slanted bolt, corner by corner off their artwork.
    static func bolt(_ f: EmblemFrame) -> Path {
        let points: [(CGFloat, CGFloat)] = [(0.486, 0.123), (0.886, 0.123), (0.532, 0.509), (0.877, 0.509),
                                            (0.114, 0.895), (0.409, 0.614), (0.105, 0.614)]
        var path = Path()
        for (index, p) in points.enumerated() {
            if index == 0 { path.move(to: f.at(p.0, p.1)) } else { path.addLine(to: f.at(p.0, p.1)) }
        }
        path.closeSubpath()
        return path
    }

    /// Four points joined by inward curves.
    static func star(_ f: EmblemFrame) -> Path {
        var path = Path()
        path.move(to: f.at(0.5, 0.06))
        path.addQuadCurve(to: f.at(0.94, 0.5), control: f.at(0.56, 0.44))
        path.addQuadCurve(to: f.at(0.5, 0.94), control: f.at(0.56, 0.56))
        path.addQuadCurve(to: f.at(0.06, 0.5), control: f.at(0.44, 0.56))
        path.addQuadCurve(to: f.at(0.5, 0.06), control: f.at(0.44, 0.44))
        path.closeSubpath()
        return path
    }

    /// The same four-pointed star, small, around `c`.
    static func sparkle(_ c: CGPoint, _ r: CGFloat) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: c.x, y: c.y - r))
        path.addQuadCurve(to: CGPoint(x: c.x + r, y: c.y), control: CGPoint(x: c.x + r * 0.12, y: c.y - r * 0.12))
        path.addQuadCurve(to: CGPoint(x: c.x, y: c.y + r), control: CGPoint(x: c.x + r * 0.12, y: c.y + r * 0.12))
        path.addQuadCurve(to: CGPoint(x: c.x - r, y: c.y), control: CGPoint(x: c.x - r * 0.12, y: c.y + r * 0.12))
        path.addQuadCurve(to: CGPoint(x: c.x, y: c.y - r), control: CGPoint(x: c.x - r * 0.12, y: c.y - r * 0.12))
        path.closeSubpath()
        return path
    }

    static func fivePointStar(_ c: CGPoint, _ r: CGFloat) -> Path {
        var path = Path()
        for i in 0..<10 {
            let radius = i % 2 == 0 ? r : r * 0.45
            let angle = CGFloat(i) * .pi / 5 - .pi / 2
            let point = CGPoint(x: c.x + radius * cos(angle), y: c.y + radius * sin(angle))
            if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        path.closeSubpath()
        return path
    }

    /// A crescent: a disc with a bite taken out of its upper right.
    static func crescent(_ f: EmblemFrame, _ cx: CGFloat, _ cy: CGFloat, _ r: CGFloat) -> Path {
        let discCenter = f.at(cx, cy), disc = f.side * r
        let biteCenter = f.at(cx + r * 0.5, cy - r * 0.3), bite = f.side * r * 0.88
        let discPath = Path(ellipseIn: CGRect(x: discCenter.x - disc, y: discCenter.y - disc, width: disc * 2, height: disc * 2))
        let bitePath = Path(ellipseIn: CGRect(x: biteCenter.x - bite, y: biteCenter.y - bite, width: bite * 2, height: bite * 2))
        return discPath.subtracting(bitePath)
    }

    /// Two round lobes and straight sides down to a point.
    static func heart(_ f: EmblemFrame) -> Path {
        let r: CGFloat = 0.24
        var path = Path()
        path.move(to: f.at(0.5, 0.92))
        path.addLine(to: f.at(0.28 - r * 0.707, 0.30 + r * 0.707))
        arc(&path, CGRect(x: f.x(0.28 - r), y: f.y(0.30 - r), width: f.side * r * 2, height: f.side * r * 2), 135, 195, move: false)
        arc(&path, CGRect(x: f.x(0.72 - r), y: f.y(0.30 - r), width: f.side * r * 2, height: f.side * r * 2), 210, 195, move: false)
        path.closeSubpath()
        return path
    }

    /// A coil that narrows as it falls, like Apple's Feeling Blue twister.
    static func spiral(_ f: EmblemFrame) -> Path {
        let turns: CGFloat = 5.5
        let steps = 320
        var path = Path()
        for k in 0...steps {
            let t = CGFloat(k) / CGFloat(steps)
            let angle = .pi + t * turns * tau
            let rx = 0.38 * (1 - 0.72 * t)
            let ry = 0.075 * (1 - 0.55 * t)
            let point = f.at(0.5 + rx * cos(angle), 0.10 + 0.78 * t + ry * sin(angle))
            if k == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        return path
    }

    /// An arc of the ellipse in `rect`, as Compose's arcTo: degrees from three
    /// o'clock, clockwise on screen; `move` starts a new figure, otherwise a
    /// line joins it to the current point.
    static func arc(_ path: inout Path, _ rect: CGRect, _ start: CGFloat, _ sweep: CGFloat, move: Bool) {
        let steps = max(8, Int(abs(sweep) / 4))
        for k in 0...steps {
            let angle = (start + sweep * CGFloat(k) / CGFloat(steps)) * .pi / 180
            let point = CGPoint(x: rect.midX + rect.width / 2 * cos(angle), y: rect.midY + rect.height / 2 * sin(angle))
            if k == 0 && (move || path.isEmpty) { path.move(to: point) } else { path.addLine(to: point) }
        }
    }
}

// MARK: - Featuring … & Similar Artists

struct CollagePalette {
    var top: UInt32
    var bottom: UInt32
    var eyebrowHex: UInt32
    var eyebrow: Color { argb(eyebrowHex) }

    private static let all: [CollagePalette] = [
        CollagePalette(top: 0x8F3F00, bottom: 0xFF6A0F, eyebrowHex: 0xFFC48A),
        CollagePalette(top: 0x2D8A20, bottom: 0x4FD22C, eyebrowHex: 0xCBFFA3),
        CollagePalette(top: 0x173E9E, bottom: 0x2F7BFF, eyebrowHex: 0xC0D8FF),
        CollagePalette(top: 0x4A1E99, bottom: 0x8A4BFF, eyebrowHex: 0xDCC8FF),
        CollagePalette(top: 0x0B6E6E, bottom: 0x14B8A6, eyebrowHex: 0xB5FFF3),
        CollagePalette(top: 0x8E1426, bottom: 0xF0364F, eyebrowHex: 0xFFC4CC),
    ]

    /// One per artist and the same one every day: the name's Java hash, as on Android.
    static func of(_ name: String) -> CollagePalette {
        var hash: Int32 = 0
        for unit in name.utf16 { hash = hash &* 31 &+ Int32(unit) }
        return all[Int(hash.magnitude % UInt32(all.count))]
    }
}

/// The artist in a large circle, with up to two related artists in smaller
/// ones beneath it, on a colour that brightens toward the caption.
private struct ArtistCollageArt: View {
    let images: [String]
    let palette: CollagePalette

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            // Centre x, centre y (as shares of the card) and diameter (of its width).
            let slots: [(CGFloat, CGFloat, CGFloat)] = {
                switch images.count {
                case 0: return []
                case 1: return [(0.5, 0.34, 0.66)]
                case 2: return [(0.40, 0.28, 0.60), (0.72, 0.52, 0.36)]
                default: return [(0.37, 0.257, 0.594), (0.76, 0.48, 0.333), (0.457, 0.608, 0.29)]
                }
            }()
            ZStack(alignment: .topLeading) {
                LinearGradient(colors: [argb(palette.top), argb(palette.bottom)], startPoint: .top, endPoint: .bottom)
                ForEach(Array(zip(slots, images).enumerated()), id: \.offset) { _, entry in
                    let slot = entry.0
                    let diameter = w * slot.2
                    RemoteImage(url: croppedAt(entry.1, slot.2 > 0.5 ? 720 : 480))
                        .frame(width: diameter, height: diameter)
                        .background(Color.black.opacity(0.18))
                        .clipShape(Circle())
                        .offset(x: w * slot.0 - diameter / 2, y: h * slot.1 - diameter / 2)
                }
            }
            .frame(width: w, height: h, alignment: .topLeading)
        }
    }
}

// MARK: - Find Your Mood

/// Apple Music's Find Your Mood shelf: its seven moods as square tiles, and
/// Show all on the heading for the activities as well.
struct FindYourMoodShelf: View {
    var onShowAll: () -> Void
    @EnvironmentObject private var player: PlayerModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHeader(title: "Trouvez votre humeur", showAll: onShowAll)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(TopPickMood.core) { mood in
                        MoodTile(mood: mood) { TopPickLauncher.playMood(mood, player: player) }
                            .frame(width: Theme.shelfCardWidth)
                    }
                }
                .scrollTargetLayout()
            }
            .contentMargins(.horizontal, Theme.gutter, for: .scrollContent)
            .scrollTargetBehavior(.viewAligned)
        }
        .padding(.bottom, 26)
    }
}

/// Every mood and activity, laid out as the Library's Show all grid, Apple's seven first.
struct MoodGridPage: View {
    @EnvironmentObject private var player: PlayerModel

    var body: some View {
        GeometryReader { geo in
            let grid = Theme.libraryGrid(geo.size.width - Theme.gutter * 2)
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(grid.cardWidth), spacing: Theme.libraryGridSpacing,
                                                             alignment: .top), count: grid.columns),
                          spacing: 20) {
                    ForEach(TopPickMood.allCases) { mood in
                        MoodTile(mood: mood) { TopPickLauncher.playMood(mood, player: player) }
                    }
                }
                .padding(.horizontal, Theme.gutter)
                .padding(.vertical, 8)
            }
        }
        .background(Theme.background)
        .navigationTitle("Trouvez votre humeur")
        .miniPlayerInset()
    }
}

/// A mood's square tile and its name under it, sized like a shelf card.
struct MoodTile: View {
    let mood: TopPickMood
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 0) {
                ZStack(alignment: .topTrailing) {
                    // Still: the motion is Top Picks' own, one card at a time.
                    MoodArt(mood: mood, square: true, still: true)
                    BitChordMark()
                        .fill(.white)
                        .frame(width: 11 * BitChordMark.aspect, height: 11)
                        .padding(.top, 8)
                        .padding(.trailing, 8)
                }
                .aspectRatio(1, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .thumbnailBorder(cornerRadius: 12)
                Spacer().frame(height: 10)
                Text(mood.title)
                    .font(Typo.titleMedium)
                    .foregroundStyle(Theme.onBackground)
                    .lineLimit(1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
