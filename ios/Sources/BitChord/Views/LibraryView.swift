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
    /// The chip picked at the top: nil is everything.
    @State private var filter: LibraryFilter?
    @State private var query = ""
    @AppStorage("library.sort") private var sortRaw = LibrarySort.recent.rawValue
    @AppStorage("library.grid") private var grid = true
    @ObservedObject private var pins = LibraryPins.shared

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
            LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                // The way in to Replay, at the Library's head.
                if filter == nil && query.isEmpty { LibraryReplayEntry(open: $replayPage) }
                Section {
                    if !query.isEmpty {
                        searchResults
                    } else if let filter {
                        filtered(filter)
                    } else {
                        everything
                    }
                } header: {
                    if query.isEmpty { filterBar }
                }
            }
            .padding(.bottom, 16)
            .animation(.easeInOut(duration: 0.25), value: filter)
            .animation(.easeInOut(duration: 0.25), value: grid)
        }
        .searchable(text: $query, prompt: "Rechercher dans la bibliothèque")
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
        .reloadOnReconnect(when: state == .failed) { await load() }
        .browseDestinations()
        .miniPlayerInset()
    }

    // MARK: Everything (no chip)

    @ViewBuilder private var everything: some View {
        if !pins.items.isEmpty {
            gridShelf(HomeShelf(title: "Épinglés", strapline: nil, items: pins.items.map(\.shelfItem), isList: false))
        }
        linkList
        if !account.isSignedIn {
            playlistShelf(HomeShelf(title: "Playlists", strapline: nil, items: [], isList: false))
            signInPrompt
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

    private var signInPrompt: some View {
        MessageState(
            message: "Connectez-vous à votre compte Google pour voir vos chansons aimées, vos playlists et votre historique YouTube Music.",
            actionLabel: "Se connecter"
        ) { showLogin = true }
        .padding(.horizontal, Theme.gutter)
        .padding(.vertical, 24)
    }

    // MARK: Chips, sort and layout (Spotify's library)

    /// The chips offered: the feeds that have something, the phone's folders always.
    private var offeredFilters: [LibraryFilter] {
        LibraryFilter.allCases.filter { chip in
            guard let title = chip.feedTitle else { return true }
            return title == "Playlists" || shelves.contains { $0.title == title }
        }
    }

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if filter != nil {
                    Button {
                        filter = nil
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 13, weight: .bold))
                            .frame(width: 34, height: 34)
                            .background(Theme.surfaceVariant, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Tout afficher")
                    .transition(.scale.combined(with: .opacity))
                }
                ForEach(offeredFilters.filter { filter == nil || filter == $0 }) { chip in
                    Button {
                        filter = filter == chip ? nil : chip
                    } label: {
                        Text(chip.title)
                            .font(Typo.labelLarge)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .frame(minHeight: 34)
                            .foregroundStyle(filter == chip ? Theme.onPrimary : Theme.onBackground)
                            .background(filter == chip ? Theme.primary : Theme.surfaceVariant, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(filter == chip ? .isSelected : [])
                }
            }
            .padding(.horizontal, Theme.gutter)
            .padding(.vertical, 8)
        }
        .background(Theme.background)
        .sensoryFeedback(.selection, trigger: filter)
    }

    private var sort: LibrarySort { LibrarySort(rawValue: sortRaw) ?? .recent }

    private func sorted(_ items: [ShelfItem]) -> [ShelfItem] {
        switch sort {
        case .recent:
            return items
        case .alphabetical:
            return items.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case .creator:
            return items.sorted {
                let a = ShelfText.cardSubtitle($0.subtitle), b = ShelfText.cardSubtitle($1.subtitle)
                return a == b ? $0.title.localizedStandardCompare($1.title) == .orderedAscending
                    : a.localizedStandardCompare(b) == .orderedAscending
            }
        }
    }

    /// Sort on the left, grid or list on the right.
    private func controls(count: Int) -> some View {
        HStack(spacing: 12) {
            Menu {
                Picker("Trier par", selection: $sortRaw) {
                    ForEach(LibrarySort.allCases) { Text($0.title).tag($0.rawValue) }
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.up.arrow.down").font(.system(size: 13, weight: .semibold))
                    Text(sort.title).font(Typo.labelLarge)
                }
                .foregroundStyle(Theme.onBackground)
            }
            Text(count == 1 ? "1 élément" : "\(count) éléments")
                .font(Typo.bodyMedium)
                .foregroundStyle(Theme.onSurfaceVariant)
            Spacer()
            Button {
                grid.toggle()
            } label: {
                Image(systemName: grid ? "list.bullet" : "square.grid.2x2")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Theme.onBackground)
                    .frame(width: 34, height: 34)
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(grid ? "Afficher en liste" : "Afficher en grille")
        }
        .padding(.horizontal, Theme.gutter)
        .padding(.top, 4)
        .padding(.bottom, 12)
    }

    @ViewBuilder private func filtered(_ chip: LibraryFilter) -> some View {
        if chip == .phone {
            linkList
        } else if !account.isSignedIn {
            signInPrompt
        } else if let title = chip.feedTitle {
            let feedItems = shelves.first { $0.title == title }?.items ?? []
            // Pinned ones of this kind lead.
            let pinnedKeys = Set(pins.items.map(\.key))
            let items = sorted(feedItems.filter { pinnedKeys.contains(LibraryPins.key(of: $0)) })
                + sorted(feedItems.filter { !pinnedKeys.contains(LibraryPins.key(of: $0)) })
            if state == .loading && feedItems.isEmpty {
                ForEach(0..<2, id: \.self) { ShelfSkeleton(index: $0) }
            } else {
                controls(count: items.count)
                if chip == .playlists {
                    HStack(alignment: .top, spacing: Theme.libraryGridSpacing) {
                        NewPlaylistCard(icon: "plus", title: "Nouvelle playlist", subtitle: "Enregistrée sur YouTube Music") {
                            newName = ""; naming = true
                        }
                        NewPlaylistCard(icon: "square.and.arrow.down", title: "Importer depuis Spotify",
                                        subtitle: "Depuis un lien de playlist") { importingSpotify = true }
                    }
                    .padding(.horizontal, Theme.gutter)
                    .padding(.bottom, 20)
                }
                if items.isEmpty {
                    MessageState(message: "Rien ici pour l'instant")
                        .padding(.vertical, 24)
                } else if grid {
                    LibraryGrid(items: items, pinned: pinnedKeys)
                } else {
                    LazyVStack(spacing: 0) {
                        ForEach(items) { item in
                            ShelfItemButton(item: item) {
                                LibraryListRow(item: item, pinned: pinnedKeys.contains(LibraryPins.key(of: item)))
                            }
                        }
                    }
                    .padding(.horizontal, Theme.gutter)
                }
            }
        }
    }

    // MARK: Search in the library

    /// Everything the library holds that matches: the account's collections,
    /// the pins, and the phone's playlists and starred tracks.
    private func searchHits(_ needle: String) -> (cards: [ShelfItem], folders: [LibraryLink], tracks: [Song]) {
        let matches: (String) -> Bool = { $0.localizedStandardContains(needle) }
        var seen = Set<String>()
        let cards = (pins.items.map(\.shelfItem) + shelves.flatMap(\.items))
            .filter { matches($0.title) || matches($0.subtitle) }
            .filter { seen.insert(LibraryPins.key(of: $0)).inserted }
        let folders = links.filter { matches($0.title) }
        let tracks = (library.liked + library.playlists.flatMap(\.songs))
            .filter { matches($0.title) || matches($0.artist) }
            .filter { seen.insert($0.videoId).inserted }
        return (cards, folders, Array(tracks.prefix(30)))
    }

    @ViewBuilder private var searchResults: some View {
        let needle = query.trimmingCharacters(in: .whitespaces)
        let hits = searchHits(needle)
        let cards = hits.cards
        let folders = hits.folders
        let tracks = hits.tracks
        if cards.isEmpty && folders.isEmpty && tracks.isEmpty {
            MessageState(message: "Aucun résultat pour « \(needle) »")
                .padding(.vertical, 32)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(folders) { link in
                    NavigationLink { SongListView(title: link.title, songs: link.songs) } label: { linkRow(link) }
                        .buttonStyle(.plain)
                }
                ForEach(cards) { item in
                    ShelfItemButton(item: item) { LibraryListRow(item: item, pinned: pins.isPinned(item)) }
                        .padding(.horizontal, Theme.gutter)
                }
                if !tracks.isEmpty {
                    SectionHeader(title: "Titres sur ce téléphone")
                        .padding(.top, 12)
                    ForEach(Array(tracks.enumerated()), id: \.element.videoId) { index, song in
                        SongRow(song: song)
                            .contentShape(Rectangle())
                            .onTapGesture { player.play(tracks, startAt: index, source: "Bibliothèque") }
                            .contextMenu { SongMenuItems(song: song) }
                    }
                }
            }
            .padding(.top, 8)
        }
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

/// The chips over the library (Spotify's filters).
enum LibraryFilter: String, CaseIterable, Identifiable {
    case playlists, albums, artists, subscriptions, podcasts, phone

    var id: String { rawValue }

    var title: String {
        switch self {
        case .playlists: return "Playlists"
        case .albums: return "Albums"
        case .artists: return "Artistes"
        case .subscriptions: return "Abonnements"
        case .podcasts: return "Podcasts"
        case .phone: return "Sur ce téléphone"
        }
    }

    /// The feed it shows (LibraryView.feeds); none for the phone's folders.
    var feedTitle: String? { self == .phone ? nil : title }
}

enum LibrarySort: String, CaseIterable, Identifiable {
    case recent, alphabetical, creator

    var id: String { rawValue }

    var title: String {
        switch self {
        case .recent: return "Récents"
        case .alphabetical: return "Ordre alphabétique"
        case .creator: return "Créateur"
        }
    }
}

/// A filtered collection as cards, the pinned ones marked.
private struct LibraryGrid: View {
    let items: [ShelfItem]
    let pinned: Set<String>
    @State private var width: CGFloat = 390

    var body: some View {
        let layout = Theme.libraryGrid(max(width - Theme.gutter * 2, 1))
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(layout.cardWidth), spacing: Theme.libraryGridSpacing, alignment: .top),
                                 count: layout.columns),
                  alignment: .leading, spacing: 20) {
            ForEach(items) { item in
                ShelfItemButton(item: item) {
                    ShelfCard(item: item, size: layout.cardWidth)
                        .overlay(alignment: .topTrailing) {
                            if pinned.contains(LibraryPins.key(of: item)) { PinBadge().padding(8) }
                        }
                }
            }
        }
        .padding(.horizontal, Theme.gutter)
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }
}

/// A filtered collection as rows: round for an artist, square otherwise.
private struct LibraryListRow: View {
    let item: ShelfItem
    let pinned: Bool

    var body: some View {
        HStack(spacing: 12) {
            Artwork(url: item.thumbnailURL, cornerRadius: item.isArtist ? 28 : 8)
                .frame(width: 56, height: 56)
                .clipShape(item.isArtist ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: 8, style: .continuous)))
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(Typo.titleMedium)
                    .foregroundStyle(Theme.onBackground)
                    .lineLimit(1)
                HStack(spacing: 4) {
                    if pinned {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(Theme.primary)
                            .accessibilityLabel("Épinglé")
                    }
                    Text(ShelfText.cardSubtitle(item.subtitle))
                        .font(Typo.bodyMedium)
                        .foregroundStyle(Theme.onSurfaceVariant)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
    }
}

private struct PinBadge: View {
    var body: some View {
        Image(systemName: "pin.fill")
            .font(.system(size: 11, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: 24, height: 24)
            .background(Theme.primary, in: Circle())
            .shadow(color: .black.opacity(0.25), radius: 3, y: 1)
            .accessibilityLabel("Épinglé")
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
        .reloadOnReconnect(when: failure != nil && songs.isEmpty && account.isSignedIn) { await load() }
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
