import SwiftUI
import UIKit

// The rows, cards and headers every page is built from, as Common.kt,
// HomeScreen.kt and Skeletons.kt draw them.

/// The ⋮ of a row (RowMoreButton): 20pt in a 36pt target, hanging 14pt into
/// the gutter.
struct RowMoreGlyph: View {
    var tint: Color = Theme.onSurfaceVariant

    var body: some View {
        Image(systemName: "ellipsis")
            .rotationEffect(.degrees(90))
            .font(.system(size: 17, weight: .bold))
            .foregroundStyle(tint)
            .frame(width: 36, height: 36)
            .contentShape(Circle())
            .padding(.trailing, -14)
    }
}

/// The three white bars on a dark tile over the playing track (SearchPlayingBars).
struct SearchPlayingBars: View {
    var running = true
    static let minimums: [Double] = [0.38, 0.78, 0.52]

    static func height(_ index: Int, _ minimum: Double, _ ms: Int) -> Double {
        let duration = 520 + index * 130
        let peak = 260 + index * 50
        var t = ms % (2 * duration)
        if t > duration { t = 2 * duration - t }
        return t <= peak
            ? minimum + (1 - minimum) * Double(t) / Double(peak)
            : 1 - (1 - minimum) * Double(t - peak) / Double(duration - peak)
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 0.025, paused: !running)) { context in
            let ms = Int(context.date.timeIntervalSinceReferenceDate * 1000)
            Canvas { canvas, size in
                for (index, minimum) in Self.minimums.enumerated() {
                    let h = size.height * CGFloat(Self.height(index, minimum, ms))
                    let rect = CGRect(x: CGFloat(index) * 5, y: size.height - h, width: 3, height: h)
                    canvas.fill(Path(roundedRect: rect, cornerRadius: 1.5), with: .color(.white))
                }
            }
            .frame(width: 13, height: 14)
        }
        .frame(width: 24, height: 24)
        .background(Color.black.opacity(0.52), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}

/// The song playing in a list: three bars in the row's tint, moving while
/// it plays, standing still while it is paused.
struct RowPlayingBars: View {
    let playing: Bool
    var color: Color = Theme.primary

    var body: some View {
        TimelineView(.animation(minimumInterval: 0.025, paused: !playing)) { context in
            let ms = Int(context.date.timeIntervalSinceReferenceDate * 1000)
            Canvas { canvas, size in
                for (index, minimum) in SearchPlayingBars.minimums.enumerated() {
                    let level = playing ? SearchPlayingBars.height(index, minimum, ms) : minimum
                    let h = size.height * CGFloat(level)
                    let rect = CGRect(x: CGFloat(index) * 5, y: size.height - h, width: 3, height: h)
                    canvas.fill(Path(roundedRect: rect, cornerRadius: 1.5), with: .color(color))
                }
            }
            .frame(width: 13, height: 15)
        }
        .accessibilityLabel(playing ? "En cours de lecture" : "En pause")
    }
}

/// Kept for the pages not yet redrawn: the bars over playing artwork.
struct PlayingBars: View {
    var playing: Bool
    var color: Color = .white

    var body: some View {
        SearchPlayingBars(running: playing)
    }
}

/// A track row (SongRow in Common.kt): 52pt art or the track number, title,
/// artist, duration and ⋮; the playing one tinted.
struct SongRow: View {
    let song: Song
    var showArtwork = true
    var number: Int? = nil
    /// Set on a row of the account's own playlist, to offer removing it.
    var playlistId: String? = nil
    /// The page the row is on, painted under it as it slides back from a swipe.
    var rowBackground: Color = Theme.background
    var onRemoved: (() -> Void)? = nil
    var showMenu = true
    /// A sideways swipe queues the song (SwipeToQueueBox).
    var swipesToQueue = true
    /// Only what the row shows of the player: the whole model would redraw it at every change.
    @ObservedObject private var mark = PlayingMark.shared

    private var isCurrent: Bool { mark.videoId == song.videoId }

    var body: some View {
        HStack(spacing: 0) {
            if let number, !showArtwork {
                ZStack {
                    if isCurrent {
                        RowPlayingBars(playing: mark.playing)
                    } else {
                        Text("\(number)")
                            .font(Typo.bodyLarge)
                            .foregroundStyle(Theme.onSurfaceVariant)
                            .lineLimit(1)
                    }
                }
                .frame(width: Theme.trackNumberWidth, height: 52)
                Spacer().frame(width: Theme.gutter)
            } else {
                Artwork(url: song.thumbnailURL, cornerRadius: 8)
                    .frame(width: VideoThumbnails.width(song.isVideo, height: 52), height: 52)
                    .thumbnailBorder(cornerRadius: 8)
                Spacer().frame(width: 14)
            }
            VStack(alignment: .leading, spacing: 2) {
                SongTitle(song: song, color: isCurrent ? Theme.primary : Theme.onBackground)
                Text(song.artist)
                    .font(Typo.bodyMedium)
                    .foregroundStyle(Theme.onSurfaceVariant)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if isCurrent && showArtwork {
                RowPlayingBars(playing: mark.playing)
                    .padding(.leading, 8)
            }
            if let duration = song.durationText, !duration.isEmpty {
                Text(duration)
                    .font(Typo.labelMedium)
                    .foregroundStyle(Theme.onSurfaceVariant)
                    .padding(.leading, 8)
            }
            if showMenu {
                Menu {
                    SongMenuItems(song: song, playlistId: playlistId, onRemoved: onRemoved)
                } label: {
                    RowMoreGlyph()
                }
            }
        }
        .padding(.horizontal, Theme.gutter)
        .padding(.vertical, 4)
        .background(isCurrent ? Theme.primary.opacity(0.14) : .clear)
        .animation(.easeInOut(duration: 0.25), value: isCurrent)
        .contentShape(Rectangle())
        .swipeToQueue(enabled: swipesToQueue, background: rowBackground) { PlayerModel.shared.swipeQueue(song) }
    }
}

/// Settings › Lecteur, for the queue (AppSettings.swipeToPlayNext and showQueueHistory).
enum QueuePrefs {
    static let swipeToPlayNextKey = "queue.swipeToPlayNext"
    static let showHistoryKey = "queue.showHistory"
    static var swipeToPlayNext: Bool { UserDefaults.standard.bool(forKey: swipeToPlayNextKey) }
}

extension View {
    /// Dragged sideways past 45% of its width, the row queues its song and
    /// springs back (SwipeToQueueBox): one tick when the line is crossed.
    func swipeToQueue(enabled: Bool = true, background: Color = Theme.background, action: @escaping () -> Void) -> some View {
        modifier(SwipeToQueueBox(enabled: enabled, background: background, action: action))
    }
}

struct SwipeToQueueBox: ViewModifier {
    let enabled: Bool
    let background: Color
    let action: () -> Void

    @State private var offset: CGFloat = 0
    @State private var width: CGFloat = 0
    @State private var armed = false
    @State private var horizontal: Bool?
    @AppStorage(QueuePrefs.swipeToPlayNextKey) private var playNext = false

    static let commitFraction: CGFloat = 0.45

    func body(content: Content) -> some View {
        if enabled {
            content
                .background(background)
                .offset(x: offset)
                .background { reveal }
                .clipped()
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
                .simultaneousGesture(drag)
                .accessibilityAction(named: playNext ? "Lire ensuite" : "File d'attente", action)
        } else {
            content
        }
    }

    private var reveal: some View {
        HStack {
            label
            Spacer(minLength: 0)
            label
        }
        .padding(.horizontal, Theme.gutter)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.primary.opacity(0.18))
        .opacity(offset == 0 ? 0 : 1)
    }

    private var label: some View {
        HStack(spacing: 6) {
            Image(systemName: playNext ? "text.line.first.and.arrowtriangle.forward" : "text.badge.plus")
                .font(.system(size: 17, weight: .medium))
            Text(playNext ? "Lire ensuite" : "File d'attente")
                .font(Typo.labelMedium)
        }
        .foregroundStyle(Theme.primary)
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 16)
            .onChanged { value in
                let dx = value.translation.width, dy = value.translation.height
                if horizontal == nil { horizontal = abs(dx) > abs(dy) * 1.4 }
                guard horizontal == true, width > 0 else { return }
                offset = min(max(dx, -width), width)
                let crossed = abs(offset) >= width * Self.commitFraction
                if crossed && !armed {
                    armed = true
                    UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.6)
                } else if armed && abs(offset) < width * Self.commitFraction * 0.8 {
                    armed = false
                }
            }
            .onEnded { _ in
                defer { horizontal = nil; armed = false }
                guard horizontal == true else { return }
                if width > 0 && abs(offset) >= width * Self.commitFraction {
                    UISelectionFeedbackGenerator().selectionChanged()
                    action()
                }
                withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) { offset = 0 }
            }
    }
}

/// A title with the explicit badge before it, as Apple Music sets it (SongText.kt).
struct SongTitle: View {
    let song: Song
    var color: Color = Theme.onBackground
    var font: Font = Typo.titleMedium

    var body: some View {
        HStack(spacing: 4) {
            if song.isExplicit {
                Text("E")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(Theme.background)
                    .frame(width: 13, height: 13)
                    .background(Theme.onSurfaceVariant, in: RoundedRectangle(cornerRadius: 2.5, style: .continuous))
            }
            Text(song.title)
                .font(font)
                .foregroundStyle(color)
                .lineLimit(1)
        }
    }
}

/// One row of a track shelf (CompactTrackRow): 48pt art, title, credit, ⋮.
struct ItemRow: View {
    let item: ShelfItem
    @EnvironmentObject private var player: PlayerModel

    private var isCurrent: Bool { item.videoId != nil && player.current?.videoId == item.videoId }

    var body: some View {
        HStack(spacing: 0) {
            Artwork(url: item.thumbnailURL, cornerRadius: 7)
                .frame(width: VideoThumbnails.width(item.isVideo, height: 48), height: 48)
                .thumbnailBorder(cornerRadius: 7)
                .overlay { if isCurrent && player.isPlaying { SearchPlayingBars() } }
            Spacer().frame(width: 12)
            VStack(alignment: .leading, spacing: 0) {
                Text(item.title)
                    .font(Typo.titleMedium)
                    .foregroundStyle(Theme.onBackground)
                    .lineLimit(1)
                Text(item.subtitle)
                    .font(Typo.bodyMedium)
                    .foregroundStyle(Theme.onSurfaceVariant)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if let song = item.song {
                Menu { SongMenuItems(song: song) } label: { RowMoreGlyph() }
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }
}

/// A square shelf card (ShelfCard): 150pt, 12pt corners, title and subtitle.
struct ShelfCard: View {
    let item: ShelfItem
    var size: CGFloat = Theme.shelfCardWidth
    @EnvironmentObject private var player: PlayerModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Artwork(url: item.thumbnailURL, cornerRadius: 12)
                .frame(width: size, height: size)
                .thumbnailBorder(cornerRadius: 12)
                .overlay {
                    if let videoId = item.videoId, player.current?.videoId == videoId, player.isPlaying {
                        SearchPlayingBars()
                    }
                }
            Spacer().frame(height: 10)
            Text(item.title)
                .font(Typo.titleMedium)
                .foregroundStyle(Theme.onBackground)
                .lineLimit(1)
            Text(ShelfText.cardSubtitle(item.subtitle))
                .font(Typo.bodyMedium)
                .foregroundStyle(Theme.onSurfaceVariant)
                .lineLimit(1)
        }
        .frame(width: size, alignment: .leading)
    }
}

/// A widescreen card for a music video (VideoShelfCard): 248pt, 16:9.
struct VideoShelfCard: View {
    let item: ShelfItem
    var width: CGFloat = 248
    @EnvironmentObject private var player: PlayerModel

    var body: some View {
        // Square video thumbnails: the shelf's cards take an album's size (VIDEO_CARD_WIDTH).
        let width = VideoThumbnails.square ? Theme.shelfCardWidth : self.width
        VStack(alignment: .leading, spacing: 0) {
            Artwork(url: item.thumbnailURL, cornerRadius: 12)
                .frame(width: width, height: VideoThumbnails.square ? width : width * 9 / 16)
                .thumbnailBorder(cornerRadius: 12)
                .overlay {
                    if let videoId = item.videoId, player.current?.videoId == videoId, player.isPlaying {
                        SearchPlayingBars()
                    }
                }
            Spacer().frame(height: 10)
            Text(item.title)
                .font(Typo.titleMedium)
                .foregroundStyle(Theme.onBackground)
                .lineLimit(1)
            Text(ShelfText.cardSubtitle(item.subtitle))
                .font(Typo.bodyMedium)
                .foregroundStyle(Theme.onSurfaceVariant)
                .lineLimit(1)
        }
        .frame(width: width, alignment: .leading)
    }
}

/// A shelf heading (SectionHeader in HomeScreen.kt).
struct SectionHeader: View {
    let title: String
    var subtitle: String? = nil
    var showAll: (() -> Void)? = nil
    /// An artist's or an album's own sections (DetailScreen's SectionHeading):
    /// the larger title, and Tout afficher in the page's colour.
    var prominent = false
    var tint: Color = Theme.primary

    var body: some View {
        HStack(alignment: .center, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                Text(ShelfText.title(title))
                    .font(prominent ? Typo.headlineMedium : Typo.titleMedium)
                    .foregroundStyle(Theme.onBackground)
                    .lineLimit(2)
                if let subtitle, !subtitle.trimmingCharacters(in: .whitespaces).isEmpty {
                    Text(ShelfText.subtitle(subtitle))
                        .font(Typo.bodyMedium)
                        .foregroundStyle(Theme.onSurfaceVariant)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            if let showAll {
                Button(action: showAll) {
                    Text("Tout afficher")
                        .font(Typo.titleSmall)
                        .foregroundStyle(tint)
                        .padding(.leading, 12)
                        .padding(.vertical, 4)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, Theme.gutter)
        .padding(.top, 10)
        .padding(.bottom, prominent ? 8 : 10)
    }
}

/// A Home shelf: track rows four to a column (RecentShelf), widescreen video
/// cards, or square cards (Shelf).
struct ShelfSection: View {
    let shelf: HomeShelf
    /// The first shelf, titled "Recents", is drawn as rows whatever it holds.
    var index = 1
    /// Cards shown before Tout afficher takes over (an artist's rows stop at five).
    var maxItems: Int? = nil
    /// On an artist's or an album's page: the page's own heading, as Android
    /// draws those carousels (SectionHeading, 22 pt above each).
    var prominent = false
    var tint: Color = Theme.primary

    private var capped: Bool { maxItems.map { shelf.items.count > $0 } ?? false }
    private var visibleItems: [ShelfItem] { maxItems.map { Array(shelf.items.prefix($0)) } ?? shelf.items }

    private var asRows: Bool {
        shelf.layout == .list
            || (index == 0 && shelf.title.trimmingCharacters(in: .whitespaces).caseInsensitiveCompare("Recents") == .orderedSame)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHeader(title: shelf.title, subtitle: shelf.strapline,
                          showAll: capped ? { ShelfGridView.open(shelf) } : nil,
                          prominent: prominent, tint: tint)
            if asRows {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(Array(stride(from: 0, to: shelf.items.count, by: 4)), id: \.self) { start in
                            VStack(spacing: 0) {
                                ForEach(shelf.items[start..<min(start + 4, shelf.items.count)]) { item in
                                    ShelfItemButton(item: item) { ItemRow(item: item) }
                                }
                            }
                            .containerRelativeFrame(.horizontal) { width, _ in Theme.trackColumnWidth(width) }
                        }
                    }
                    .scrollTargetLayout()
                }
                .contentMargins(.horizontal, Theme.gutter, for: .scrollContent)
                .scrollTargetBehavior(.viewAligned)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(visibleItems) { item in
                            ShelfItemButton(item: item) {
                                if shelf.layout == .video { VideoShelfCard(item: item) } else { ShelfCard(item: item) }
                            }
                        }
                    }
                    .scrollTargetLayout()
                }
                .contentMargins(.horizontal, Theme.gutter, for: .scrollContent)
                .scrollTargetBehavior(.viewAligned)
            }
        }
        .padding(.top, prominent ? 22 : 0)
        .padding(.bottom, prominent ? 0 : 26)
    }
}

/// An empty or failed page, with its action (MessageState).
struct MessageState: View {
    let message: String
    var actionLabel: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 16) {
            Text(message)
                .font(Typo.bodyLarge)
                .foregroundStyle(Theme.onSurfaceVariant)
                .multilineTextAlignment(.center)
            if let actionLabel, let action {
                Button(action: action) {
                    Text(actionLabel)
                        .font(Typo.scaled(14, .medium))
                        .foregroundStyle(Theme.onPrimary)
                        .padding(.horizontal, 24)
                        .padding(.vertical, 8)
                        .frame(minHeight: 40)
                        .background(Theme.primary, in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, Theme.gutter + 6)
        .padding(.vertical, 48)
    }
}

/// Home's invitation to sign in (SignInBanner): a drifting mesh card with a
/// white "Sign in with Google" pill.
struct SignInBanner: View {
    var motion = true
    let action: () -> Void
    @GestureState private var pressed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Se connecter à YouTube Music")
                .font(Typo.scaled(22, .bold))
                .foregroundStyle(.white)
            Spacer().frame(height: 16)
            HStack(spacing: 8) {
                GoogleG().frame(width: 18, height: 18)
                Text("Se connecter avec Google")
                    .font(Typo.scaled(15, .semibold))
                    .foregroundStyle(.black)
            }
            .padding(.leading, 16)
            .padding(.trailing, 20)
            .padding(.vertical, 10)
            .background(.white, in: Capsule())
        }
        .padding(.horizontal, 20)
        .padding(.top, 20)
        .padding(.bottom, 18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { CyclingMesh(running: motion, blurRadius: 36, driftMillis: 6_000) }
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .scaleEffect(pressed ? 0.98 : 1)
        .animation(.spring(response: 0.25, dampingFraction: 1), value: pressed)
        .contentShape(Rectangle())
        .onTapGesture(perform: action)
        .simultaneousGesture(DragGesture(minimumDistance: 0).updating($pressed) { _, state, _ in state = true })
        .padding(.horizontal, Theme.gutter)
        .padding(.vertical, 8)
    }
}

/// Google's four-colour G (ic_google_g).
struct GoogleG: View {
    var body: some View {
        GeometryReader { geometry in
            let s = min(geometry.size.width, geometry.size.height)
            let line = s * 0.2
            ZStack {
                Circle().trim(from: 0.0, to: 0.125).stroke(Color(hex: 0x4285F4), lineWidth: line)
                Circle().trim(from: 0.125, to: 0.375).stroke(Color(hex: 0x34A853), lineWidth: line)
                Circle().trim(from: 0.375, to: 0.625).stroke(Color(hex: 0xFBBC05), lineWidth: line)
                Circle().trim(from: 0.625, to: 0.875).stroke(Color(hex: 0xEA4335), lineWidth: line)
                Rectangle().fill(Color(hex: 0x4285F4))
                    .frame(width: s * 0.45, height: line)
                    .offset(x: s * 0.2)
            }
            .padding(line / 2)
            .frame(width: s, height: s)
        }
    }
}

// MARK: - Shelf titles

/// YouTube's English shelf names, put into the app's language
/// (localizeShelfTitle / localizeCardSubtitle in HomeScreen.kt).
enum ShelfText {
    private static let titles: [String: String] = [
        "recents": "Récents", "recently played": "Récents",
        "playlists": "Playlists", "albums": "Albums", "album": "Albums",
        "artists": "Artistes", "subscriptions": "Abonnements",
        "trending community playlists": "Playlists communautaires tendances",
        "featured playlists for you": "Playlists recommandées pour vous",
        "quick picks": "Sélection rapide", "listen again": "Réécouter",
        "mixed for you": "Mix pour vous", "forgotten favorites": "Favoris oubliés",
        "recommended music videos": "Clips recommandés", "from your library": "De votre bibliothèque",
        "charts": "Classements", "new releases": "Nouveautés", "top music videos": "Meilleurs clips vidéo",
        "for you": "Pour vous", "hits today": "Tubes du moment", "today's hits": "Tubes du moment",
        "artists on the rise": "Artistes émergents", "concerts": "Concerts", "trending": "Tendances",
    ]

    static func title(_ title: String) -> String {
        let trimmed = title.trimmingCharacters(in: .whitespaces)
        let lower = trimmed.lowercased()
        if let known = titles[lower] { return known }
        if lower.hasPrefix("similar to") { return "Similaire à " + trimmed.dropFirst(10).trimmingCharacters(in: .whitespaces) }
        if lower.hasPrefix("shorts") { return "Shorts" }
        return title
    }

    static func subtitle(_ subtitle: String) -> String {
        switch subtitle.trimmingCharacters(in: .whitespaces).lowercased() {
        case "top tunes right now": return "Morceaux incontournables"
        case "from the community": return "De la communauté"
        case "youtube charts": return "Classements YouTube"
        default: return subtitle
        }
    }

    static func cardSubtitle(_ subtitle: String) -> String {
        guard !subtitle.trimmingCharacters(in: .whitespaces).isEmpty else { return subtitle }
        return subtitle.components(separatedBy: " • ").map { part -> String in
            let trimmed = part.trimmingCharacters(in: .whitespaces)
            let lower = trimmed.lowercased()
            switch lower {
            case "song", "titre": return "Morceau"
            case "single": return "Single"
            case "chart": return "Classement"
            case "playlist": return "playlist"
            default: break
            }
            func count(_ suffixes: [String], _ format: String) -> String? {
                guard suffixes.contains(where: { lower.hasSuffix($0) }), let space = trimmed.lastIndex(of: " ") else { return nil }
                let number = trimmed[..<space].trimmingCharacters(in: .whitespaces)
                return number.contains(where: \.isNumber) ? String(format: format, number) : nil
            }
            return count([" views", " view"], "%@ vues")
                ?? count([" plays", " play"], "%@ écoutes")
                ?? count([" songs", " song"], "%@ morceaux")
                ?? part
        }.joined(separator: " • ")
    }
}

// MARK: - Skeletons

/// A grey block with a light band sweeping across it every 1.4 s (ShimmerBox).
/// One repeating animation run by the render server: no body is rebuilt per
/// frame, so a page full of skeletons costs nothing on the main thread.
struct ShimmerBox: View {
    var cornerRadius: CGFloat = 6
    @State private var sweeping = false

    var body: some View {
        Theme.surfaceVariant
            .overlay {
                GeometryReader { geometry in
                    let width = max(geometry.size.width, 1)
                    let band = width * 0.5
                    LinearGradient(
                        colors: [Theme.onSurfaceVariant.opacity(0), Theme.onSurfaceVariant.opacity(0.16),
                                 Theme.onSurfaceVariant.opacity(0)],
                        startPoint: .leading, endPoint: .trailing
                    )
                    .frame(width: band)
                    .offset(x: sweeping ? width + band : -band)
                    .animation(.linear(duration: 1.4).repeatForever(autoreverses: false), value: sweeping)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .onAppear { sweeping = true }
    }
}

enum Skeleton {
    static let titleWidths: [CGFloat] = [0.68, 0.46, 0.58, 0.74, 0.52]
    static let subtitleWidths: [CGFloat] = [0.34, 0.44, 0.27, 0.38, 0.31]
}

/// A line of a skeleton, a fraction of the width.
struct SkeletonLine: View {
    let fraction: CGFloat
    let height: CGFloat

    var body: some View {
        GeometryReader { geometry in
            ShimmerBox(cornerRadius: 4).frame(width: geometry.size.width * fraction, height: height)
        }
        .frame(height: height)
    }
}

struct SectionHeaderSkeleton: View {
    var index = 0

    var body: some View {
        SkeletonLine(fraction: Skeleton.titleWidths[index % 5] * 0.7, height: 18)
            .padding(.horizontal, Theme.gutter)
            .padding(.vertical, 10)
    }
}

struct SongRowSkeleton: View {
    var index = 0
    var circular = false

    var body: some View {
        HStack(spacing: 14) {
            ShimmerBox(cornerRadius: circular ? 26 : 8).frame(width: 52, height: 52)
            VStack(alignment: .leading, spacing: 7) {
                SkeletonLine(fraction: Skeleton.titleWidths[index % 5], height: 14)
                SkeletonLine(fraction: Skeleton.subtitleWidths[index % 5], height: 11)
            }
        }
        .padding(.horizontal, Theme.gutter)
        .padding(.vertical, 8)
    }
}

struct CompactSongRowSkeleton: View {
    var index = 0

    var body: some View {
        HStack(spacing: 12) {
            ShimmerBox(cornerRadius: 7).frame(width: 48, height: 48)
            VStack(alignment: .leading, spacing: 6) {
                SkeletonLine(fraction: Skeleton.titleWidths[index % 5], height: 14)
                SkeletonLine(fraction: Skeleton.subtitleWidths[index % 5], height: 11)
            }
        }
        .padding(.vertical, 7)
    }
}

/// A shelf of three cards, while the feed loads (ShelfSkeleton).
struct ShelfSkeleton: View {
    var index = 0
    var cardWidth: CGFloat = Theme.shelfCardWidth
    var cardCorner: CGFloat = 12

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHeaderSkeleton(index: index)
            HStack(alignment: .top, spacing: 14) {
                ForEach(0..<3, id: \.self) { card in
                    VStack(alignment: .leading, spacing: 0) {
                        ShimmerBox(cornerRadius: cardCorner).frame(width: cardWidth, height: cardWidth)
                        Spacer().frame(height: 12)
                        SkeletonLine(fraction: Skeleton.titleWidths[card % 5], height: 13)
                        Spacer().frame(height: 6)
                        SkeletonLine(fraction: Skeleton.subtitleWidths[card % 5], height: 11)
                    }
                    .frame(width: cardWidth)
                }
            }
            .padding(.horizontal, Theme.gutter)
            .frame(maxWidth: .infinity, alignment: .leading)
            .clipped()
        }
        .padding(.bottom, 26)
    }
}

/// Three shelves (feedSkeleton).
struct FeedSkeleton: View {
    var shelves = 3

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(0..<shelves, id: \.self) { ShelfSkeleton(index: $0) }
        }
    }
}

/// Recents while it loads (recentlyPlayedSkeleton).
struct RecentlyPlayedSkeleton: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SkeletonLine(fraction: Skeleton.titleWidths[0] * 0.7, height: 18)
                .padding(.horizontal, Theme.gutter)
                .padding(.vertical, 10)
            VStack(spacing: 0) {
                ForEach(0..<4, id: \.self) { CompactSongRowSkeleton(index: $0) }
            }
            .containerRelativeFrame(.horizontal) { width, _ in Theme.trackColumnWidth(width) }
            .padding(.horizontal, Theme.gutter)
        }
        .padding(.bottom, 26)
    }
}

/// A track list while it loads (songListSkeleton).
struct SongListSkeleton: View {
    var count = 8
    var circular = false

    var body: some View {
        VStack(spacing: 0) {
            ForEach(0..<count, id: \.self) { SongRowSkeleton(index: $0, circular: circular) }
        }
    }
}

/// Every card of a shelf as a grid (ArtistShelfGridPage), behind Tout afficher.
/// The shelf is held here by a token the route carries, since it is already in hand.
struct ShelfGridView: View {
    static let routePrefix = "shelf:"
    @MainActor private static var shelves: [String: HomeShelf] = [:]

    @MainActor static func open(_ shelf: HomeShelf) {
        let token = routePrefix + shelf.id.uuidString
        shelves[token] = shelf
        Navigator.shared.open(BrowseRoute(browseId: token, title: shelf.title))
    }

    @MainActor static func shelf(for token: String) -> HomeShelf? { shelves[token] }

    let title: String
    let items: [ShelfItem]
    @State private var width: CGFloat = 0

    var body: some View {
        ScrollView {
            ShelfGrid(items: items, width: width)
                .padding(.top, 8)
                .padding(.bottom, 16)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .background(Theme.background)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.large)
        .miniPlayerInset()
    }
}

/// Cards in as many columns as fit at 140pt or wider (libraryGrid).
struct ShelfGrid: View {
    let items: [ShelfItem]
    let width: CGFloat

    var body: some View {
        let grid = Theme.libraryGrid(max(width - Theme.gutter * 2, 1))
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(grid.cardWidth), spacing: Theme.libraryGridSpacing, alignment: .top),
                                 count: grid.columns),
                  alignment: .leading, spacing: 20) {
            ForEach(items) { item in
                ShelfItemButton(item: item) { ShelfCard(item: item, size: grid.cardWidth) }
            }
        }
        .padding(.horizontal, Theme.gutter)
    }
}
