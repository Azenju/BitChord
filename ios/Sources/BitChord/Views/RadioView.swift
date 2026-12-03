import SwiftUI

/// Android shows the account's YouTube Music mixes here. Until sign-in exists
/// on iOS, stations are built from what was played on this phone.
struct RadioView: View {
    @EnvironmentObject private var player: PlayerModel
    @EnvironmentObject private var library: LibraryStore

    private var seeds: [Song] {
        var seen = Set<String>()
        return (library.liked + library.history).filter { seen.insert($0.videoId).inserted }.prefix(24).map { $0 }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if let first = seeds.first {
                    Button { player.startRadio(from: first) } label: {
                        ZStack(alignment: .bottomLeading) {
                            Artwork(url: first.thumbnailURL, cornerRadius: 16)
                                .frame(height: 220)
                                .overlay(LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .center, endPoint: .bottom))
                                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                            VStack(alignment: .leading, spacing: 4) {
                                Text("MA STATION").font(.caption.weight(.bold)).foregroundStyle(.white.opacity(0.8))
                                Text("D'après \(first.title)").font(.title2.bold()).foregroundStyle(.white).lineLimit(2)
                            }
                            .padding(16)
                        }
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, Theme.gutter)

                    Text("Stations").font(.title2.bold()).padding(.horizontal, Theme.gutter)
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 18) {
                        ForEach(seeds.dropFirst()) { song in
                            Button { player.startRadio(from: song) } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    Artwork(url: song.thumbnailURL, cornerRadius: 10).aspectRatio(1, contentMode: .fit)
                                    Text("Radio \(song.artist)").font(.subheadline.weight(.medium)).lineLimit(1)
                                    Text(song.title).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, Theme.gutter)
                } else {
                    ContentUnavailableView(
                        "Aucune station pour l'instant",
                        systemImage: "dot.radiowaves.left.and.right",
                        description: Text("Écoute quelques titres : leurs radios apparaîtront ici. Les mixes de ton compte YouTube Music arriveront avec la connexion.")
                    )
                    .padding(.top, 80)
                }
            }
            .padding(.vertical, 8)
        }
        .navigationTitle("Radio")
        .browseDestinations()
        .miniPlayerInset()
    }
}
