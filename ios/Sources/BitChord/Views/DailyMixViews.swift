import SwiftUI

/// "Vos mix du jour" (Spotify's Daily Mix): one mix per taste group, made on
/// the phone from the profile, the radio filling in around the loved tracks.
@MainActor
final class DailyMixModel: ObservableObject {
    static let shared = DailyMixModel()

    @Published private(set) var mixes: [DailyMix] = []
    /// The mix being put together, its card showing a spinner.
    @Published private(set) var preparing: Int?
    /// Today's tracks per mix, kept for the day.
    private var made: [String: [Song]] = [:]
    private var builtOn: Int?

    private init() {}

    static var today: Int { Int(Date().timeIntervalSince1970 / TasteDecay.day) }

    /// The groups, worked out again once a day (or when asked).
    func refresh(pool: [Song], force: Bool = false) async {
        guard TasteSettings.enabled else { mixes = []; return }
        let day = Self.today
        if !force, builtOn == day, !mixes.isEmpty { return }
        let state = TasteProfile.shared.snapshot()
        let built = await Task.detached(priority: .utility) {
            TasteRanker(state: state, now: Date().timeIntervalSince1970, context: nil,
                        discovery: TasteSettings.discovery).dailyMixes(pool: pool)
        }.value
        mixes = built
        builtOn = day
    }

    /// Puts the mix together (the radio of a loved track or two of its
    /// artists, in the listener's order, spread by MMR) and plays it.
    func play(_ mix: DailyMix, player: PlayerModel) {
        let key = "\(Self.today)#\(mix.number)"
        if let tracks = made[key], !tracks.isEmpty { return start(tracks, mix, player) }
        guard preparing == nil else { return }
        preparing = mix.number
        let context = player.listeningContext
        Task {
            defer { preparing = nil }
            var seeds = Array(mix.familiar.prefix(1))
            // A second artist of the group widens the radio.
            if let other = mix.familiar.first(where: { song in
                !seeds.contains { !Set(TasteProfile.artistKeys($0)).isDisjoint(with: TasteProfile.artistKeys(song)) }
            }) { seeds.append(other) }
            if seeds.isEmpty, let name = mix.artists.first,
               let found = try? await InnerTube.shared.searchSongs(name).first {
                seeds = [found]
            }
            var radio: [Song] = []
            for seed in seeds {
                radio += (try? await InnerTube.shared.radio(videoId: seed.videoId)) ?? []
            }
            let ranker = TasteRanker(state: TasteProfile.shared.snapshot(), now: Date().timeIntervalSince1970,
                                     context: context, discovery: TasteSettings.discovery,
                                     genres: { ArtistFacts.shared.genres(for: $0) })
            let tracks = ranker.mixTracks(mix, radio: radio, day: Self.today)
            guard !tracks.isEmpty else {
                Navigator.shared.show("Impossible de préparer ce mix")
                return
            }
            made[key] = tracks
            start(tracks, mix, player)
        }
    }

    private func start(_ tracks: [Song], _ mix: DailyMix, _ player: PlayerModel) {
        // The algorithm's picks: how they fare counts in the weekly figure.
        for song in tracks { TasteProfile.shared.noteReason("Dans votre \(mix.title)", for: song.videoId) }
        player.play(tracks, source: mix.title)
    }
}

/// The mixes on Home, under Top Picks.
struct DailyMixShelf: View {
    @ObservedObject private var model = DailyMixModel.shared
    @EnvironmentObject private var player: PlayerModel

    var body: some View {
        // Always something on screen, so the task that builds the mixes runs.
        VStack(spacing: 0) {
            if model.mixes.isEmpty {
                Color.clear.frame(height: 0)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    SectionHeader(title: "Vos mix du jour", subtitle: "Vos artistes préférés et ceux qui leur ressemblent")
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .top, spacing: 12) {
                            ForEach(model.mixes) { mix in
                                Button { model.play(mix, player: player) } label: {
                                    DailyMixCard(mix: mix, preparing: model.preparing == mix.number)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, Theme.gutter)
                    }
                    .scrollClipDisabled()
                }
                .padding(.bottom, 20)
            }
        }
        .task { await model.refresh(pool: player.tastePool) }
    }
}

/// A mix's sleeve: four of its tracks' covers, its number on a band of colour.
struct DailyMixCard: View {
    let mix: DailyMix
    var preparing = false
    var size: CGFloat = Theme.shelfCardWidth

    static let colours: [Color] = [
        Color(hex: 0xE0533D), Color(hex: 0x3D7BE0), Color(hex: 0x2FA36B), Color(hex: 0xB04FD0),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .bottomLeading) {
                collage
                    .frame(width: size, height: size)
                    .clipped()
                Text("Mix \(mix.number)")
                    .font(.system(size: 15, weight: .heavy))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Self.colours[(mix.number - 1) % Self.colours.count].opacity(0.92))
                if preparing {
                    Color.black.opacity(0.35)
                    ProgressView().tint(.white).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .thumbnailBorder(cornerRadius: 12)
            Spacer().frame(height: 10)
            Text(mix.title)
                .font(Typo.titleMedium)
                .foregroundStyle(Theme.onBackground)
                .lineLimit(1)
            Text(mix.subtitle)
                .font(Typo.bodyMedium)
                .foregroundStyle(Theme.onSurfaceVariant)
                .lineLimit(2)
        }
        .frame(width: size, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Lance le mix")
    }

    @ViewBuilder private var collage: some View {
        let urls = mix.artworkURLs
        if urls.count >= 4 {
            VStack(spacing: 0) {
                HStack(spacing: 0) { tile(urls[0]); tile(urls[1]) }
                HStack(spacing: 0) { tile(urls[2]); tile(urls[3]) }
            }
        } else if let first = urls.first {
            Artwork(url: first, cornerRadius: 0)
        } else {
            Self.colours[(mix.number - 1) % Self.colours.count]
        }
    }

    private func tile(_ url: URL) -> some View {
        Artwork(url: url, cornerRadius: 0)
            .frame(width: size / 2, height: size / 2)
            .clipped()
    }
}

/// "L'algo s'améliore-t-il ?": the share of its picks heard through, week by week.
struct TasteProgressSection: View {
    let weeks: [(week: String, stat: WeekStat)]
    let exploration: BetaStat?
    let discovery: Double

    private var current: Double? { weeks.last?.stat.rate }
    /// The last week before this one with enough to say.
    private var previous: Double? { weeks.dropLast().last(where: { $0.stat.rate != nil })?.stat.rate }

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: 12) {
                summary
                HStack(alignment: .bottom, spacing: 6) {
                    ForEach(Array(weeks.enumerated()), id: \.offset) { index, entry in
                        VStack(spacing: 4) {
                            ZStack(alignment: .bottom) {
                                RoundedRectangle(cornerRadius: 3, style: .continuous)
                                    .fill(Color.secondary.opacity(0.15))
                                RoundedRectangle(cornerRadius: 3, style: .continuous)
                                    .fill(index == weeks.count - 1 ? Theme.primary : Theme.primary.opacity(0.55))
                                    .frame(height: 70 * (entry.stat.rate ?? 0))
                            }
                            .frame(height: 70)
                            Text(index == weeks.count - 1 ? "Cette sem." : "S-\(weeks.count - 1 - index)")
                                .font(.system(size: 9))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                        }
                        .frame(maxWidth: .infinity)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(entry.stat.rate.map { "\(Int(($0 * 100).rounded())) %" } ?? "Pas assez d'écoutes")
                    }
                }
                Text("Part des titres choisis par l'algo écoutés jusqu'au bout, plutôt que passés. Une semaine compte à partir de 5 titres.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                if let exploration, exploration.a + exploration.b > 3 {
                    let luck = min(max(exploration.mean / 0.5, 0.3), 1.6)
                    let rate = min(max(discovery * 0.5 * luck, 0), 0.6)
                    Text("Découvertes réussies : \(Int((exploration.mean * 100).rounded())) %. La radio réserve en ce moment environ \(Int((rate * 100).rounded())) % des titres à des artistes que vous ne connaissez pas.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 6)
        } header: {
            Text("L'algo s'améliore-t-il ?")
        }
    }

    @ViewBuilder private var summary: some View {
        if let current {
            let percent = Int((current * 100).rounded())
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("\(percent) %").font(.system(size: 28, weight: .bold))
                if let previous {
                    let delta = Int(((current - previous) * 100).rounded())
                    Text(delta == 0 ? "stable" : (delta > 0 ? "+\(delta) pts" : "\(delta) pts"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(delta > 0 ? Color.green : (delta < 0 ? Color.orange : Color.secondary))
                    Text("par rapport à la semaine d'avant").font(.footnote).foregroundStyle(.secondary)
                } else {
                    Text("cette semaine").font(.footnote).foregroundStyle(.secondary)
                }
            }
        } else {
            Text("Pas encore assez d'écoutes cette semaine pour le dire.")
                .foregroundStyle(.secondary)
        }
    }
}
