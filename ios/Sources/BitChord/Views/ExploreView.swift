import SwiftUI

/// Explore (ExploreScreen.kt): every mood and genre as one grid of tinted
/// sleeves, the server's grouping deciding only the order. Each card borrows
/// the first cover of the playlists it opens, fetched four at a time after
/// the grid is up.
struct ExploreView: View {
    private enum Phase { case loading, failure(String), loaded }

    @State private var moods: [MoodItem] = []
    @State private var phase: Phase = .loading
    private var moodsFailed: Bool {
        if case .failure = phase { return moods.isEmpty }
        return false
    }
    @State private var width: CGFloat = 0

    static let spacing: CGFloat = 12
    static let cardAspect: CGFloat = 1.72
    static let corner: CGFloat = 18
    static let minCardWidth: CGFloat = 220
    static let maxColumns = 6

    /// As many columns as fit at 220 pt or wider, never fewer than two.
    static func columns(_ width: CGFloat) -> Int {
        let row = width - Theme.gutter * 2
        return min(max(Int((row + spacing) / (minCardWidth + spacing)), 2), maxColumns)
    }

    var body: some View {
        let count = Self.columns(width)
        let grid = Array(repeating: GridItem(.flexible(), spacing: Self.spacing), count: count)
        ScrollView {
            switch phase {
            case .loading where moods.isEmpty:
                LazyVGrid(columns: grid, spacing: Self.spacing) {
                    ForEach(0..<(6 * count), id: \.self) { _ in
                        ShimmerBox(cornerRadius: Self.corner).aspectRatio(Self.cardAspect, contentMode: .fit)
                    }
                }
                .padding(.horizontal, Theme.gutter)
                .padding(.top, 6)
            case .failure(let message) where moods.isEmpty:
                MessageState(message: message, actionLabel: "Réessayer") { Task { await load() } }
            default:
                LazyVGrid(columns: grid, spacing: Self.spacing) {
                    ForEach(moods, id: \.key) { mood in
                        NavigationLink(value: BrowseRoute(browseId: mood.browseId, params: mood.params, title: mood.title)) {
                            MoodGenreSleeve(mood: mood)
                                .aspectRatio(Self.cardAspect, contentMode: .fit)
                                .clipShape(RoundedRectangle(cornerRadius: Self.corner, style: .continuous))
                                .contentShape(RoundedRectangle(cornerRadius: Self.corner, style: .continuous))
                                .modifier(ZoomSource(route: BrowseRoute(browseId: mood.browseId, params: mood.params, title: mood.title)))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, Theme.gutter)
                .padding(.top, 6)
                .padding(.bottom, Self.spacing)
            }
        }
        .animation(.easeInOut(duration: 0.3), value: moods.isEmpty)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .background(Theme.background)
        .navigationTitle("Explorer")
        .refreshable { await load() }
        // Back on the tab, covers whose search was cut short (the tab left
        // mid-way cancels its task) are looked for again.
        .task { if moods.isEmpty { await load() } else { await loadArtwork() } }
        .reloadOnReconnect(when: moodsFailed) { await load() }
        .browseDestinations()
        .miniPlayerInset()
    }

    private func load() async {
        if moods.isEmpty { phase = .loading }
        do {
            var seen = Set<String>()
            let items = try await InnerTube.shared.moods()
                .flatMap(\.items)
                .filter { seen.insert($0.key).inserted }
            guard !items.isEmpty else {
                if moods.isEmpty { phase = .failure("Rien à explorer pour le moment") }
                return
            }
            // A refresh keeps the covers already found.
            let known = Dictionary(moods.map { ($0.key, $0.thumbnailURL) }, uniquingKeysWith: { a, _ in a })
            let saved = Self.savedCovers
            moods = items.map { item in
                var item = item
                item.thumbnailURL = (known[item.key] ?? nil) ?? saved[item.key].flatMap(URL.init(string:))
                return item
            }
            phase = .loaded
            await loadArtwork()
        } catch {
            if moods.isEmpty { phase = .failure(error.localizedDescription) }
        }
    }

    /// The covers found before, by category: there at once on the next launch.
    private static let coversKey = "explore.covers"
    private static var savedCovers: [String: String] {
        UserDefaults.standard.dictionary(forKey: coversKey) as? [String: String] ?? [:]
    }

    private static func saveCovers(_ moods: [MoodItem]) {
        var map = savedCovers
        for mood in moods { if let url = mood.thumbnailURL { map[mood.key] = url.absoluteString } }
        UserDefaults.standard.set(map, forKey: coversKey)
    }

    /// Category buttons carry no picture: each takes the first cover of the
    /// shelves it opens, four requests at a time.
    private func loadArtwork() async {
        defer { Self.saveCovers(moods) }
        let wanted = moods.filter { $0.thumbnailURL == nil && $0.params != nil }
        await withTaskGroup(of: (String, URL?).self) { group in
            var pending = wanted.makeIterator()
            func next() -> Bool {
                guard let mood = pending.next(), let params = mood.params else { return false }
                group.addTask {
                    let shelves = (try? await InnerTube.shared.moodShelves(params)) ?? []
                    return (mood.key, shelves.lazy.flatMap(\.items).compactMap(\.thumbnailURL).first)
                }
                return true
            }
            for _ in 0..<4 { _ = next() }
            for await (key, url) in group {
                if let url, let index = moods.firstIndex(where: { $0.key == key }) {
                    moods[index].thumbnailURL = url
                }
                _ = next()
            }
        }
    }
}

/// A solid stripe down the left and the category's cover filling the rest,
/// redrawn as a duotone of the stripe's colour (MoodGenreSleeve), so every
/// card reads as one tinted sleeve.
struct MoodGenreSleeve: View {
    let mood: MoodItem
    var titleFont: Font = .system(size: 16, weight: .bold)

    static let stripeFraction: CGFloat = 0.28

    var body: some View {
        let tone = MoodTone(mood)
        GeometryReader { geometry in
            let artWidth = geometry.size.width * (1 - Self.stripeFraction)
            ZStack(alignment: .topLeading) {
                Color(hex: tone.stripe)
                ZStack {
                    Color(hex: tone.placeholder)
                    if let url = mood.thumbnailURL {
                        CachedAsyncImage(url: url, transaction: Transaction(animation: .easeOut(duration: 0.2))) { phase in
                            if case .success(let image) = phase {
                                image.resizable().scaledToFill()
                                    .frame(width: artWidth, height: geometry.size.height)
                                    .clipped()
                                    .modifier(Duotone(shadow: tone.shadow, highlight: tone.highlight))
                            } else {
                                // Something must be on screen while the cover comes:
                                // a view that is not there never starts its loading task.
                                Color.clear
                            }
                        }
                    }
                }
                .frame(width: artWidth, height: geometry.size.height)
                .clipped()
                .offset(x: geometry.size.width - artWidth)
                // Pale stripes would swallow white type; a soft shade keeps it legible.
                LinearGradient(
                    stops: [.init(color: .black.opacity(0.24), location: 0), .init(color: .clear, location: 0.62)],
                    startPoint: .top, endPoint: .bottom
                )
                Text(mood.title)
                    .font(titleFont)
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.35), radius: 3, x: 0, y: 1)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
            }
        }
    }
}

/// Each pixel's luminance mapped onto the ramp shadow → highlight: the
/// highlight drawn over the shadow through a mask as opaque as the pixel is bright.
private struct Duotone: ViewModifier {
    let shadow: UInt32
    let highlight: UInt32

    func body(content: Content) -> some View {
        ZStack {
            Color(hex: shadow)
            Color(hex: highlight).mask { content.luminanceToAlpha() }
        }
    }
}

/// The card's colours: YouTube's stripe colour (or a muted fallback picked
/// by the title) darkened a touch, and the duotone ramp around it.
struct MoodTone {
    let stripe: UInt32
    let shadow: UInt32
    let highlight: UInt32
    let placeholder: UInt32

    init(_ mood: MoodItem) {
        let base = mood.color.map { $0 & 0xFFFFFF } ?? Self.fallback(mood.title)
        stripe = Self.lerp(base, 0x000000, 0.08)
        shadow = Self.lerp(base, 0x000000, 0.68)
        highlight = Self.lerp(base, 0xFFFFFF, 0.32)
        placeholder = Self.lerp(shadow, highlight, 0.45)
    }

    static let fallbacks: [UInt32] = [0xCC6A55, 0xC07A92, 0x9C8AC0, 0x8090C8, 0xD0A060, 0x6A88B0, 0x7AAED0, 0x86B890]

    /// Java's String.hashCode, so a title gets the same colour as on Android.
    static func fallback(_ title: String) -> UInt32 {
        var hash: Int32 = 0
        for unit in title.utf16 { hash = hash &* 31 &+ Int32(unit) }
        return fallbacks[Int(hash & Int32.max) % fallbacks.count]
    }

    static func lerp(_ a: UInt32, _ b: UInt32, _ t: Double) -> UInt32 {
        func channel(_ shift: UInt32) -> UInt32 {
            let x = Double((a >> shift) & 0xFF), y = Double((b >> shift) & 0xFF)
            return UInt32((x + (y - x) * t).rounded()) << shift
        }
        return channel(16) | channel(8) | channel(0)
    }
}

/// A mood or genre opened from Explore (MoodGenrePlaylistsScreen): its name
/// large, then the playlist shelves it holds.
struct MoodGenrePlaylistsView: View {
    static let browseId = "FEmusic_moods_and_genres_category"

    let title: String
    let params: String

    @State private var shelves: [HomeShelf] = []
    @State private var failure: String?
    @State private var loading = true

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                Text(title)
                    .font(Typo.displayLarge)
                    .foregroundStyle(Theme.onBackground)
                    .lineLimit(1)
                    .padding(.horizontal, Theme.gutter)
                    .padding(.vertical, 8)
                if loading && shelves.isEmpty {
                    FeedSkeleton()
                } else if let failure, shelves.isEmpty {
                    MessageState(message: failure, actionLabel: "Réessayer") { Task { await load() } }
                } else {
                    ForEach(shelves) { ShelfSection(shelf: $0) }
                }
            }
        }
        .background(Theme.background)
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .task { if shelves.isEmpty { await load() } }
        .reloadOnReconnect(when: failure != nil && shelves.isEmpty) { await load() }
        .miniPlayerInset()
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            // The same answer the card's cover came from, so usually already in hand.
            let fetched = try await InnerTube.shared.moodShelves(params)
            if fetched.isEmpty {
                failure = "Rien à explorer pour le moment"
            } else {
                shelves = fetched
                failure = nil
            }
        } catch {
            failure = error.localizedDescription
        }
    }
}
