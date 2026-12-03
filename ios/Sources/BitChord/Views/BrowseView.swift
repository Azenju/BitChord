import SwiftUI

/// An album, playlist, artist or mood page.
struct BrowseView: View {
    let route: BrowseRoute
    @EnvironmentObject private var player: PlayerModel
    @State private var page: BrowsePage?
    @State private var isLoading = false
    @State private var error: String?

    private var isArtist: Bool { route.browseId.hasPrefix("UC") }
    private var isAlbum: Bool { route.browseId.hasPrefix("MPRE") }

    var body: some View {
        ScrollView {
            if let page {
                VStack(spacing: 28) {
                    header(page)
                    if !page.songs.isEmpty {
                        LazyVStack(spacing: 0) {
                            ForEach(Array(page.songs.enumerated()), id: \.offset) { offset, song in
                                SongRow(song: song, showArtwork: !isAlbum, number: offset + 1)
                                    .padding(.horizontal, Theme.gutter)
                                    .padding(.vertical, 6)
                                    .onTapGesture { player.play(page.songs, startAt: offset) }
                                Divider().padding(.leading, isAlbum ? 60 : 80)
                            }
                        }
                    }
                    ForEach(page.shelves) { ShelfSection(shelf: $0) }
                }
                .padding(.bottom, 24)
            }
        }
        .overlay { LoadingOverlay(isLoading: isLoading, error: error, isEmpty: page == nil) { Task { await load() } } }
        .navigationTitle(page?.title ?? route.title)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: route) { if page == nil { await load() } }
        .miniPlayerInset()
    }

    @ViewBuilder
    private func header(_ page: BrowsePage) -> some View {
        VStack(spacing: 10) {
            if page.thumbnailURL != nil {
                Artwork(url: page.thumbnailURL, cornerRadius: isArtist ? 120 : 12)
                    .frame(width: 240, height: 240)
                    .shadow(color: .black.opacity(0.3), radius: 18, y: 10)
                    .padding(.top, 12)
            }
            Text(page.title)
                .font(.title2.bold())
                .multilineTextAlignment(.center)
            if !page.subtitle.isEmpty {
                Text(page.subtitle)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            if !page.songs.isEmpty {
                HStack(spacing: 12) {
                    Button { player.play(page.songs) } label: {
                        Label("Lecture", systemImage: "play.fill").frame(maxWidth: .infinity)
                    }
                    Button { player.shuffle(page.songs) } label: {
                        Label("Aléatoire", systemImage: "shuffle").frame(maxWidth: .infinity)
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .font(.headline)
                .padding(.top, 8)
            }
        }
        .padding(.horizontal, Theme.gutter)
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            page = try await InnerTube.shared.page(route)
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}
