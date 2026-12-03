import SwiftUI

/// The library (LibraryScreen.kt): a plain list of folders with accent icons
/// and chevrons, then the account's playlists and what was played recently.
struct LibraryView: View {
    @EnvironmentObject private var player: PlayerModel
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var account: AccountStore
    @State private var showLogin = false
    @State private var playlists: [ShelfItem] = []

    private struct LibraryLink: Identifiable {
        let id: String
        let title: String
        let icon: String
        var route: BrowseRoute? = nil
        var songs: [Song]? = nil
    }

    private var links: [LibraryLink] {
        var links: [LibraryLink] = []
        if account.isSignedIn {
            links += InnerTube.libraryRoutes.map { LibraryLink(id: $0.id, title: $0.route.title, icon: $0.icon, route: $0.route) }
        }
        links.append(LibraryLink(id: "local-liked", title: "Favoris sur ce téléphone", icon: "star.fill", songs: library.liked))
        links.append(LibraryLink(id: "local-history", title: "Écoutés sur ce téléphone", icon: "clock.fill", songs: library.history))
        return links
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if !account.isSignedIn {
                    SignInBanner { showLogin = true }.padding(.vertical, 8)
                }
                linkList
                if !playlists.isEmpty {
                    ShelfSection(shelf: HomeShelf(title: "Playlists", strapline: nil, items: playlists, isList: false))
                }
                if !library.history.isEmpty {
                    SectionHeader(title: "Écoutés récemment")
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 14, alignment: .top)], spacing: 22) {
                        ForEach(Array(library.history.prefix(12).enumerated()), id: \.offset) { _, song in
                            Button { player.startRadio(from: song) } label: {
                                VStack(alignment: .leading, spacing: 0) {
                                    Artwork(url: song.thumbnailURL, cornerRadius: 12)
                                        .aspectRatio(1, contentMode: .fit)
                                        .padding(.bottom, 10)
                                    Text(song.title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                                    Text(song.artist).font(.system(size: 14)).foregroundStyle(.secondary).lineLimit(1)
                                }
                            }
                            .buttonStyle(.plain)
                            .contextMenu { SongMenuItems(song: song) }
                        }
                    }
                    .padding(.horizontal, Theme.gutter)
                }
            }
            .padding(.bottom, 16)
        }
        .navigationTitle("Bibliothèque")
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink { SettingsLink() } label: { AccountBadge(size: 30) }
            }
        }
        .sheet(isPresented: $showLogin) { LoginView().environmentObject(account) }
        .task(id: account.generation) { await loadPlaylists() }
        .refreshable { await loadPlaylists() }
        .browseDestinations()
        .miniPlayerInset()
    }

    private var linkList: some View {
        VStack(spacing: 0) {
            ForEach(Array(links.enumerated()), id: \.element.id) { index, link in
                Group {
                    if let route = link.route {
                        NavigationLink(value: route) { linkRow(link) }
                    } else {
                        NavigationLink { SongListView(title: link.title, songs: link.songs ?? []) } label: { linkRow(link) }
                    }
                }
                .buttonStyle(.plain)
                if index < links.count - 1 {
                    Divider().padding(.leading, Theme.gutter + 24 + 16)
                }
            }
        }
        .padding(.top, 4)
        .padding(.bottom, 22)
    }

    private func linkRow(_ link: LibraryLink) -> some View {
        HStack(spacing: 16) {
            Image(systemName: link.icon)
                .font(.system(size: 20))
                .foregroundStyle(Theme.accent)
                .frame(width: 24)
            Text(link.title).font(.system(size: 17)).lineLimit(1)
            Spacer(minLength: 8)
            if let songs = link.songs, !songs.isEmpty {
                Text("\(songs.count)").font(.system(size: 15)).foregroundStyle(.secondary)
            }
            Image(systemName: "chevron.right")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.tertiary)
        }
        .frame(minHeight: 54)
        .padding(.horizontal, Theme.gutter)
        .contentShape(Rectangle())
    }

    private func loadPlaylists() async {
        guard account.isSignedIn else { playlists = []; return }
        let page = try? await InnerTube.shared.page(BrowseRoute(browseId: "FEmusic_liked_playlists", title: "Playlists"))
        playlists = page?.shelves.flatMap(\.items) ?? []
    }
}

/// Settings, pushed from the library rather than as a sheet.
private struct SettingsLink: View {
    var body: some View { SettingsView(embedded: true) }
}

struct SongListView: View {
    let title: String
    let songs: [Song]
    @EnvironmentObject private var player: PlayerModel

    var body: some View {
        List {
            if !songs.isEmpty {
                HStack(spacing: 12) {
                    ActionPill(title: "Lecture", systemImage: "play.fill", filled: true) { player.play(songs, source: title) }
                    ActionPill(title: "Aléatoire", systemImage: "shuffle") { player.shuffle(songs, source: title) }
                }
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 8, leading: Theme.gutter, bottom: 8, trailing: Theme.gutter))
            }
            ForEach(Array(songs.enumerated()), id: \.offset) { offset, song in
                SongRow(song: song)
                    .listRowInsets(EdgeInsets())
                    .contentShape(Rectangle())
                    .onTapGesture { player.play(songs, startAt: offset, source: title) }
            }
        }
        .listStyle(.plain)
        .overlay {
            if songs.isEmpty {
                ContentUnavailableView("Rien ici pour l'instant", systemImage: "music.note.list")
            }
        }
        .navigationTitle(title)
        .miniPlayerInset()
    }
}
