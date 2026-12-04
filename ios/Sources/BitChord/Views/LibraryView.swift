import SwiftUI

/// The library (LibraryScreen.kt): the folders as a plain list, then the
/// account's saved collections as shelves of cards, each stopped at five
/// with Tout afficher beside its title. Playlists always come first, with the
/// card that makes a new one, even on a fresh account that has none.
struct LibraryView: View {
    @EnvironmentObject private var player: PlayerModel
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var account: AccountStore
    @State private var showLogin = false
    @State private var shelves: [HomeShelf] = []
    @State private var state: LoadState = .idle
    @State private var naming = false
    @State private var newName = ""
    @State private var replayPage: ReplayStoryPage?
    @State private var importingSpotify = false

    private enum LoadState { case idle, loading, failed, loaded }

    /// The library feeds, in the Android app's order (LIBRARY_FEEDS).
    static let feeds: [(title: String, browseId: String)] = [
        ("Playlists", "FEmusic_liked_playlists"),
        ("Albums", "FEmusic_liked_albums"),
        ("Artistes", "FEmusic_library_corpus_track_artists"),
        ("Abonnements", "FEmusic_library_corpus_artists"),
        ("Podcasts", "FEmusic_library_non_music_audio_list"),
    ]
    private static let rowMax = 5

    private struct LibraryLink: Identifiable {
        let id: String
        let title: String
        let icon: String
        let songs: [Song]
    }

    /// The phone's own folders: what was starred and played on it, whatever the account.
    private var links: [LibraryLink] {
        [
            LibraryLink(id: "local-liked", title: "Favoris sur ce téléphone", icon: "star.fill", songs: library.liked),
            LibraryLink(id: "local-history", title: "Écoutés sur ce téléphone", icon: "clock.fill", songs: library.history),
        ] + library.playlists.map {
            LibraryLink(id: "saved-" + $0.id, title: $0.title, icon: "music.note.list", songs: $0.songs)
        }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                // The way in to Replay, at the Library's head.
                LibraryReplayEntry(open: $replayPage)
                linkList
                if !account.isSignedIn {
                    playlistShelf(HomeShelf(title: "Playlists", strapline: nil, items: [], isList: false))
                    MessageState(
                        message: "Connectez-vous à votre compte Google pour voir vos chansons aimées, vos playlists et votre historique YouTube Music.",
                        actionLabel: "Se connecter"
                    ) { showLogin = true }
                    .padding(.horizontal, Theme.gutter)
                    .padding(.vertical, 24)
                } else {
                    switch state {
                    case .idle where shelves.isEmpty, .loading where shelves.isEmpty:
                        ForEach(0..<3, id: \.self) { ShelfSkeleton(index: $0) }
                    case .failed where shelves.isEmpty:
                        MessageState(message: "Impossible de charger la bibliothèque", actionLabel: "Réessayer") {
                            Task { await load() }
                        }
                        .padding(.vertical, 24)
                    default:
                        if !shelves.contains(where: { $0.title == "Playlists" }) {
                            playlistShelf(HomeShelf(title: "Playlists", strapline: nil, items: [], isList: false))
                        }
                        ForEach(shelves) { shelf in
                            if shelf.title == "Playlists" { playlistShelf(shelf) } else { gridShelf(shelf) }
                        }
                    }
                }
            }
            .padding(.bottom, 16)
        }
        .navigationDestination(item: $replayPage) { ReplayView(landing: $0) }
        .navigationTitle("Bibliothèque")
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            // Left of the account photo, and only on Library: a history is that tab's business.
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink { HistoryView() } label: { Image(systemName: "clock.arrow.circlepath") }
                    .accessibilityLabel("Historique")
            }
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink { SettingsLink() } label: { AccountBadge(size: 30) }
            }
        }
        .sheet(isPresented: $showLogin) { LoginView().environmentObject(account) }
        .sheet(isPresented: $importingSpotify) {
            SpotifyImportSheet(signedIn: account.isSignedIn) { playlistId, title in
                if let playlistId {
                    Task {
                        try? await Task.sleep(for: .seconds(1))
                        await load()
                    }
                    Navigator.shared.open(BrowseRoute(browseId: "VL" + playlistId, title: title))
                }
            }
            .presentationDetents([.medium, .large])
        }
        .alert("Nouvelle playlist", isPresented: $naming) {
            TextField("Nom", text: $newName)
            Button("Créer") { createPlaylist() }
            Button("Annuler", role: .cancel) {}
        }
        .task(id: account.generation) { await load() }
        // Back from the settings pushed here: the font chosen there takes hold.
        .onAppear { NotificationCenter.default.post(name: Typo.settingsClosed, object: nil) }
        .refreshable { await load() }
        .browseDestinations()
        .miniPlayerInset()
    }

    // MARK: Shelves

    /// A shelf's preview row: five cards at most, the rest behind Tout afficher.
    private func gridShelf(_ shelf: HomeShelf, leading: AnyView? = nil, trailing: AnyView? = nil) -> some View {
        let extra = (leading == nil ? 0 : 1) + (trailing == nil ? 0 : 1)
        let visible = Array(shelf.items.prefix(max(Self.rowMax - extra, 0)))
        let feed = Self.feeds.first { $0.title == shelf.title }
        return VStack(alignment: .leading, spacing: 0) {
            SectionHeader(
                title: shelf.title,
                subtitle: shelf.strapline,
                showAll: shelf.items.count + extra > Self.rowMax && feed != nil
                    ? { Navigator.shared.open(BrowseRoute(browseId: feed!.browseId, title: shelf.title)) }
                    : nil
            )
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: Theme.libraryGridSpacing) {
                    if let leading { leading }
                    ForEach(visible) { item in
                        ShelfItemButton(item: item) { ShelfCard(item: item) }
                    }
                    if let trailing { trailing }
                }
                .scrollTargetLayout()
            }
            .contentMargins(.horizontal, Theme.gutter, for: .scrollContent)
            .scrollTargetBehavior(.viewAligned)
        }
        .padding(.bottom, 26)
    }

    /// The one shelf that can be written to: led by the card that makes a
    /// playlist while there are none, closed by it once there are.
    private func playlistShelf(_ shelf: HomeShelf) -> some View {
        let card = AnyView(HStack(alignment: .top, spacing: Theme.libraryGridSpacing) {
            NewPlaylistCard {
                if account.isSignedIn { newName = ""; naming = true } else { showLogin = true }
            }
            NewPlaylistCard(icon: "square.and.arrow.down", title: "Importer depuis Spotify",
                            subtitle: "Depuis un lien de playlist") { importingSpotify = true }
        })
        return gridShelf(shelf, leading: shelf.items.isEmpty ? card : nil, trailing: shelf.items.isEmpty ? nil : card)
    }

    private func load() async {
        guard account.isSignedIn else { shelves = []; state = .idle; return }
        state = .loading
        // In parallel; a feed that fails or is empty is dropped, not the page.
        let loaded = await withTaskGroup(of: (Int, HomeShelf?).self) { group in
            for (index, feed) in Self.feeds.enumerated() {
                group.addTask {
                    let page = try? await InnerTube.shared.page(BrowseRoute(browseId: feed.browseId, title: feed.title))
                    let items = page?.shelves.flatMap(\.items) ?? []
                    return (index, items.isEmpty ? nil : HomeShelf(title: feed.title, strapline: nil, items: items, isList: false))
                }
            }
            var found: [(Int, HomeShelf)] = []
            for await (index, shelf) in group { if let shelf { found.append((index, shelf)) } }
            return found.sorted { $0.0 < $1.0 }.map(\.1)
        }
        shelves = loaded
        state = loaded.isEmpty ? .failed : .loaded
    }

    private func createPlaylist() {
        let name = newName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        Navigator.shared.perform("Playlist créée") {
            _ = try await InnerTube.shared.createPlaylist(title: name)
        }
        Task {
            try? await Task.sleep(for: .seconds(1))
            await load()
        }
    }

    // MARK: Folders

    private var linkList: some View {
        VStack(spacing: 0) {
            // The audio files on the phone (local:all).
            NavigationLink { LocalMusicView() } label: {
                linkRow(LibraryLink(id: "local-all", title: "Musique locale", icon: "folder.fill", songs: []))
            }
            .buttonStyle(.plain)
            Divider().overlay(Theme.outline).padding(.leading, Theme.gutter + 24 + 16)
            ForEach(Array(links.enumerated()), id: \.element.id) { index, link in
                NavigationLink { SongListView(title: link.title, songs: link.songs) } label: { linkRow(link) }
                    .buttonStyle(.plain)
                    .contextMenu {
                        if link.id.hasPrefix("saved-") {
                            Button("Supprimer", systemImage: "trash", role: .destructive) {
                                library.deletePlaylist(String(link.id.dropFirst("saved-".count)))
                            }
                        }
                    }
                if index < links.count - 1 {
                    Divider().overlay(Theme.outline).padding(.leading, Theme.gutter + 24 + 16)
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
                .foregroundStyle(Theme.primary)
                .frame(width: 24)
            Text(link.title).font(Typo.bodyLarge).lineLimit(1)
            Spacer(minLength: 8)
            Image(systemName: "chevron.right")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Theme.onSurfaceVariant.opacity(0.6))
        }
        .frame(minHeight: 54)
        .padding(.horizontal, Theme.gutter)
        .contentShape(Rectangle())
    }
}

/// The card that makes a playlist (NewShelfCard).
private struct NewPlaylistCard: View {
    var icon = "plus"
    var title = "Nouvelle playlist"
    var subtitle = "Enregistrée sur YouTube Music"
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 0) {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Theme.surfaceVariant)
                    .aspectRatio(1, contentMode: .fit)
                    .overlay {
                        Image(systemName: icon)
                            .font(.system(size: 28, weight: .medium))
                            .foregroundStyle(Theme.primary)
                    }
                    .padding(.bottom, 10)
                Text(title)
                    .font(Typo.titleMedium)
                    .foregroundStyle(Theme.onBackground)
                    .lineLimit(1)
                Text(subtitle)
                    .font(Typo.bodyMedium)
                    .foregroundStyle(Theme.onSurfaceVariant)
                    .lineLimit(1)
            }
            .frame(width: Theme.shelfCardWidth)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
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

/// What the account has been listening to, most recent first (HistoryScreen):
/// a plain list, tapping a row plays it with the rest of the history behind it.
struct HistoryView: View {
    @EnvironmentObject private var player: PlayerModel
    @ObservedObject private var account = AccountStore.shared
    @State private var songs: [Song] = []
    @State private var failure: String?
    @State private var loading = true

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                if loading && songs.isEmpty {
                    SongListSkeleton(count: 10)
                } else if let failure, songs.isEmpty {
                    MessageState(message: failure, actionLabel: "Réessayer") { Task { await load() } }
                } else {
                    ForEach(Array(songs.enumerated()), id: \.offset) { index, song in
                        SongRow(song: song)
                            .contentShape(Rectangle())
                            .onTapGesture { player.play(songs, startAt: index, source: "Historique") }
                            .contextMenu { SongMenuItems(song: song) }
                        if index < songs.count - 1 {
                            Rectangle()
                                .fill(Theme.outline.opacity(0.5))
                                .frame(height: 0.5)
                                .padding(.leading, Theme.rowDividerInset)
                        }
                    }
                }
            }
            .padding(.bottom, 16)
        }
        .background(Theme.background)
        .navigationTitle("Historique")
        .navigationBarTitleDisplayMode(.large)
        .refreshable { await load() }
        .task(id: account.generation) { await load() }
        .miniPlayerInset()
    }

    private func load() async {
        guard account.isSignedIn else {
            loading = false
            songs = []
            failure = "Connectez-vous pour voir ce que vous avez écouté"
            return
        }
        loading = true
        defer { loading = false }
        do {
            let fetched = try await InnerTube.shared.recentHistory()
            songs = fetched
            failure = fetched.isEmpty ? "Rien n'a encore été joué" : nil
        } catch {
            failure = error.localizedDescription
        }
    }
}
