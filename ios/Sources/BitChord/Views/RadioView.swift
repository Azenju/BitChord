import SwiftUI

/// Radio: the listener's stations, the account's mixes, and a station for
/// every artist recently played.
struct RadioView: View {
    @EnvironmentObject private var player: PlayerModel
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var account: AccountStore
    @State private var mixes: [HomeShelf] = []

    @ObservedObject private var topPicks = TopPicksModel.shared

    /// The two Made for You stations off the Top Picks row; without one, the
    /// personal station is a radio off the latest track, as on Android.
    private var stations: [TopPick] {
        let built = topPicks.picks ?? []
        var out: [TopPick] = []
        if let personal = built.first(where: { $0.kind == .personalStation }) {
            out.append(personal)
        } else if let seed = library.history.first ?? library.liked.first {
            out.append(TopPick(kind: .personalStation,
                               watch: WatchTarget(playlistId: "RDAMVM\(seed.videoId)", videoId: seed.videoId)))
        }
        if let discovery = built.first(where: { $0.kind == .discoveryStation }) { out.append(discovery) }
        return out
    }

    private var seeds: [Song] {
        var seen = Set<String>()
        return (library.history + library.liked).filter { seen.insert($0.artist).inserted }.prefix(20).map { $0 }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if seeds.isEmpty {
                    ContentUnavailableView(
                        "Aucune station pour l'instant",
                        systemImage: "dot.radiowaves.left.and.right",
                        description: Text("Écoute quelques titres : ta station et celles de tes artistes apparaîtront ici.")
                    )
                    .padding(.vertical, 40)
                } else {
                    HStack(spacing: 12) {
                        ForEach(stations) { pick in
                            let text = PickText(pick, listenerName: account.session?.name)
                            Button { TopPickLauncher.open(pick, label: text.title, player: player) } label: {
                                TopPickCard(pick: pick, text: text)
                                    .aspectRatio(0.75, contentMode: .fit)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, Theme.gutter)
                    .padding(.top, 8)
                    .padding(.bottom, 26)
                }

                ForEach(mixes) { ShelfSection(shelf: $0) }

                if !seeds.isEmpty {
                    SectionHeader(title: "Stations de tes artistes")
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 14, alignment: .top)], spacing: 22) {
                        ForEach(seeds) { song in
                            Button { player.startRadio(from: song, source: "Radio \(song.artist)") } label: {
                                VStack(alignment: .leading, spacing: 0) {
                                    Artwork(url: song.thumbnailURL, cornerRadius: 12)
                                        .aspectRatio(1, contentMode: .fit)
                                        .overlay(alignment: .bottomLeading) {
                                            Image(systemName: "dot.radiowaves.left.and.right")
                                                .font(.system(size: 13, weight: .bold))
                                                .foregroundStyle(.white)
                                                .padding(7)
                                                .glass(Circle())
                                                .padding(8)
                                        }
                                        .padding(.bottom, 10)
                                    Text("Radio \(song.artist)").font(.system(size: 15, weight: .semibold)).lineLimit(1)
                                    Text("D'après « \(song.title) »").font(.system(size: 14)).foregroundStyle(.secondary).lineLimit(1)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, Theme.gutter)
                }
            }
            .padding(.bottom, 16)
        }
        .navigationTitle("Radio")
        .navigationBarTitleDisplayMode(.large)
        .task(id: account.generation) { await loadMixes() }
        .browseDestinations()
        .miniPlayerInset()
    }

    private func loadMixes() async {
        guard account.isSignedIn else { mixes = []; return }
        let page = try? await InnerTube.shared.page(BrowseRoute(browseId: "FEmusic_mixed_for_you", title: "Mixes pour toi"))
        mixes = page?.shelves ?? []
    }
}
