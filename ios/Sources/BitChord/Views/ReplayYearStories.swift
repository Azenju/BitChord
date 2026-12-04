import SwiftUI
import UIKit

// The Replay year story (ReplayYearStories.kt, ReplayYearSlides.kt): the year
// told as a run of loud, animated cards, each scored with the best part of a
// song that belongs to it. One clock per card drives every animation on it and
// the progress bar both, so holding the card freezes the scene and the audio
// together.

// MARK: Covers

/// The story's artwork, fetched once when it opens so every card (and the
/// picture a card is shared as) draws its covers at once.
@MainActor
final class YearCovers: ObservableObject {
    @Published private(set) var images: [URL: UIImage] = [:]
    private var asked = Set<URL>()

    func image(_ url: URL?) -> UIImage? {
        guard let url else { return nil }
        return images[url]
    }

    func load(_ urls: [URL]) async {
        let fresh = urls.filter { !asked.contains($0) }
        asked.formUnion(fresh)
        guard !fresh.isEmpty else { return }
        let got = await withTaskGroup(of: (URL, UIImage?).self, returning: [(URL, UIImage)].self) { group in
            for url in fresh {
                group.addTask {
                    let image = await ArtPalette.image(for: url)
                    return (url, image)
                }
            }
            var out: [(URL, UIImage)] = []
            for await pair in group {
                if let image = pair.1 { out.append((pair.0, image)) }
            }
            return out
        }
        var next = images
        for pair in got { next[pair.0] = pair.1 }
        images = next
    }
}

/// YouTube artwork asked for at `px` square, as the card draws it.
func yearArtwork(_ url: URL?, _ px: Int) -> URL? {
    guard let url else { return nil }
    let text = url.absoluteString
    guard let range = text.range(of: #"=w\d+-h\d+"#, options: .regularExpression) else { return url }
    return URL(string: text.replacingCharacters(in: range, with: "=w\(px)-h\(px)")) ?? url
}

private let cardArtPx = 544
private let headerArtPx = 1200

/// A cover or a face on a card (Cover): the picture, or the name's initial on a
/// colour, or a blank tile.
struct YearCover: View {
    let url: URL?
    let fallback: String
    let size: CGFloat
    var circular = false
    var corner: CGFloat = 6
    var elevated = false
    var px = cardArtPx
    @EnvironmentObject private var covers: YearCovers

    var body: some View {
        let radius: CGFloat = circular ? size / 2 : corner
        picture
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .shadow(color: .black.opacity(elevated ? 0.45 : 0), radius: elevated ? 18 : 0, x: 0, y: elevated ? 8 : 0)
    }

    @ViewBuilder private var picture: some View {
        if let image = covers.image(yearArtwork(url, px)) {
            Image(uiImage: image).resizable().scaledToFill()
        } else if !fallback.isEmpty {
            InitialTile(text: fallback)
        } else {
            Color.white.opacity(0.10)
        }
    }
}

// MARK: Colour

extension MeshPalette {
    /// The same colours turned `degrees` round the colour wheel.
    func rotated(_ degrees: Double) -> MeshPalette {
        guard degrees != 0 else { return self }
        return MeshPalette(colors: colors.map { color in
            let hsl = color.hsl
            return Color(h: (hsl.h + degrees).truncatingRemainder(dividingBy: 360), s: hsl.s, l: hsl.l)
        })
    }
}

private func colourfulness(_ color: Color) -> Double {
    let hsl = color.hsl
    return hsl.s * (1 - abs(hsl.l - 0.5))
}

/// The card's highlight: the most colourful of its mesh colours, lifted until
/// it reads against the darkened backdrop (accentOf).
func yearAccent(_ palette: MeshPalette) -> Color {
    guard let best = palette.colors.max(by: { colourfulness($0) < colourfulness($1) }) else { return .white }
    let hsl = best.hsl
    return Color(h: hsl.h, s: max(hsl.s, 0.55), l: 0.72)
}

func yearConfetti(_ palette: MeshPalette) -> [Color] {
    palette.colors.map { color -> Color in
        let hsl = color.hsl
        return Color(h: hsl.h, s: max(hsl.s, 0.6), l: 0.68)
    } + [Color.white]
}

// MARK: Type

private extension Text {
    /// The big heavy type the reveals are set in.
    func yearHuge(_ size: CGFloat, tracking: CGFloat = -3) -> Text {
        font(.system(size: size, weight: .black)).tracking(tracking)
    }

    func yearDetail(_ size: CGFloat = 19, weight: Font.Weight = .semibold) -> Text {
        font(.system(size: size, weight: weight))
    }
}

private func capitalised(_ text: String) -> String {
    text.prefix(1).uppercased() + text.dropFirst()
}

/// A line that sets a card up, arriving word by word.
private struct SetupLine: View {
    let text: String
    var start = 120
    let clock: SlideClock

    var body: some View {
        KineticText(runs: [KineticText.Run(text: text, bold: true)], start: start, size: 30, lineHeight: 34, clock: clock)
    }
}

// MARK: The story

/// The year story, full screen over everything (ReplayYearStories).
struct ReplayYearStoriesView: View {
    let year: ReplayYear

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("replayYear.muted") private var muted = false
    @StateObject private var covers = YearCovers()
    @StateObject private var player = YearClipPlayer()

    @State private var index = 0
    @State private var forward = true
    @State private var ready = false
    @State private var held = false
    @State private var pressBegan: Date?
    @State private var sharing = false
    @State private var elapsedBase: Double = 0
    @State private var runStart: Date?
    @State private var beats = HapticBeats()
    @State private var starts: [String: Int] = [:]
    @State private var palettes: [YearSlide: MeshPalette] = [:]
    @State private var closed = false

    /// How long a card holds before moving on. About the length of a chorus.
    static let pageMs = 15_000.0
    private static let buildMin = 1.2
    private static let buildMax = 2.5
    private static let primeAfterNs: UInt64 = 1_200_000_000
    private static let snapLeadMs = 250
    private static let swipe: CGFloat = 60
    private static let backZone: CGFloat = 0.32
    private static let aspect: CGFloat = 9.0 / 16.0

    private var slides: [YearSlide] { year.slides }
    private var slide: YearSlide { slides[min(max(index, 0), slides.count - 1)] }
    private var running: Bool { ready && !held && !sharing && scenePhase == .active }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            GeometryReader { proxy in
                let size = fitted(proxy.size)
                card(size)
                    .frame(width: size.width, height: size.height)
                    .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
            }
        }
        .environmentObject(covers)
        .environment(\.colorScheme, .dark)
        .sheet(isPresented: $sharing) {
            YearShareSheet(year: year, slide: slide, palette: palette(slide))
                .environmentObject(covers)
        }
        .task { await build() }
        .task(id: ready) { await tick() }
        .task(id: ready ? index : -1) { await score() }
        .onChange(of: running, initial: true) { _, on in
            if on {
                if runStart == nil { runStart = Date() }
            } else if let began = runStart {
                elapsedBase += Date().timeIntervalSince(began) * 1000
                runStart = nil
            }
        }
        .onChange(of: held || sharing || scenePhase != .active, initial: true) { _, holding in
            player.hold(holding)
        }
        .onChange(of: muted, initial: true) { _, value in player.muted = value }
        .onDisappear { player.release() }
    }

    /// The fixed 9:16 card, as large as fits (StoryFrame).
    private func fitted(_ space: CGSize) -> CGSize {
        guard space.width > 0, space.height > 0 else { return space }
        if space.width / space.height < Self.aspect {
            return CGSize(width: space.width, height: space.width / Self.aspect)
        }
        return CGSize(width: space.height * Self.aspect, height: space.height)
    }

    private func card(_ size: CGSize) -> some View {
        ZStack {
            Color(hex: 0x17171A)
            YearBackdrop(palette: palette(slide))
            TimelineView(.animation(minimumInterval: nil, paused: !running)) { context in
                let now = elapsed(at: context.date)
                ZStack {
                    if ready {
                        ForEach([index], id: \.self) { shown in
                            YearSlideView(slide: slides[shown], year: year, palette: palette(slides[shown]),
                                          clock: SlideClock(elapsed: now, reduceMotion: reduceMotion, beats: beats))
                                .transition(transition(slides[shown], size: size))
                        }
                    } else {
                        YearBuilding()
                    }
                    Color.clear
                        .contentShape(Rectangle())
                        .gesture(press(width: size.width))
                    YearChrome(year: year.year, count: slides.count, current: index,
                               progress: ready ? min(now / Self.pageMs, 1) : 0, muted: muted,
                               onMute: { muted.toggle() }, onClose: { close() })
                }
            }
            if ready {
                Button { sharing = true } label: {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(Color.white.opacity(0.18), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Partager mon Replay")
                .padding(.trailing, 20)
                .padding(.bottom, 18)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            }
        }
        .clipped()
    }

    // MARK: Clock

    private func elapsed(at now: Date) -> Double {
        elapsedBase + (runStart.map { now.timeIntervalSince($0) * 1000 } ?? 0)
    }

    private func goTo(_ target: Int) {
        guard slides.indices.contains(target), target != index else { return }
        // Reset in the same update the card changes, so the new card's clock starts at zero.
        elapsedBase = 0
        runStart = running ? Date() : nil
        beats = HapticBeats()
        forward = target > index
        withAnimation(reduceMotion ? .easeInOut(duration: 0.22) : .easeOut(duration: 0.42)) { index = target }
    }

    private func step(_ ahead: Bool) {
        if ahead && index == slides.count - 1 {
            close()
            return
        }
        goTo(index + (ahead ? 1 : -1))
    }

    private func close() {
        guard !closed else { return }
        closed = true
        player.release()
        dismiss()
    }

    /// Strikes the card's haptics as its clock passes each one, and turns the
    /// card when its time is up.
    private func tick() async {
        guard ready else { return }
        var last = -1.0
        var shown = index
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 16_000_000)
            if Task.isCancelled || closed { return }
            if shown != index {
                shown = index
                last = -1
            }
            let now = elapsed(at: Date())
            if let hit = beats.strongest(after: last, until: now), !(reduceMotion && hit == .tick) { hit.play() }
            last = now
            if now >= Self.pageMs { step(true) }
        }
    }

    /// Hold, tap a side to step, or swipe.
    private func press(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { _ in
                if pressBegan == nil {
                    pressBegan = Date()
                    held = true
                }
            }
            .onEnded { value in
                let began = pressBegan ?? Date()
                pressBegan = nil
                held = false
                guard ready else { return }
                let dx = value.translation.width
                if abs(dx) > Self.swipe {
                    step(dx < 0)
                    return
                }
                let moved = hypot(value.translation.width, value.translation.height)
                if moved < 12 && Date().timeIntervalSince(began) < 0.4 {
                    step(value.location.x >= width * Self.backZone)
                }
            }
    }

    /// Not one slide for all of them: the run alternates between zooming
    /// through, rising up and sweeping across.
    private func transition(_ slide: YearSlide, size: CGSize) -> AnyTransition {
        if reduceMotion { return .opacity }
        switch slide.rawValue % 3 {
        case 0:
            return .asymmetric(
                insertion: .scale(scale: forward ? 0.82 : 1.18).combined(with: .opacity),
                removal: .scale(scale: forward ? 1.2 : 0.85).combined(with: .opacity)
            )
        case 1:
            return .asymmetric(
                insertion: .offset(y: forward ? size.height / 2 : -size.height / 2).combined(with: .opacity),
                removal: .offset(y: forward ? -size.height / 4 : size.height / 4).combined(with: .opacity)
            )
        default:
            return .asymmetric(
                insertion: .move(edge: forward ? .trailing : .leading).combined(with: .opacity),
                removal: .offset(x: forward ? -size.width / 3 : size.width / 3).combined(with: .opacity)
            )
        }
    }

    // MARK: Colour

    private func artworkURL(_ slide: YearSlide) -> URL? {
        year.clips[slide]?.thumbnailURL ?? year.data.summary.songs.first?.song.thumbnailURL
    }

    private func palette(_ slide: YearSlide) -> MeshPalette {
        palettes[slide] ?? MeshPalette.fallback.rotated(slide.hue)
    }

    private func loadPalettes() async {
        var known: [URL: MeshPalette] = [:]
        var next: [YearSlide: MeshPalette] = [:]
        for slide in slides {
            let url = artworkURL(slide)
            var base = MeshPalette.fallback
            if let url, let hit = known[url] {
                base = hit
            } else {
                base = await MeshPalette.load(url)
                if let url { known[url] = base }
            }
            next[slide] = base.rotated(slide.hue)
            if slide == slides.first { palettes = next }
        }
        palettes = next
    }

    // MARK: Sound

    /// Every card's best part looked up, three at a time and in the order the
    /// cards are told; the story waits for the opening card's, or 2.5 s, behind
    /// a short "building" screen.
    private func build() async {
        guard !ready else { return }
        PlayerModel.shared.pause()
        let began = Date()
        let artwork = artworkToLoad()
        Task { @MainActor in await covers.load(artwork) }
        Task { @MainActor in await loadPalettes() }
        var seen = Set<String>()
        let songs = slides.compactMap { year.clips[$0] }.filter { seen.insert($0.videoId).inserted }
        Task { @MainActor in await lookUp(songs) }

        let first = slides.first.flatMap { year.clips[$0] }
        while let first, starts[first.videoId] == nil, Date().timeIntervalSince(began) < Self.buildMax {
            try? await Task.sleep(nanoseconds: 50_000_000)
            if Task.isCancelled { return }
        }
        if let opening = slides.first { player.prime(clip(opening)) }
        let left = Self.buildMin - Date().timeIntervalSince(began)
        if left > 0 { try? await Task.sleep(nanoseconds: UInt64(left * 1_000_000_000)) }
        if Task.isCancelled { return }
        ready = true
    }

    private func lookUp(_ songs: [Song]) async {
        var queue = songs[...]
        while !queue.isEmpty {
            let batch = Array(queue.prefix(3))
            queue = queue.dropFirst(3)
            let found = await withTaskGroup(of: (String, Int).self, returning: [(String, Int)].self) { group in
                for song in batch {
                    let id = song.videoId
                    let durationMs = Int((song.durationSeconds ?? 0) * 1000)
                    group.addTask {
                        let heat = await BestPart.heatmap(for: id)
                        return (id, BestPart.pick(heat, lines: [], durationMs: durationMs).startMs)
                    }
                }
                var out: [(String, Int)] = []
                for await pair in group { out.append(pair) }
                return out
            }
            for pair in found { starts[pair.0] = pair.1 }
        }
    }

    /// The clip for `slide`, started early enough that the chorus's first word
    /// lands on the card's reveal.
    private func clip(_ slide: YearSlide) -> YearClipPlayer.Clip? {
        guard let song = year.clips[slide] else { return nil }
        let best = starts[song.videoId] ?? BestPart.fallbackMs(Int((song.durationSeconds ?? 0) * 1000))
        return player.clip(for: song, startMs: max(0, best + Self.snapLeadMs - slide.revealAtMs))
    }

    /// The card's clip, then the next card's loaded while this one plays.
    private func score() async {
        guard ready, !closed else { return }
        let shown = index
        player.play(clip(slides[shown]))
        guard shown + 1 < slides.count else { return }
        try? await Task.sleep(nanoseconds: Self.primeAfterNs)
        if Task.isCancelled { return }
        player.prime(clip(slides[shown + 1]))
    }

    private func artworkToLoad() -> [URL] {
        let summary = year.data.summary
        var small: [URL?] = YearCoverWall.art(year).map { Optional($0) }
        small += summary.artists.prefix(5).map(\.artworkURL)
        small += summary.songs.prefix(5).map(\.song.thumbnailURL)
        small += summary.albums.prefix(5).map(\.artworkURL)
        small += year.data.monthTops.map(\.song.song.thumbnailURL)
        small.append(year.data.busiestDaySong?.thumbnailURL)
        let large: [URL?] = [summary.artists.first?.artworkURL, summary.songs.first?.song.thumbnailURL]
        var seen = Set<URL>()
        let all = small.compactMap { yearArtwork($0, cardArtPx) } + large.compactMap { yearArtwork($0, headerArtPx) }
        return all.filter { seen.insert($0).inserted }
    }
}

// MARK: Chrome and backdrop

/// The cross, the progress segments and the name, with a mute button beside
/// the cross since this story has a soundtrack (YearChrome).
struct YearChrome: View {
    let year: Int
    let count: Int
    let current: Int
    let progress: Double
    let muted: Bool
    var still = false
    var onMute: () -> Void = {}
    var onClose: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                chromeButton(muted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                             label: muted ? "Réactiver le son de la story" : "Couper le son de la story", action: onMute)
                chromeButton("xmark", label: "Fermer Replay", action: onClose)
            }
            .padding(.top, 10)
            .opacity(still ? 0 : 1)
            Spacer().frame(height: 6)
            HStack(spacing: 4) {
                ForEach(0..<count, id: \.self) { i in
                    YearSegment(fraction: i < current ? 1 : (i == current ? progress : 0))
                }
            }
            .opacity(still ? 0 : 1)
            .allowsHitTesting(false)
            Spacer().frame(height: 14)
            HStack(spacing: 0) {
                Text(verbatim: "Replay \(year % 100)")
                    .font(.system(size: 16, weight: .bold))
                Spacer(minLength: 8)
                BitChordMark()
                    .fill(Color.white.opacity(0.9))
                    .frame(width: 26, height: 17)
                Spacer().frame(width: 7)
                Text(verbatim: "BitChord")
                    .font(.system(size: 16, weight: .bold))
                    .opacity(0.9)
            }
            .allowsHitTesting(false)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func chromeButton(_ icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// One card's stretch of the progress bar.
struct YearSegment: View {
    let fraction: Double

    var body: some View {
        Rectangle()
            .fill(Color.white.opacity(0.28))
            .frame(height: 2.5)
            .overlay(alignment: .leading) {
                GeometryReader { proxy in
                    Rectangle()
                        .fill(Color.white)
                        .frame(width: proxy.size.width * CGFloat(min(max(fraction, 0), 1)))
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 2))
    }
}

/// The card's mesh, darkened at the top for the chrome and at the foot.
struct YearBackdrop: View {
    let palette: MeshPalette

    var body: some View {
        ZStack {
            MeshGradientBackground(palette: palette)
            LinearGradient(stops: [
                .init(color: .black.opacity(0.45), location: 0),
                .init(color: .black.opacity(0.10), location: 0.35),
                .init(color: .black.opacity(0.34), location: 1),
            ], startPoint: .top, endPoint: .bottom)
        }
    }
}

/// "Creating your year…" while the first clip is looked up.
private struct YearBuilding: View {
    @State private var began = Date()

    var body: some View {
        TimelineView(.animation) { context in
            let clock = SlideClock(elapsed: context.date.timeIntervalSince(began) * 1000, reduceMotion: false)
            VStack(spacing: 20) {
                OrbitRings(start: 0, color: .white, clock: clock)
                    .frame(width: 160, height: 160)
                Text("Création de votre année…")
                    .font(.system(size: 22, weight: .heavy))
                    .foregroundStyle(.white)
                    .breathe(clock, 0, amount: 0.04, period: 1_400)
            }
            .padding(28)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

// MARK: Sharing

/// A card of the story as it stood when its time was up: the backdrop, the
/// card and the name above it, without the buttons or the progress.
struct YearCardStill: View {
    let year: ReplayYear
    let slide: YearSlide
    let palette: MeshPalette

    var body: some View {
        ZStack {
            Color(hex: 0x17171A)
            YearBackdrop(palette: palette)
            YearSlideView(slide: slide, year: year, palette: palette,
                          clock: SlideClock(elapsed: ReplayYearStoriesView.pageMs, reduceMotion: false))
            YearChrome(year: year.year, count: year.slides.count, current: year.slides.firstIndex(of: slide) ?? 0,
                       progress: 1, muted: false, still: true)
        }
        .clipped()
    }
}

/// Sharing a card: the card itself, as a picture.
private struct YearShareSheet: View {
    let year: ReplayYear
    let slide: YearSlide
    let palette: MeshPalette
    @EnvironmentObject private var covers: YearCovers
    @State private var picture: UIImage?

    var body: some View {
        VStack(spacing: 20) {
            Text("Partagez votre Replay")
                .font(.system(size: 22, weight: .bold))
                .padding(.top, 24)
            if let picture {
                let image = Image(uiImage: picture)
                image
                    .resizable()
                    .scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .frame(maxHeight: 480)
                ShareLink(item: image, preview: SharePreview("Mon Replay BitChord", image: image)) {
                    HStack(spacing: 10) {
                        Image(systemName: "square.and.arrow.up")
                        Text("Partager mon Replay")
                    }
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(.black)
                    .frame(maxWidth: .infinity)
                    .frame(height: 52)
                    .background(Color.white, in: Capsule())
                }
                .buttonStyle(.plain)
            } else {
                Spacer()
                ProgressView()
                Spacer()
            }
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .presentationDetents([.large])
        .presentationBackground(Color(hex: 0x111114))
        .environment(\.colorScheme, .dark)
        .task { picture = await render() }
    }

    @MainActor private func render() async -> UIImage? {
        let card = YearCardStill(year: year, slide: slide, palette: palette)
            .frame(width: 360, height: 640)
            .environmentObject(covers)
            .environment(\.colorScheme, .dark)
        let renderer = ImageRenderer(content: card)
        renderer.scale = 3
        return renderer.uiImage
    }
}

// MARK: Cards

/// One card of the story, over the backdrop the shell has laid down. Every
/// card follows the same three beats: the line that sets it up, the reveal at
/// `revealAtMs` (when the clip's chorus lands), and the detail after it.
struct YearSlideView: View {
    let slide: YearSlide
    let year: ReplayYear
    let palette: MeshPalette
    let clock: SlideClock

    var body: some View {
        let accent = yearAccent(palette)
        let confetti = yearConfetti(palette)
        let summary = year.data.summary
        VStack(alignment: .leading, spacing: 0) {
            switch slide {
            case .opener: OpenerCard(year: year, confetti: confetti, clock: clock)
            case .minutes: MinutesCard(year: year, accent: accent, confetti: confetti, clock: clock)
            case .busiestDay: BusiestDayCard(year: year, accent: accent, clock: clock)
            case .clock: ClockCard(year: year, accent: accent, clock: clock)
            case .genres: GenresCard(year: year, accent: accent, clock: clock)
            case .artistReveal: ArtistRevealCard(year: year, accent: accent, confetti: confetti, clock: clock)
            case .topArtists:
                RankListCard(title: "Vos artistes préférés", rows: YearRankRow.artists(summary), circular: true,
                             accent: accent, clock: clock)
            case .songReveal: SongRevealCard(year: year, accent: accent, confetti: confetti, clock: clock)
            case .topSongs:
                RankListCard(title: "Le reste de vos titres préférés", rows: Array(YearRankRow.songs(summary).dropFirst()),
                             circular: false, accent: accent, clock: clock)
            case .albums:
                RankListCard(title: "Les albums où vous avez vécu", rows: YearRankRow.albums(summary), circular: false,
                             accent: accent, clock: clock)
            case .months: MonthsCard(year: year, accent: accent, clock: clock)
            case .discovery: DiscoveryCard(year: year, accent: accent, clock: clock)
            case .summary: SummaryCard(year: year, accent: accent, clock: clock)
            }
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.horizontal, 22)
        .padding(.top, 102)
        .padding(.bottom, 72)
    }
}

private struct OpenerCard: View {
    let year: ReplayYear
    let confetti: [Color]
    let clock: SlideClock

    var body: some View {
        let reveal = YearSlide.opener.revealAtMs
        let digits = Array(String(year.year))
        SetupLine(text: "Votre année \(year.year) dans BitChord", clock: clock)
        Spacer().frame(height: 12)
        // The year, slammed down a digit at a time onto a wall of the year's covers.
        GeometryReader { proxy in
            ZStack {
                YearCoverWall(year: year, start: 60, clock: clock)
                RadialGradient(stops: [
                    .init(color: .black.opacity(0.68), location: 0),
                    .init(color: .black.opacity(0.3), location: 0.7),
                    .init(color: .clear, location: 1),
                ], center: .center, startRadius: 0, endRadius: min(proxy.size.width, proxy.size.height) / 2)
                Burst(at: reveal, colors: confetti, clock: clock)
                HStack(spacing: 0) {
                    ForEach(Array(digits.enumerated()), id: \.offset) { i, digit in
                        Text(String(digit))
                            .yearHuge(112)
                            .foregroundStyle(.white)
                            .shadow(color: .black.opacity(0.6), radius: 14, x: 0, y: 6)
                            .slam(clock, 380 + i * 190, from: 3.2)
                    }
                }
                .fixedSize()
                .shake(clock, at: reveal)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        Spacer().frame(height: 12)
        Text("Revenons sur ce que vous avez écouté.")
            .yearDetail(weight: .medium)
            .foregroundStyle(.white.opacity(0.8))
            .enter(clock, reveal + 300)
        Spacer().frame(height: 8)
    }
}

/// The year's covers as a tilted wall: three rows drifting in turn left and
/// right, wider than the card, fading out at the top and bottom (CoverWall).
struct YearCoverWall: View {
    let year: ReplayYear
    let start: Int
    let clock: SlideClock

    private static let cover: CGFloat = 96
    private static let gap: CGFloat = 10
    private static let bleed: CGFloat = 90
    private static let rowCount = 3
    private static let speed: Double = 16

    static func art(_ year: ReplayYear) -> [URL] {
        let summary = year.data.summary
        var seen = Set<URL>()
        let all = summary.songs.compactMap(\.song.thumbnailURL) + summary.albums.compactMap(\.artworkURL)
        return Array(all.filter { seen.insert($0).inserted }.prefix(rowCount * 7))
    }

    private static func rows(_ year: ReplayYear) -> [[URL]] {
        let art = art(year)
        guard !art.isEmpty else { return [] }
        return (0..<rowCount).map { r in
            let own = art.enumerated().filter { $0.offset % rowCount == r }.map(\.element)
            if !own.isEmpty { return own }
            let shift = r % art.count
            return Array(art[shift...] + art[..<shift])
        }
    }

    var body: some View {
        let rows = Self.rows(year)
        GeometryReader { proxy in
            let width = proxy.size.width + Self.bleed * 2
            let t = clock.elapsed
            let p = easeOutCubic(yearWindow(t, start, 1_500))
            let scale: CGFloat = clock.reduceMotion ? 1 : CGFloat(1.18 - 0.18 * p)
            let alpha: Double = clock.reduceMotion ? 0.6 : 0.6 * easeOutCubic(min(p * 1.8, 1))
            VStack(spacing: Self.gap) {
                ForEach(rows.indices, id: \.self) { r in
                    row(r, rows[r], width: width)
                }
            }
            .frame(width: width, height: proxy.size.height)
            .scaleEffect(scale)
            .rotationEffect(.degrees(-9))
            .opacity(alpha)
            .mask {
                LinearGradient(stops: [
                    .init(color: .clear, location: 0),
                    .init(color: .black, location: 0.2),
                    .init(color: .black, location: 0.8),
                    .init(color: .clear, location: 1),
                ], startPoint: .top, endPoint: .bottom)
            }
            .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
        }
        .allowsHitTesting(false)
    }

    private func row(_ r: Int, _ covers: [URL], width: CGFloat) -> some View {
        // Most of the sweep is done a third of the way in.
        clock.beat(start + r * 120 + 360, .tick)
        let t = clock.elapsed
        let step = Self.cover + Self.gap
        let run = CGFloat(covers.count) * step
        let drift: CGFloat = clock.reduceMotion ? 0 : CGFloat(t * Self.speed / 1000).truncatingRemainder(dividingBy: run)
        let sweep: CGFloat = clock.reduceMotion ? 0 : CGFloat(1 - easeOutCubic(yearWindow(t, start + r * 120, 1_100))) * 340
        let x: CGFloat = r % 2 == 0 ? sweep - drift - step : drift - run - sweep
        return HStack(spacing: Self.gap) {
            ForEach(0..<(covers.count + 10), id: \.self) { i in
                YearCover(url: covers[i % covers.count], fallback: "", size: Self.cover, corner: 10)
            }
        }
        .fixedSize()
        .offset(x: x)
        .frame(width: width, alignment: .leading)
    }
}

private struct MinutesCard: View {
    let year: ReplayYear
    let accent: Color
    let confetti: [Color]
    let clock: SlideClock

    var body: some View {
        let summary = year.data.summary
        let reveal = YearSlide.minutes.revealAtMs
        let countFor = 1_900
        let landed = reveal + countFor
        let _ = clock.beat(landed, .slam)
        let digits = ReplayFormat.grouped(summary.minutes).count
        let punch = CGFloat(1 + 0.14 * sin(yearWindow(clock.elapsed, landed, 360) * .pi))
        SetupLine(text: "Cette année, vous avez écouté pendant", clock: clock)
        Spacer(minLength: 0)
        VStack(alignment: .leading, spacing: 0) {
            CountUp(target: summary.minutes, start: reveal, duration: countFor, size: digits > 6 ? 84 : 104, clock: clock)
                .enter(clock, reveal, duration: 320, fromY: 0, fromScale: 0.6)
                .scaleEffect(punch, anchor: .leading)
            Text(verbatim: summary.minutes <= 1 ? "minute" : "minutes")
                .yearHuge(40)
                .foregroundStyle(accent)
                .enter(clock, reveal + 250)
        }
        .shake(clock, at: landed)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            ZStack {
                OrbitRings(start: reveal, color: accent, clock: clock)
                Burst(at: landed, colors: confetti, clock: clock)
            }
        }
        Spacer(minLength: 0)
        KineticText(runs: [
            KineticText.Run(text: "Soit", bold: false),
            KineticText.Run(text: amount(summary), bold: true),
            KineticText.Run(text: "de musique.", bold: false),
        ], start: landed + 450, size: 26, lineHeight: 30, clock: clock)
    }

    private func amount(_ summary: ReplaySummary) -> String {
        let days = Double(summary.minutes) / 1_440
        if days >= 1 { return String(format: "%.1f", locale: Locale.current, days) + " jours" }
        return ReplayFormat.grouped(summary.hours) + " heures"
    }
}

private struct BusiestDayCard: View {
    let year: ReplayYear
    let accent: Color
    let clock: SlideClock

    var body: some View {
        let summary = year.data.summary
        let reveal = YearSlide.busiestDay.revealAtMs
        if let busiest = summary.busiestDay {
            SetupLine(text: "Votre plus grosse journée a été le", clock: clock)
            Spacer().frame(height: 10)
            Text(ReplayFormat.day(busiest))
                .yearHuge(58)
                .foregroundStyle(accent)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .slam(clock, reveal, from: 2.2)
            Spacer().frame(height: 18)
            YearGrid(year: year, busiest: busiest, accent: accent, reveal: reveal, clock: clock)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Spacer().frame(height: 14)
            Text(verbatim: "\(ReplayFormat.grouped(summary.busiestDayMs / 60_000)) minutes de musique en une journée")
                .yearDetail()
                .enter(clock, reveal + 500)
            if let song = year.data.busiestDaySong {
                Spacer().frame(height: 10)
                HStack(spacing: 12) {
                    YearCover(url: song.thumbnailURL, fallback: song.title, size: 44, corner: 5)
                    Text(verbatim: "Surtout \(song.title)")
                        .yearDetail(weight: .medium)
                        .lineLimit(2)
                }
                .enter(clock, reveal + 850)
            }
        }
    }
}

/// The whole year as twelve rows of days, each lit by how much was played on
/// it, drawing in a month at a time; then the busiest day flares (YearGrid).
private struct YearGrid: View {
    let year: ReplayYear
    let busiest: String
    let accent: Color
    let reveal: Int
    let clock: SlideClock

    private static let letters: [String] = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "fr_FR")
        return formatter.veryShortStandaloneMonthSymbols.map { $0.uppercased() }
    }()

    private static func cells(_ year: ReplayYear) -> [[Double]] {
        let most = Double(max(year.data.dayMs.values.max() ?? 1, 1))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        return (1...12).map { month -> [Double] in
            let first = calendar.date(from: DateComponents(year: year.year, month: month, day: 1))
            let length = first.flatMap { calendar.range(of: .day, in: .month, for: $0)?.count } ?? 31
            return (1...31).map { day -> Double in
                guard day <= length else { return -1 }
                let key = String(format: "%04d-%02d-%02d", year.year, month, day)
                return Double(year.data.dayMs[key] ?? 0) / most
            }
        }
    }

    private static func target(_ iso: String) -> (Int, Int)? {
        let parts = iso.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, (1...12).contains(parts[1]), (1...31).contains(parts[2]) else { return nil }
        return (parts[1] - 1, parts[2] - 1)
    }

    var body: some View {
        let cells = Self.cells(year)
        let target = Self.target(busiest)
        HStack(alignment: .top, spacing: 0) {
            VStack(spacing: 0) {
                ForEach(0..<12, id: \.self) { m in
                    Text(verbatim: Self.letters.indices.contains(m) ? Self.letters[m] : "")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white.opacity(0.6))
                        .frame(maxHeight: .infinity)
                        .enter(clock, 200 + m * 70, fromY: 0, fromX: -12)
                }
            }
            .padding(.trailing, 6)
            Canvas { context, size in
                draw(context, size, cells: cells, target: target)
            }
        }
    }

    private func draw(_ context: GraphicsContext, _ size: CGSize, cells: [[Double]], target: (Int, Int)?) {
        let t = clock.elapsed
        let rowH: CGFloat = size.height / 12
        let cell: CGFloat = min(size.width / 31, rowH)
        let gap: CGFloat = cell * 0.18
        let box: CGFloat = cell - gap
        for m in 0..<12 {
            let rowIn = easeOutCubic(yearWindow(t, 200 + m * 70, 420))
            if rowIn <= 0 { continue }
            let y: CGFloat = CGFloat(m) * rowH + (rowH - box) / 2
            for d in 0..<31 {
                let v = cells[m][d]
                if v < 0 { continue }
                let x: CGFloat = CGFloat(d) * cell
                let lit: Double = v > 0 ? 0.25 + 0.75 * v : 0.08
                let color: Color = v > 0 ? accent : .white
                context.fill(Path(roundedRect: CGRect(x: x, y: y, width: box, height: box), cornerRadius: box * 0.28),
                             with: .color(color.opacity(lit * rowIn)))
            }
        }
        guard let target else { return }
        let p = yearWindow(t, reveal, 900)
        guard p > 0 else { return }
        let cx: CGFloat = CGFloat(target.1) * cell + box / 2
        let cy: CGFloat = CGFloat(target.0) * rowH + rowH / 2
        context.fill(Path(roundedRect: CGRect(x: cx - box / 2, y: cy - box / 2, width: box, height: box),
                          cornerRadius: box * 0.28), with: .color(.white))
        let ring: Double = clock.reduceMotion ? 0 : easeOutCubic(p)
        if ring > 0.01 && ring < 0.99 {
            let radius: CGFloat = box * CGFloat(1 + ring * 6)
            context.stroke(Path(ellipseIn: CGRect(x: cx - radius, y: cy - radius, width: radius * 2, height: radius * 2)),
                           with: .color(Color.white.opacity(1 - ring)), lineWidth: 2)
        }
    }
}

private struct ClockCard: View {
    let year: ReplayYear
    let accent: Color
    let clock: SlideClock

    private static let barStart = 150
    private static let barStagger = 45
    private static let barGrow = 520

    var body: some View {
        let summary = year.data.summary
        let reveal = YearSlide.clock.revealAtMs
        if let peak = summary.peakHour, let personality = year.personality {
            let _ = beatBars()
            let words = Self.words(personality)
            SetupLine(text: "Vous vous animiez vers", clock: clock)
            Spacer(minLength: 0)
            ZStack {
                Canvas { context, size in
                    dial(context, size, hours: Self.hours(summary), peak: peak, reveal: reveal)
                }
                Text(verbatim: ReplayFormat.hour(peak))
                    .yearHuge(34, tracking: -1)
                    .slam(clock, reveal, from: 2)
            }
            .aspectRatio(1.15, contentMode: .fit)
            .frame(maxWidth: .infinity)
            Spacer(minLength: 0)
            Text(words.0)
                .yearHuge(50, tracking: -1.5)
                .foregroundStyle(accent)
                .enter(clock, reveal + 650, fromY: 0, fromScale: 0.5, haptic: .tap)
            Spacer().frame(height: 8)
            Text(words.1)
                .yearDetail()
                .fixedSize(horizontal: false, vertical: true)
                .enter(clock, reveal + 1_000)
        }
    }

    private func beatBars() {
        for h in 0..<24 { clock.beat(Self.barStart + h * Self.barStagger + Self.barGrow * 45 / 100, .tick) }
    }

    private static func hours(_ summary: ReplaySummary) -> [Double] {
        let most = Double(max(summary.hourOfDay.max() ?? 1, 1))
        return (0..<24).map { h in Double(summary.hourOfDay.indices.contains(h) ? summary.hourOfDay[h] : 0) / most }
    }

    static func words(_ personality: ListeningPersonality) -> (String, String) {
        switch personality {
        case .nightOwl: return ("Oiseau de nuit", "Une grande partie de votre écoute a eu lieu après 22 h.")
        case .earlyBird: return ("Lève-tôt", "Vos journées commençaient en musique avant 10 h.")
        case .goldenHour: return ("Heure dorée", "C’est le soir que la musique sortait.")
        case .daytime: return ("Rêveur de jour", "Vous avez gardé la musique toute la journée.")
        case .allDay: return ("Jour et nuit", "Matin, midi ou soir, il y avait toujours quelque chose.")
        }
    }

    private func dial(_ context: GraphicsContext, _ size: CGSize, hours: [Double], peak: Int, reveal: Int) {
        let t = clock.elapsed
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        let outer: CGFloat = min(size.width, size.height) / 2
        let inner: CGFloat = outer * 0.42
        for h in 0..<24 {
            let grow = easeOutBack(yearWindow(t, Self.barStart + h * Self.barStagger, Self.barGrow))
            if grow <= 0 { continue }
            let angle: CGFloat = CGFloat(Double(h) / 24 * 2 * .pi - .pi / 2)
            let length: CGFloat = (outer - inner) * CGFloat((0.12 + 0.88 * hours[h]) * grow)
            let isPeak = h == peak
            let pulse: CGFloat = isPeak && !clock.reduceMotion && t > Double(reveal)
                ? CGFloat(1 + 0.08 * sin((t - Double(reveal)) / 160)) : 1
            var bar = Path()
            bar.move(to: CGPoint(x: center.x + cos(angle) * inner, y: center.y + sin(angle) * inner))
            bar.addLine(to: CGPoint(x: center.x + cos(angle) * (inner + length * pulse),
                                    y: center.y + sin(angle) * (inner + length * pulse)))
            let lit = isPeak && t > Double(reveal)
            context.stroke(bar, with: .color(lit ? accent : Color.white.opacity(0.55)),
                           style: StrokeStyle(lineWidth: isPeak ? 9 : 5, lineCap: .round))
        }
    }
}

private struct GenresCard: View {
    let year: ReplayYear
    let accent: Color
    let clock: SlideClock

    var body: some View {
        let reveal = YearSlide.genres.revealAtMs
        let genres = Array(year.data.summary.genres.prefix(5))
        SetupLine(text: "Votre son de l’année", clock: clock)
        Spacer(minLength: 0)
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(genres.enumerated()), id: \.offset) { i, genre in
                // The top genre stands out; the rest share one size.
                let size: CGFloat = i == 0 ? 70 : 60
                HStack(alignment: .lastTextBaseline, spacing: 8) {
                    Text(verbatim: "\(i + 1)")
                        .yearHuge(size * 0.42)
                        .foregroundStyle(accent)
                    Text(capitalised(genre.title))
                        .yearHuge(size)
                        .foregroundStyle(i == 0 ? accent : Color.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.45)
                }
                .breathe(clock, reveal + 700, amount: i == 0 ? 0.025 : 0)
                .enter(clock, reveal + i * 240, duration: 620, fromY: 0, fromX: i % 2 == 0 ? -300 : 300,
                       fromRotation: i % 2 == 0 ? -8 : 8, haptic: .tap)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .clipped()
        Spacer(minLength: 0)
    }
}

private struct ArtistRevealCard: View {
    let year: ReplayYear
    let accent: Color
    let confetti: [Color]
    let clock: SlideClock

    var body: some View {
        let summary = year.data.summary
        let reveal = YearSlide.artistReveal.revealAtMs
        if let top = summary.artists.first {
            // The countdown: the rest of the top five flicker past before the one.
            let runners = Array(summary.artists.dropFirst().prefix(4).reversed())
            let step = runners.isEmpty ? 0 : min((reveal - 1_500) / runners.count, 420)
            let _ = beatRunners(runners.count, step: step)
            SetupLine(text: "Votre artiste préféré de l’année était…", clock: clock)
            ZStack {
                ForEach(Array(runners.enumerated()), id: \.offset) { i, artist in
                    let from = 1_500 + i * step
                    let p = yearWindow(clock.elapsed, from, max(step, 1))
                    let shown: Double = p <= 0 || p >= 1 ? 0 : sin(p * .pi)
                    Text(verbatim: "#\(runners.count - i + 1)  \(artist.title)")
                        .yearHuge(34, tracking: -1)
                        .foregroundStyle(.white.opacity(0.9))
                        .lineLimit(1)
                        .scaleEffect(clock.reduceMotion ? 1 : CGFloat(0.7 + 0.5 * p))
                        .opacity(shown)
                }
                OrbitRings(start: reveal, color: accent, clock: clock)
                    .frame(width: 300, height: 300)
                Burst(at: reveal + 380, colors: confetti, clock: clock)
                    .frame(width: 340, height: 340)
                YearCover(url: top.artworkURL, fallback: top.title, size: 210, circular: true, elevated: true,
                          px: headerArtPx)
                    .slam(clock, reveal, from: 2.4)
                    .breathe(clock, reveal + 900)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            KineticText(runs: [KineticText.Run(text: top.title, bold: true)], start: reveal + 420, size: 46,
                        tracking: -1.5, clock: clock)
            Spacer().frame(height: 8)
            Text(verbatim: "\(ReplayFormat.grouped(top.ms / 60_000)) minutes ensemble  ·  \(ReplayFormat.plays(top.plays))")
                .yearDetail()
                .enter(clock, reveal + 900)
        }
    }

    private func beatRunners(_ count: Int, step: Int) {
        for i in 0..<count { clock.beat(1_500 + i * step + step / 2, .tap) }
    }
}

private struct SongRevealCard: View {
    let year: ReplayYear
    let accent: Color
    let confetti: [Color]
    let clock: SlideClock

    private static let typeDelay = 250
    private static let typeMs = 38
    private static let typedFelt = 40

    var body: some View {
        let reveal = YearSlide.songReveal.revealAtMs
        if let top = year.data.summary.songs.first {
            let song = top.song
            let t = clock.elapsed
            let _ = beatLetters(song.title.count, reveal: reveal)
            let typed = clock.reduceMotion ? song.title.count
                : min(max(Int((t - Double(reveal + Self.typeDelay)) / Double(Self.typeMs)), 0), song.title.count)
            let flip: Double = clock.reduceMotion ? 0 : 90 * (1 - easeOutCubic(yearWindow(t, reveal, 420)))
            SetupLine(text: "Et votre titre de l’année…", clock: clock)
            ZStack {
                // The wait: a blank sleeve, breathing, until the record turns over.
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.14))
                    Text(verbatim: "?").yearHuge(110).foregroundStyle(.white.opacity(0.75))
                }
                .frame(width: 230, height: 230)
                .scaleEffect(clock.reduceMotion ? 1 : CGFloat(0.92 + 0.05 * sin(t / 180)))
                .rotationEffect(.degrees(clock.reduceMotion ? 0 : sin(t / 260) * 3))
                .opacity(1 - yearWindow(t, reveal - 120, 160))
                OrbitRings(start: reveal, color: accent, clock: clock)
                    .frame(width: 320, height: 320)
                Burst(at: reveal + 300, colors: confetti, seed: 11, clock: clock)
                    .frame(width: 360, height: 360)
                YearCover(url: song.thumbnailURL, fallback: song.title, size: 236, corner: 10, elevated: true,
                          px: headerArtPx)
                    .slam(clock, reveal, from: 1.8)
                    .rotation3DEffect(.degrees(flip), axis: (x: 0, y: 1, z: 0), perspective: 0.5)
                    .breathe(clock, reveal + 900)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // The title typed out a letter at a time, each one felt as it appears.
            Text(verbatim: typed == 0 ? " " : String(song.title.prefix(typed)))
                .yearHuge(42, tracking: -1.2)
                .lineLimit(2)
            Text(song.artist)
                .yearDetail(21)
                .foregroundStyle(accent)
                .lineLimit(1)
                .enter(clock, reveal + 600)
            Spacer().frame(height: 6)
            Text(verbatim: "Écouté \(ReplayFormat.grouped(Int64(top.plays))) fois")
                .yearDetail()
                .enter(clock, reveal + 900)
        }
    }

    private func beatLetters(_ count: Int, reveal: Int) {
        guard count > 0 else { return }
        for i in 1...min(count, Self.typedFelt) {
            clock.beat(reveal + Self.typeDelay + i * Self.typeMs, .tick)
        }
    }
}

/// One line of a chart card.
struct YearRankRow {
    var rank: Int
    var title: String
    var subtitle: String?
    var artworkURL: URL?

    static func artists(_ summary: ReplaySummary) -> [YearRankRow] {
        summary.artists.prefix(5).enumerated().map { i, entry in
            YearRankRow(rank: i + 1, title: entry.title, subtitle: nil, artworkURL: entry.artworkURL)
        }
    }

    static func songs(_ summary: ReplaySummary) -> [YearRankRow] {
        summary.songs.prefix(5).enumerated().map { i, entry in
            YearRankRow(rank: i + 1, title: entry.song.title, subtitle: entry.song.artist, artworkURL: entry.song.thumbnailURL)
        }
    }

    static func albums(_ summary: ReplaySummary) -> [YearRankRow] {
        summary.albums.prefix(5).enumerated().map { i, entry in
            YearRankRow(rank: i + 1, title: entry.title, subtitle: entry.subtitle, artworkURL: entry.artworkURL)
        }
    }
}

/// A chart of up to five, cascading in a row at a time, the first one larger.
private struct RankListCard: View {
    let title: String
    let rows: [YearRankRow]
    let circular: Bool
    let accent: Color
    let clock: SlideClock

    var body: some View {
        let reveal = 900
        SetupLine(text: title, clock: clock)
        Spacer(minLength: 0)
        ForEach(Array(rows.enumerated()), id: \.offset) { i, row in
            let lead = i == 0
            HStack(spacing: 0) {
                Text(verbatim: "\(row.rank)")
                    .yearHuge(lead ? 46 : 32, tracking: -1)
                    .foregroundStyle(lead ? accent : Color.white.opacity(0.85))
                    .frame(width: 44, alignment: .leading)
                YearCover(url: row.artworkURL, fallback: row.title, size: lead ? 96 : 62, circular: circular,
                          corner: 6, elevated: lead)
                    .breathe(clock, reveal + 700, amount: lead ? 0.025 : 0)
                Spacer().frame(width: 14)
                VStack(alignment: .leading, spacing: 0) {
                    Text(row.title)
                        .font(.system(size: lead ? 24 : 19, weight: .heavy))
                        .lineLimit(1)
                    if let subtitle = row.subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(.white.opacity(0.7))
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 7)
            .enter(clock, reveal + i * 170, duration: 600, fromY: 0, fromX: 140, fromRotation: 3, haptic: .tap)
        }
        Spacer(minLength: 0)
    }
}

/// Each month's top song on a ribbon that runs through the year.
private struct MonthsCard: View {
    let year: ReplayYear
    let accent: Color
    let clock: SlideClock

    private static let card: CGFloat = 156
    private static let gap: CGFloat = 14
    private static let ribbonStart = 1_500
    private static let ribbonMs = 9_000

    private static let shortMonths: [String] = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "fr_FR")
        return formatter.shortStandaloneMonthSymbols.map { $0.uppercased() }
    }()

    private static func monthName(_ month: String) -> String {
        guard let number = Int(month.suffix(2)), (1...12).contains(number), shortMonths.count == 12 else { return month }
        return shortMonths[number - 1]
    }

    var body: some View {
        let tops = year.data.monthTops
        SetupLine(text: "Votre année, mois par mois", clock: clock)
        Spacer(minLength: 0)
        GeometryReader { proxy in
            let travel = max(CGFloat(tops.count) * (Self.card + Self.gap) - Self.gap - proxy.size.width, 0)
            let _ = beatPasses(travel)
            let p: Double = clock.reduceMotion ? 0
                : easeInOutCubic(yearWindow(clock.elapsed, Self.ribbonStart, Self.ribbonMs))
            HStack(alignment: .top, spacing: Self.gap) {
                ForEach(Array(tops.enumerated()), id: \.offset) { i, top in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(Self.monthName(top.month))
                            .yearHuge(28, tracking: 0)
                            .foregroundStyle(accent)
                            .lineLimit(1)
                        YearCover(url: top.song.song.thumbnailURL, fallback: top.song.song.title, size: Self.card,
                                  corner: 8, elevated: true)
                        Text(top.song.song.title)
                            .font(.system(size: 15, weight: .bold))
                            .lineLimit(1)
                    }
                    .frame(width: Self.card, alignment: .leading)
                    .rotationEffect(.degrees(i % 2 == 0 ? -2 : 2))
                    .enter(clock, 500 + i * 90, fromY: 60, fromRotation: i % 2 == 0 ? -6 : 6)
                }
            }
            .fixedSize()
            .offset(x: -travel * CGFloat(p))
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
        }
        .frame(height: Self.card + 70)
        .clipped()
        Spacer(minLength: 0)
    }

    /// A tick each time the eased scroll carries another card past.
    private func beatPasses(_ travel: CGFloat) {
        guard travel > 0 else { return }
        let passes = Int(travel / (Self.card + Self.gap))
        guard passes > 0 else { return }
        for k in 1...passes {
            let target = Double((Self.card + Self.gap) * CGFloat(k) / travel)
            var lo = 0.0
            var hi = 1.0
            for _ in 0..<24 {
                let mid = (lo + hi) / 2
                if easeInOutCubic(mid) < target { lo = mid } else { hi = mid }
            }
            clock.beat(Self.ribbonStart + Int(Double(Self.ribbonMs) * (lo + hi) / 2), .tick)
        }
    }
}

private struct DiscoveryCard: View {
    let year: ReplayYear
    let accent: Color
    let clock: SlideClock

    var body: some View {
        let summary = year.data.summary
        let reveal = YearSlide.discovery.revealAtMs
        let all: [(Int, String, String)] = [
            (summary.distinctSongs, "titre", "titres"),
            (summary.distinctArtists, "artiste", "artistes"),
            (summary.distinctAlbums, "album", "albums"),
        ]
        let stats = all.filter { $0.0 > 0 }
        SetupLine(text: "Cette année, vous avez exploré", clock: clock)
        Spacer(minLength: 0)
        ForEach(Array(stats.enumerated()), id: \.offset) { i, stat in
            let start = reveal + i * 550
            HStack(alignment: .lastTextBaseline, spacing: 10) {
                CountUp(target: Int64(stat.0), start: start, duration: 1_300, size: 80,
                        color: i == 0 ? accent : .white, clock: clock)
                    .fixedSize()
                Text(stat.0 <= 1 ? stat.1 : stat.2)
                    .yearHuge(28, tracking: -0.5)
            }
            .enter(clock, start, fromY: 0, fromX: -160)
        }
        Spacer(minLength: 0)
    }
}

private struct SummaryCard: View {
    let year: ReplayYear
    let accent: Color
    let clock: SlideClock

    var body: some View {
        let summary = year.data.summary
        let artist = summary.artists.first
        HStack(spacing: 16) {
            YearCover(url: artist?.artworkURL ?? summary.songs.first?.song.thumbnailURL, fallback: artist?.title ?? "",
                      size: 112, circular: artist != nil, corner: 8, elevated: true)
                .slam(clock, 200, from: 1.8)
            Text(verbatim: "Votre \(year.year)")
                .yearHuge(44, tracking: -1.5)
                .lineLimit(2)
                .minimumScaleFactor(0.6)
                .enter(clock, 450)
        }
        Spacer().frame(height: 26)
        HStack(alignment: .top, spacing: 14) {
            SummaryColumn(title: "Artistes préférés", names: summary.artists.prefix(5).map(\.title), start: 700,
                          accent: accent, clock: clock)
            SummaryColumn(title: "Titres préférés", names: summary.songs.prefix(5).map(\.song.title), start: 950,
                          accent: accent, clock: clock)
        }
        Spacer(minLength: 0)
        HStack(alignment: .top, spacing: 14) {
            SummaryStat(label: "Minutes écoutées", value: ReplayFormat.grouped(summary.minutes), start: 1_900, clock: clock)
            if let genre = summary.genres.first {
                SummaryStat(label: "Meilleur genre", value: capitalised(genre.title), start: 2_100, clock: clock)
            }
        }
    }
}

private struct SummaryColumn: View {
    let title: String
    let names: [String]
    let start: Int
    let accent: Color
    let clock: SlideClock

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(.white.opacity(0.7))
                .enter(clock, start)
            Spacer().frame(height: 6)
            ForEach(Array(names.enumerated()), id: \.offset) { i, name in
                HStack(spacing: 0) {
                    Text(verbatim: "\(i + 1)")
                        .font(.system(size: 17, weight: .black))
                        .foregroundStyle(accent)
                        .frame(width: 20, alignment: .leading)
                    Text(name)
                        .font(.system(size: 17, weight: .bold))
                        .lineLimit(1)
                }
                .padding(.vertical, 3)
                .enter(clock, start + 120 + i * 110, fromY: 18)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct SummaryStat: View {
    let label: String
    let value: String
    let start: Int
    let clock: SlideClock

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(label)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(.white.opacity(0.7))
            Text(value)
                .yearHuge(30, tracking: -0.8)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .enter(clock, start, fromScale: 0.7)
    }
}

// MARK: The button on Home

/// `REPLAY'26 ▶`, beside the wordmark on Home (ReplayYearButton). The letters
/// roll into the pill one at a time like a split-flap board, then the play mark
/// pops; every five seconds they roll out the other side and straight back in.
struct ReplayYearButton: View {
    let year: Int
    let artworkURL: URL?
    let height: CGFloat
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var fill = Color(hex: 0xE5243B)
    @State private var cycleStart = Date()
    @State private var rollingOut = false
    @State private var moving = false

    private static let stagger = 45.0
    private static let glyphMs = 380.0
    private static let playMs = 300.0
    private static let outStagger = 30.0
    private static let outMs = 240.0
    private static let pauseNs: UInt64 = 5_000_000_000

    private var glyphs: [Character] { Array("REPLAY'" + String(format: "%02d", year % 100)) }
    private var inEnd: Double { Double(glyphs.count) * Self.stagger + Self.glyphMs + Self.playMs }
    private var outEnd: Double { Double(glyphs.count) * Self.outStagger + Self.outMs }

    var body: some View {
        Button {
            UISelectionFeedbackGenerator().selectionChanged()
            action()
        } label: {
            TimelineView(.animation(minimumInterval: nil, paused: !moving)) { context in
                let e: Double = moving ? context.date.timeIntervalSince(cycleStart) * 1000 : .infinity
                pill(rollIn: rollIn(e), rollOut: rollOut(e))
            }
        }
        .buttonStyle(YearPillPress())
        .accessibilityLabel("Ouvrir votre Replay \(String(year))")
        .task(id: artworkURL) {
            let palette = await MeshPalette.load(artworkURL)
            fill = Self.pillColor(palette.colors)
        }
        .task(id: reduceMotion) { await roll() }
    }

    private func rollIn(_ e: Double) -> Double {
        if reduceMotion { return inEnd }
        if !rollingOut { return min(e, inEnd) }
        return e < outEnd ? inEnd : min(e - outEnd, inEnd)
    }

    private func rollOut(_ e: Double) -> Double {
        if reduceMotion || !rollingOut || e >= outEnd { return 0 }
        return e
    }

    private func roll() async {
        guard !reduceMotion else {
            moving = false
            return
        }
        rollingOut = false
        cycleStart = Date()
        moving = true
        try? await Task.sleep(nanoseconds: UInt64((inEnd + 60) * 1_000_000))
        moving = false
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: Self.pauseNs)
            if Task.isCancelled { return }
            rollingOut = true
            cycleStart = Date()
            moving = true
            try? await Task.sleep(nanoseconds: UInt64((outEnd + inEnd + 60) * 1_000_000))
            moving = false
        }
    }

    private func pill(rollIn: Double, rollOut: Double) -> some View {
        let span: CGFloat = height + 4
        let count = Double(glyphs.count)
        let playP = Self.window(rollIn, count * Self.stagger + Self.glyphMs / 2, Self.playMs)
        let playQ = Self.window(rollOut, 0, Self.outMs)
        return HStack(spacing: 0) {
            ForEach(Array(glyphs.enumerated()), id: \.offset) { i, glyph in
                // Odd glyphs (counting from one) come from above, even from below.
                let from: CGFloat = i % 2 == 0 ? -1 : 1
                let p = Self.window(rollIn, Double(i) * Self.stagger, Self.glyphMs)
                let q = Self.window(rollOut, Double(i) * Self.outStagger, Self.outMs)
                Text(String(glyph))
                    .font(.system(size: height * 0.5, weight: .black))
                    .foregroundStyle(.white)
                    .offset(y: from * span * CGFloat(1 - Self.backOut(p)) - from * span * CGFloat(q * q))
            }
            Spacer().frame(width: height * 0.16)
            Image(systemName: "play.fill")
                .font(.system(size: height * 0.4, weight: .black))
                .foregroundStyle(.white)
                .scaleEffect(CGFloat((0.6 + 0.4 * Self.backOut(playP)) * (1 - playQ)))
                .opacity(min(1, playP * 2) * (1 - playQ))
        }
        .padding(.leading, height * 0.42)
        .padding(.trailing, height * 0.3)
        .frame(height: height)
        .background(fill)
        .clipShape(Capsule())
    }

    private static func window(_ t: Double, _ start: Double, _ duration: Double) -> Double {
        min(max((t - start) / duration, 0), 1)
    }

    private static func backOut(_ x: Double) -> Double {
        let c1 = 1.9
        let c3 = c1 + 1
        let y = x - 1
        return 1 + c3 * y * y * y + c1 * y * y
    }

    /// The most colourful of the artwork's colours, held dark and rich enough for white type.
    static func pillColor(_ colors: [Color]) -> Color {
        guard let best = colors.max(by: { colourfulness($0) < colourfulness($1) }) else { return Color(hex: 0xE5243B) }
        let hsl = best.hsl
        return Color(h: hsl.h, s: min(max(hsl.s, 0.55), 0.85), l: 0.40)
    }
}

private struct YearPillPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}
