import SwiftUI
import UIKit

// MARK: - State

/// The Replay's numbers for the period picked (ReplayState): read off the
/// monthly files each time it opens, so whatever was played since is on it.
@MainActor
final class ReplayModel: ObservableObject {
    @Published var period: ReplayPeriod = .allTime {
        didSet { if period != oldValue { Task { await load() } } }
    }
    @Published private(set) var summary: ReplaySummary?
    @Published private(set) var loading = true
    @Published private(set) var memberSince: String?
    private var refresh: Task<Void, Never>?

    init() {
        // A picture or a genre that lands while the page is open is drawn on it.
        ArtistFacts.shared.onChange = { [weak self] in
            Task { @MainActor in self?.reloadSoon() }
        }
    }

    private func reloadSoon() {
        refresh?.cancel()
        refresh = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled else { return }
            await self?.load()
        }
    }

    func load() async {
        // Only the first read shows a spinner; another period keeps the last charts up.
        loading = summary == nil
        let period = self.period
        let (result, since) = await Task.detached(priority: .userInitiated) {
            (ListeningStats.shared.summary(period), ListeningStats.shared.memberSince())
        }.value
        guard period == self.period else { return }
        summary = result
        memberSince = since
        loading = false
    }
}

// MARK: - Formatting (ReplayModel.kt)

enum ReplayFormat {
    /// "12 min", "2 h 05 min", "1 234 min", as French writes them.
    static func listening(_ ms: Int64) -> String {
        let minutes = ms / 60_000
        if minutes < 60 { return "\(minutes) min" }
        if minutes < 1_440 { return "\(minutes / 60) h \(String(format: "%02d", Int(minutes % 60))) min" }
        return "\(grouped(minutes)) min"
    }

    static func minutes(_ ms: Int64) -> String { grouped(ms / 60_000) }

    /// Thousands set apart with a thin space, "1 234" (made once: this runs per frame in the counters).
    private static let thousands: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.locale = Locale(identifier: "fr_FR")
        return formatter
    }()

    static func grouped(_ value: Int64) -> String {
        thousands.string(from: NSNumber(value: value)) ?? "\(value)"
    }

    static func plays(_ count: Int) -> String {
        "\(grouped(Int64(count))) \(count == 1 ? "écoute" : "écoutes")"
    }

    static func hour(_ hour: Int) -> String {
        switch hour {
        case 0: return "minuit"
        case 12: return "midi"
        default: return "\(hour) h"
        }
    }

    /// `2026-08-14` as "14 août".
    static func day(_ iso: String) -> String {
        let parser = DateFormatter()
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.dateFormat = "yyyy-MM-dd"
        guard let date = parser.date(from: iso) else { return iso }
        let out = DateFormatter()
        out.locale = Locale(identifier: "fr_FR")
        out.dateFormat = "d MMMM"
        return out.string(from: date)
    }

    /// The heading's line under "Replay" (localizedLabel).
    static func label(_ period: ReplayPeriod) -> String {
        switch period {
        case .thisWeek: return "Cette semaine"
        case .thisMonth:
            let out = DateFormatter()
            out.locale = Locale(identifier: "fr_FR")
            out.dateFormat = "MMMM yyyy"
            let text = out.string(from: Date())
            return text.prefix(1).uppercased() + text.dropFirst()
        case .thisYear: return String(Calendar.current.component(.year, from: Date()))
        case .allTime: return "Depuis toujours"
        }
    }
}

enum ReplayStoryPage: Int, CaseIterable, Identifiable {
    case minutes, songs, artists, albums
    var id: Int { rawValue }
}

/// One of the headline facts (ReplayHeroCard).
struct ReplayHeroCard: Identifiable {
    let label: String
    let value: String
    let detail: String?
    let artworkURL: URL?
    let page: ReplayStoryPage
    var id: String { label }
}

extension ReplaySummary {
    /// Minutes, then the top song, artist and album; an empty category is left out.
    var cards: [ReplayHeroCard] {
        var cards = [ReplayHeroCard(
            label: "Minutes écoutées",
            value: ReplayFormat.minutes(totalMs),
            detail: "\(ReplayFormat.plays(totalPlays)) · \(ReplayFormat.label(period))",
            artworkURL: songs.first?.song.thumbnailURL,
            page: .minutes
        )]
        if let top = songs.first {
            cards.append(ReplayHeroCard(label: "Meilleure chanson", value: top.song.title,
                                        detail: "\(top.song.artist) · \(ReplayFormat.plays(top.plays))",
                                        artworkURL: top.song.thumbnailURL, page: .songs))
        }
        if let top = artists.first {
            cards.append(ReplayHeroCard(label: "Meilleur artiste", value: top.title,
                                        detail: "\(ReplayFormat.listening(top.ms)) · \(ReplayFormat.plays(top.plays))",
                                        artworkURL: top.artworkURL, page: .artists))
        }
        if let top = albums.first {
            cards.append(ReplayHeroCard(label: "Meilleur album", value: top.title,
                                        detail: [top.subtitle, ReplayFormat.listening(top.ms)].compactMap { $0 }.joined(separator: " · "),
                                        artworkURL: top.artworkURL, page: .albums))
        }
        return cards
    }
}

// MARK: - Colours

extension MeshPalette {
    /// The four quadrants of a picture, for a mesh washed in it.
    static func quadrants(of image: UIImage) -> MeshPalette {
        guard let cg = image.cgImage else { return .fallback }
        var pixels = [UInt8](repeating: 0, count: 2 * 2 * 4)
        guard let context = CGContext(data: &pixels, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 8,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return .fallback }
        context.interpolationQuality = .medium
        context.draw(cg, in: CGRect(x: 0, y: 0, width: 2, height: 2))
        let colors = stride(from: 0, to: 16, by: 4).map { i in
            Color(red: Double(pixels[i]) / 255, green: Double(pixels[i + 1]) / 255, blue: Double(pixels[i + 2]) / 255)
        }
        return MeshPalette(colors: colors)
    }

    static func load(_ url: URL?) async -> MeshPalette {
        guard let image = await ArtPalette.image(for: url) else { return .fallback }
        return quadrants(of: image)
    }
}

/// A mesh washed in an artwork's colours, still.
struct ArtworkMesh: View {
    let url: URL?
    var blurRadius: CGFloat = 64
    @State private var palette = MeshPalette.fallback

    var body: some View {
        MeshGradientBackground(palette: palette, blurRadius: blurRadius)
            .task(id: url) { palette = await MeshPalette.load(url) }
    }
}

// MARK: - Cards

/// A Replay fact as a credit card (ReplayCreditCard): the cover's colours
/// behind polished, embossed type, with the holder's name and since when.
struct ReplayCreditCard: View {
    let card: ReplayHeroCard
    let holder: String
    let memberSince: String?

    private static let ink = LinearGradient(colors: [Color(hex: 0xFFFFFF), Color(hex: 0xF3F4F8), Color(hex: 0xC9CCD6)],
                                            startPoint: .top, endPoint: .bottom)

    var body: some View {
        ZStack {
            ArtworkMesh(url: card.artworkURL, blurRadius: 34)
            LinearGradient(stops: [
                .init(color: .black.opacity(0.18), location: 0),
                .init(color: .black.opacity(0.30), location: 0.55),
                .init(color: .black.opacity(0.55), location: 1),
            ], startPoint: .top, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top) {
                    Text("VOTRE EXPÉRIENCE D'ÉCOUTE")
                        .font(.system(size: 11, weight: .bold))
                        .tracking(1.4)
                        .foregroundStyle(.white.opacity(0.72))
                    Spacer(minLength: 10)
                    BitChordLogo().fill(.white).frame(width: 34, height: 22)
                }
                Spacer(minLength: 0)
                Text(card.value)
                    .font(.system(size: 27, weight: .heavy))
                    .lineLimit(2)
                    .foregroundStyle(Self.ink)
                    .shadow(color: .black.opacity(0.6), radius: 2, y: 2.5)
                Text(card.label.uppercased())
                    .font(.system(size: 11, weight: .bold))
                    .tracking(1.8)
                    .foregroundStyle(.white.opacity(0.65))
                Spacer(minLength: 0)
                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 2) {
                        embossed((holder.isEmpty ? "Auditeur BitChord" : holder).uppercased(), size: 13)
                        if let detail = card.detail {
                            Text(detail)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.white.opacity(0.6))
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 10)
                    if let memberSince {
                        VStack(alignment: .trailing, spacing: 1) {
                            Text("MEMBRE DEPUIS")
                                .font(.system(size: 7, weight: .medium))
                                .tracking(0.8)
                                .foregroundStyle(.white.opacity(0.55))
                            embossed(memberSince, size: 12)
                        }
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 16)
        }
        .aspectRatio(1.586, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .shadow(color: .black.opacity(0.35), radius: 16, y: 6)
    }

    private func embossed(_ text: String, size: CGFloat) -> some View {
        Text(text)
            .font(.system(size: size, weight: .semibold, design: .monospaced))
            .tracking(1.6)
            .lineLimit(1)
            .foregroundStyle(Self.ink)
            .shadow(color: .black.opacity(0.6), radius: 2, y: 2.5)
    }
}

/// The wallet of cards, wherever it is drawn (ReplayCardRow).
struct ReplayCardRow: View {
    let cards: [ReplayHeroCard]
    let holder: String
    let memberSince: String?
    var gutter: CGFloat = Theme.gutter + 4
    let onOpen: (ReplayStoryPage) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 12) {
                ForEach(cards) { card in
                    Button { onOpen(card.page) } label: {
                        ReplayCreditCard(card: card, holder: holder, memberSince: memberSince)
                            .frame(width: 300)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, gutter)
            .padding(.vertical, 12)
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.viewAligned)
    }
}

/// The Library's way in to Replay: the cards, once there is listening to deal them.
struct LibraryReplayEntry: View {
    @StateObject private var model = ReplayModel()
    @ObservedObject private var account = AccountStore.shared
    @Binding var open: ReplayStoryPage?

    var body: some View {
        Group {
            if let summary = model.summary, !summary.isEmpty {
                ReplayCardRow(cards: summary.cards, holder: account.session?.name ?? "",
                              memberSince: model.memberSince, gutter: Theme.gutter) { open = $0 }
                    .padding(.vertical, -6)
            }
        }
        .task { await model.load() }
    }
}

// MARK: - Page

/// Replay (ReplayScreen): the heading and its period picker, the cards, the
/// charts, the shape of the listening, and the way to share it.
struct ReplayView: View {
    var landing: ReplayStoryPage = .minutes
    @StateObject private var model = ReplayModel()
    @ObservedObject private var account = AccountStore.shared
    @EnvironmentObject private var player: PlayerModel
    @State private var story: ReplayStoryPage?
    @State private var landed = false

    static let chartLength = 5

    private var holder: String { account.session?.name ?? "" }

    var body: some View {
        ZStack {
            ArtworkMesh(url: model.summary?.songs.first?.song.thumbnailURL)
                .ignoresSafeArea()
            LinearGradient(colors: [.black.opacity(0.30), .black.opacity(0.72), .black.opacity(0.88)],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        heading
                        content
                    }
                    .padding(.bottom, 24)
                }
                .onChange(of: model.summary == nil) {
                    guard !landed, model.summary != nil else { return }
                    landed = true
                    let targets: [ReplayStoryPage: String] = [.songs: "songs", .artists: "artists", .albums: "albums"]
                    if let target = targets[landing] { proxy.scrollTo(target, anchor: .top) }
                }
            }
        }
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .task { await model.load() }
        .fullScreenCover(item: $story) { page in
            if let summary = model.summary {
                ReplayStoriesView(summary: summary, holder: holder, memberSince: model.memberSince, start: page)
            }
        }
        .miniPlayerInset()
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Replay")
                .font(.system(size: 44, weight: .heavy))
            Text(model.summary.map { ReplayFormat.label($0.period) } ?? ReplayFormat.label(model.period))
                .font(Typo.titleMedium)
                .foregroundStyle(.white.opacity(0.6))
            periodPicker.padding(.top, 14)
        }
        .padding(.horizontal, Theme.gutter + 4)
        .padding(.top, 8)
        .padding(.bottom, 18)
    }

    /// The four stretches, as one rounded track with the picked one lit.
    private var periodPicker: some View {
        HStack(spacing: 2) {
            ForEach(ReplayPeriod.allCases) { period in
                let active = period == model.period
                Button { model.period = period } label: {
                    Text(period.tab)
                        .font(.system(size: 12, weight: .bold))
                        .lineLimit(1)
                        .foregroundStyle(active ? .black : .white.opacity(0.75))
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 8)
                        .background(active ? Color.white.opacity(0.92) : .clear,
                                    in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .animation(.easeInOut(duration: 0.16), value: active)
            }
        }
        .padding(3)
        .background(.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    @ViewBuilder private var content: some View {
        if model.loading && model.summary == nil {
            ProgressView().tint(.white.opacity(0.6)).frame(maxWidth: .infinity).padding(64)
        } else if let summary = model.summary, !summary.isEmpty {
            ReplayCardRow(cards: summary.cards, holder: holder, memberSince: model.memberSince) { story = $0 }
            actionRow(icon: "play.fill", label: "Lire votre Replay") { story = .minutes }
            chart(id: "songs", title: "Meilleures chansons",
                  rows: summary.songs.prefix(Self.chartLength).map {
                      ChartRow(title: $0.song.title, subtitle: $0.song.artist, artworkURL: $0.song.thumbnailURL, ms: $0.ms, plays: $0.plays)
                  }, songs: summary.songs.prefix(Self.chartLength).map(\.song)) { index in
                let songs = summary.songs.map(\.song)
                player.play(songs, startAt: index, source: "Replay")
            }
            chart(id: "artists", title: "Meilleurs artistes", circular: true,
                  rows: summary.artists.prefix(Self.chartLength).map { ChartRow($0) }) { index in
                openArtist(summary.artists[index])
            }
            chart(id: "albums", title: "Meilleurs albums",
                  rows: summary.albums.prefix(Self.chartLength).map { ChartRow($0) }) { index in
                let album = summary.albums[index]
                Navigator.shared.openAlbum(named: album.title, artist: album.subtitle, id: album.browseId)
            }
            if !summary.genres.isEmpty {
                chart(id: "genres", title: "Meilleurs genres",
                      rows: summary.genres.prefix(Self.chartLength).map { ChartRow($0) }) { _ in }
            } else if ArtistFacts.genresAvailable {
                note("Les genres apparaîtront à mesure que votre historique d'écoute grandit")
                    .padding(.horizontal, Theme.gutter + 4)
            }
            habits(summary)
            ReplayShareButton(summary: summary, holder: holder, memberSince: model.memberSince)
        } else {
            empty
        }
    }

    private var empty: some View {
        VStack(spacing: 8) {
            Text("Pas encore assez d'écoute")
                .font(Typo.titleLarge)
            Text(emptyDescription)
            .font(Typo.bodyMedium)
            .foregroundStyle(.white.opacity(0.6))
            .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 32)
        .padding(.vertical, 48)
    }

    private var emptyDescription: String {
        switch model.period {
        case .thisWeek: return "Écoutez encore quelques titres cette semaine pour débloquer votre Replay."
        case .thisMonth: return "Écoutez encore quelques chansons ce mois-ci pour débloquer votre Replay."
        default: return "Écoutez encore un peu et BitChord transformera votre historique en Replay."
        }
    }

    /// An artist is counted by name; without the id that rode along, the
    /// page is found by searching for the name.
    private func openArtist(_ artist: RankedEntry) {
        if let id = artist.browseId {
            Navigator.shared.open(BrowseRoute(browseId: id, title: artist.title))
            return
        }
        Task { @MainActor in
            let page = try? await InnerTube.shared.searchPage(artist.title, filter: .artists)
            let hit = page?.rows.lazy.compactMap { row -> BrowseItem? in
                if case .browse(let item) = row, item.browseId.hasPrefix("UC") { return item }
                return nil
            }.first
            if let hit { Navigator.shared.open(BrowseRoute(browseId: hit.browseId, title: hit.title)) }
        }
    }

    private func actionRow(icon: String, label: String, action: @escaping () -> Void) -> some View {
        ReplayActionRow(icon: icon, label: label, action: action)
    }

    struct ChartRow {
        var title: String
        var subtitle: String?
        var artworkURL: URL?
        var ms: Int64
        var plays: Int

        init(title: String, subtitle: String?, artworkURL: URL?, ms: Int64, plays: Int) {
            self.title = title
            self.subtitle = subtitle
            self.artworkURL = artworkURL
            self.ms = ms
            self.plays = plays
        }

        init(_ entry: RankedEntry) {
            self.init(title: entry.title, subtitle: entry.subtitle, artworkURL: entry.artworkURL, ms: entry.ms, plays: entry.plays)
        }
    }

    @ViewBuilder
    private func chart(id: String, title: String, circular: Bool = false, rows: [ChartRow],
                       songs: [Song] = [], onTap: @escaping (Int) -> Void) -> some View {
        if !rows.isEmpty {
            Text(title)
                .font(.system(size: 24, weight: .heavy))
                .padding(.horizontal, Theme.gutter + 4)
                .padding(.top, 8)
                .padding(.bottom, 10)
                .id(id)
            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                Button { onTap(index) } label: {
                    ReplayChartRow(rank: index + 1, row: row, circular: circular)
                }
                .buttonStyle(.plain)
                .contextMenu { if songs.indices.contains(index) { SongMenuItems(song: songs[index]) } }
            }
            Spacer().frame(height: 20)
        }
    }

    /// Your listening's shape: the distinct counts, the hour, the biggest day.
    private func habits(_ summary: ReplaySummary) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Votre profil d'écoute")
                .font(.system(size: 20, weight: .heavy))
                .padding(.bottom, 8)
            HStack(spacing: 10) {
                statTile("Chansons", summary.distinctSongs)
                statTile("Artistes", summary.distinctArtists)
                statTile("Albums", summary.distinctAlbums)
            }
            if let hour = summary.peakHour {
                note("Vous écoutez surtout vers \(ReplayFormat.hour(hour)).").padding(.top, 10)
            }
            if let day = summary.busiestDay {
                note("Votre plus grosse journée était le \(ReplayFormat.day(day)), avec \(ReplayFormat.listening(summary.busiestDayMs)) d'écoute.")
                    .padding(.top, 6)
            }
        }
        .padding(.horizontal, Theme.gutter + 4)
    }

    private func statTile(_ label: String, _ value: Int) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(ReplayFormat.grouped(Int64(value))).font(.system(size: 24, weight: .heavy))
            Text(label).font(Typo.labelMedium).foregroundStyle(.white.opacity(0.6))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func note(_ text: String) -> some View {
        Text(text).font(Typo.bodyMedium).foregroundStyle(.white.opacity(0.7))
    }
}

/// The page's two acts, drawn alike (ReplayActionRow).
struct ReplayActionRow: View {
    let icon: String
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon).font(.system(size: 16, weight: .semibold))
                Text(label).font(Typo.titleMedium)
                Spacer()
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).opacity(0.5)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .background(.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, Theme.gutter + 4)
        .padding(.vertical, 18)
    }
}

/// A chart line: rank (the first in red), art, title, "who · how long", plays.
struct ReplayChartRow: View {
    let rank: Int
    let row: ReplayView.ChartRow
    let circular: Bool

    var body: some View {
        HStack(spacing: 0) {
            Text("\(rank)")
                .font(.system(size: rank == 1 ? 20 : 16, weight: .heavy))
                .foregroundStyle(rank == 1 ? Theme.accentRed : .white.opacity(0.45))
                .frame(width: 28, alignment: .leading)
            Group {
                if let url = row.artworkURL {
                    Artwork(url: url, cornerRadius: circular ? 24 : 6)
                } else {
                    InitialTile(text: row.title)
                }
            }
            .frame(width: 48, height: 48)
            .clipShape(circular ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: 6, style: .continuous)))
            VStack(alignment: .leading, spacing: 2) {
                Text(row.title).font(.system(size: 16, weight: .semibold)).lineLimit(1)
                Text([row.subtitle, ReplayFormat.listening(row.ms)].compactMap { $0 }.joined(separator: " · "))
                    .font(Typo.bodyMedium)
                    .foregroundStyle(.white.opacity(0.55))
                    .lineLimit(1)
            }
            .padding(.leading, 12)
            Spacer(minLength: 8)
            if row.plays > 0 {
                Text("\(row.plays)").font(Typo.labelMedium).foregroundStyle(.white.opacity(0.45))
            }
        }
        .padding(.horizontal, Theme.gutter + 4)
        .padding(.vertical, 7)
        .contentShape(Rectangle())
    }
}

/// A name's first letter on a colour of its own, where there is no picture.
struct InitialTile: View {
    let text: String

    var body: some View {
        let hue = Double(abs(text.unicodeScalars.reduce(0) { ($0 &* 31) &+ Int($1.value) }) % 360) / 360
        let color = Color(hue: hue, saturation: 0.55, brightness: 0.6)
        ZStack {
            LinearGradient(colors: [color, color.opacity(0.55)], startPoint: .topLeading, endPoint: .bottomTrailing)
            Text(text.prefix(1).uppercased()).font(.system(size: 20, weight: .heavy)).foregroundStyle(.white)
        }
    }
}

// MARK: - Stories

/// "Lire votre Replay": each fact full screen, one after the other, a tap on
/// either side to step, the bar at the top filling as each one plays.
struct ReplayStoriesView: View {
    let summary: ReplaySummary
    let holder: String
    let memberSince: String?
    let start: ReplayStoryPage
    @Environment(\.dismiss) private var dismiss
    @State private var index = 0
    @State private var progress: Double = 0

    static let pageSeconds = 6.0

    private var pages: [ReplayHeroCard] { summary.cards }

    var body: some View {
        let card = pages[min(index, pages.count - 1)]
        ZStack {
            ArtworkMesh(url: card.artworkURL).ignoresSafeArea()
            Color.black.opacity(0.35).ignoresSafeArea()
            VStack(spacing: 0) {
                HStack(spacing: 4) {
                    ForEach(pages.indices, id: \.self) { i in
                        GeometryReader { geo in
                            Capsule().fill(.white.opacity(0.3))
                                .overlay(alignment: .leading) {
                                    Capsule().fill(.white)
                                        .frame(width: geo.size.width * (i < index ? 1 : i == index ? progress : 0))
                                }
                        }
                        .frame(height: 3)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.top, 8)
                HStack {
                    Spacer()
                    Button { dismiss() } label: {
                        Image(systemName: "xmark").font(.system(size: 16, weight: .bold)).padding(12)
                    }
                }
                Spacer()
                storyBody(card).padding(.horizontal, 28)
                Spacer()
                ReplayCreditCard(card: card, holder: holder, memberSince: memberSince)
                    .frame(maxWidth: 320)
                    .padding(.bottom, 32)
            }
            HStack(spacing: 0) {
                Color.clear.contentShape(Rectangle()).onTapGesture { step(-1) }
                Color.clear.contentShape(Rectangle()).onTapGesture { step(1) }
            }
            .padding(.top, 80)
        }
        .foregroundStyle(.white)
        .onAppear { index = pages.firstIndex { $0.page == start } ?? 0 }
        .task(id: index) {
            progress = 0
            let frames = Int(Self.pageSeconds * 30)
            for frame in 1...frames {
                try? await Task.sleep(for: .milliseconds(33))
                if Task.isCancelled { return }
                progress = Double(frame) / Double(frames)
            }
            step(1)
        }
    }

    @ViewBuilder private func storyBody(_ card: ReplayHeroCard) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(card.label.uppercased())
                .font(.system(size: 13, weight: .bold))
                .tracking(1.8)
                .foregroundStyle(.white.opacity(0.7))
            Text(card.value)
                .font(.system(size: 44, weight: .heavy))
                .lineLimit(3)
                .minimumScaleFactor(0.5)
            if let detail = card.detail {
                Text(detail).font(Typo.titleMedium).foregroundStyle(.white.opacity(0.75))
            }
            let list = ranking(card.page)
            if list.count > 1 {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(list.enumerated()), id: \.offset) { i, title in
                        HStack(spacing: 10) {
                            Text("\(i + 1)").font(.system(size: 16, weight: .heavy))
                                .foregroundStyle(i == 0 ? Theme.accentRed : .white.opacity(0.5))
                                .frame(width: 22, alignment: .leading)
                            Text(title).font(.system(size: 17, weight: .semibold)).lineLimit(1)
                        }
                    }
                }
                .padding(.top, 14)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func ranking(_ page: ReplayStoryPage) -> [String] {
        switch page {
        case .minutes: return []
        case .songs: return summary.songs.prefix(5).map { $0.song.title }
        case .artists: return summary.artists.prefix(5).map(\.title)
        case .albums: return summary.albums.prefix(5).map(\.title)
        }
    }

    private func step(_ delta: Int) {
        let next = index + delta
        if next >= pages.count { dismiss(); return }
        index = max(next, 0)
    }
}

// MARK: - Sharing

/// "Partager mon Replay": the minutes card drawn as a picture to send.
struct ReplayShareButton: View {
    let summary: ReplaySummary
    let holder: String
    let memberSince: String?
    @State private var poster: Image?

    var body: some View {
        Group {
            if let poster {
                ShareLink(item: poster, preview: SharePreview("Mon Replay BitChord", image: poster)) {
                    label
                }
                .buttonStyle(.plain)
                .padding(.horizontal, Theme.gutter + 4)
                .padding(.vertical, 18)
            } else {
                ReplayActionRow(icon: "square.and.arrow.up", label: "Partager mon Replay") {}
                    .opacity(0.5)
            }
        }
        .task(id: summary.totalMs) { await render() }
    }

    private var label: some View {
        HStack(spacing: 12) {
            Image(systemName: "square.and.arrow.up").font(.system(size: 16, weight: .semibold))
            Text("Partager mon Replay").font(Typo.titleMedium)
            Spacer()
            Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).opacity(0.5)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .background(.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    /// The card over its own mesh; the colours are read first so the picture has them.
    @MainActor private func render() async {
        guard let card = summary.cards.first else { return }
        let palette = await MeshPalette.load(card.artworkURL)
        let view = ZStack {
            MeshGradientBackground(palette: palette)
            ReplayCreditCard(card: card, holder: holder, memberSince: memberSince)
                .frame(width: 320)
        }
        .frame(width: 400, height: 400)
        .environment(\.colorScheme, .dark)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 3
        if let image = renderer.uiImage { poster = Image(uiImage: image) }
    }
}
