import SwiftUI

/// Square (or round) artwork that fills whatever frame it is given.
struct Artwork: View {
    let url: URL?
    var cornerRadius: CGFloat = 8

    var body: some View {
        Theme.placeholder
            .overlay {
                CachedAsyncImage(url: url, transaction: Transaction(animation: .easeOut(duration: 0.2))) { phase in
                    if case .success(let image) = phase {
                        image.resizable().scaledToFill()
                    } else {
                        Image(systemName: "music.note")
                            .font(.title2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}

struct SongMenu: View {
    let song: Song

    var body: some View {
        Menu {
            SongMenuItems(song: song)
        } label: {
            RowMoreGlyph()
        }
    }
}

/// The track menu (SongActionsMenu.kt), for every place a song can be held.
struct SongMenuItems: View {
    let song: Song
    /// Set on a row of the account's own playlist, to offer removing it.
    var playlistId: String? = nil
    var onRemoved: (() -> Void)? = nil
    /// Queue rows already belong to the queue: no insertion actions.
    var fromQueue = false
    @EnvironmentObject private var player: PlayerModel
    @EnvironmentObject private var library: LibraryStore
    @ObservedObject private var account = AccountStore.shared
    @Environment(\.inPlayer) private var inPlayer
    @AppStorage(TasteSettings.enabledKey) private var recsEnabled = false

    /// The track menu (SongActionsMenu.kt), in its order: the rating and
    /// Share as tiles, then playlists, then where the track goes next, then
    /// where it leads.
    var body: some View {
        // Which recording is playing leads the player's menu: no point rating
        // or queueing the wrong version of a song.
        if inPlayer, player.current?.videoId == song.videoId, !LocalLibrary.isLocal(song.videoId) {
            let missing = player.missingVersions.contains(song.videoId)
            Section {
                Button { player.switchVersion() } label: {
                    Label(missing ? (song.isVideo ? "Aucune version audio trouvée pour cette vidéo"
                                                  : "Aucune version vidéo trouvée pour ce titre")
                                  : (song.isVideo ? "Convertir en audio" : "Convertir en vidéo"),
                          systemImage: song.isVideo ? "music.note" : "play.rectangle")
                }
                .disabled(missing || player.switchingVersion)
            }
        }
        ControlGroup {
            let liked = library.isLiked(song)
            Button { library.toggleLike(song) } label: {
                Label("J'aime", systemImage: liked ? "star.fill" : "star")
            }
            if account.isSignedIn {
                Button {
                    TasteProfile.shared.learn(.notInterested, song: song)
                    Navigator.shared.perform("Noté « Je n'aime pas »") {
                        try await InnerTube.shared.rate(videoId: song.videoId, .dislike)
                    }
                    if player.current?.videoId == song.videoId { player.next() }
                } label: { Label("Je n'aime pas", systemImage: "heart.slash") }
            }
            if let url = URL(string: "https://music.youtube.com/watch?v=\(song.videoId)") {
                ShareLink(item: url) { Label("Partager", systemImage: "square.and.arrow.up") }
            }
        }
        .controlGroupStyle(.compactMenu)
        if account.isSignedIn {
            Section {
                Button {
                    Navigator.shared.playlistTarget = .init(songs: [song], fromPlayer: inPlayer)
                } label: { Label("Ajouter à la playlist", systemImage: "text.badge.plus") }
                if let playlistId, song.setVideoId != nil {
                    Button(role: .destructive) {
                        Navigator.shared.perform("Retiré de la playlist") {
                            try await InnerTube.shared.removeFromPlaylist(playlistId, song: song)
                            await MainActor.run { onRemoved?() }
                        }
                    } label: { Label("Retirer de cette playlist", systemImage: "text.badge.minus") }
                }
            }
        }
        if recsEnabled {
            // "Recommandations personnalisées" (TasteProfile).
            Section {
                Button {
                    TasteProfile.shared.learn(.notInterested, song: song)
                    if player.current?.videoId == song.videoId { player.next() }
                    Navigator.shared.show("Ce titre ne vous sera plus proposé")
                } label: { Label("Pas intéressé", systemImage: "hand.thumbsdown") }
                if !song.artist.isEmpty {
                    Button {
                        TasteProfile.shared.block(song)
                        Navigator.shared.show("« \(song.artist) » ne sera plus recommandé")
                    } label: { Label("Ne plus recommander cet artiste", systemImage: "person.crop.circle.badge.xmark") }
                }
                Button {
                    Navigator.shared.songInfo = .init(song: song, fromPlayer: inPlayer, why: true)
                } label: { Label("Pourquoi ce titre ?", systemImage: "questionmark.circle") }
            }
        }
        Section {
            Button { player.startRadio(from: song) } label: {
                Label("Lancer la radio", systemImage: "dot.radiowaves.left.and.right")
            }
            if !fromQueue {
                Button { player.playNext(song); Navigator.shared.show("Lira ensuite") } label: {
                    Label("Lire ensuite", systemImage: "text.line.first.and.arrowtriangle.forward")
                }
                Button { player.addToQueue(song); Navigator.shared.show("Ajouté à la file") } label: {
                    Label("Ajouter à la file d'attente", systemImage: "text.line.last.and.arrowtriangle.forward")
                }
            }
        }
        Section {
            // Always offered: a track that came without its album or its
            // artist's channel (Recents, history, a video) has them looked up.
            Button { Navigator.shared.openAlbum(of: song) } label: {
                Label {
                    Text("Ouvrir l'album")
                    if let album = song.album, !album.isEmpty { Text(album) }
                } icon: { Image(systemName: "square.stack") }
            }
            if !song.artist.isEmpty || song.artistId != nil {
                Button {
                    let credit = ArtistCredits.credits(song).first
                    Navigator.shared.openArtist(credit?.name ?? song.artist, id: credit?.browseId ?? song.artistId)
                } label: {
                    Label {
                        Text("Ouvrir l'artiste")
                        if !song.artist.isEmpty { Text(song.artist) }
                    } icon: { Image(systemName: "music.mic") }
                }
            }
            Button {
                Navigator.shared.songInfo = .init(song: song, fromPlayer: inPlayer)
            } label: { Label("Informations sur le titre", systemImage: "info.circle") }
        }
    }
}

/// A page's menu (BrowseActionsMenu.kt): play it, shuffle it, file it in a
/// playlist, queue it, open it, share it. From a card, the page's tracks are
/// fetched when an action needs them.
struct PageMenuItems: View {
    let route: BrowseRoute
    /// The tracks, when the page is already open.
    var songs: [Song]? = nil
    var fromCard = false
    /// The card itself, for "Épingler" (Library pins).
    var item: ShelfItem? = nil
    @EnvironmentObject private var player: PlayerModel
    @ObservedObject private var account = AccountStore.shared
    @Environment(\.inPlayer) private var inPlayer

    private var isArtist: Bool { route.browseId.hasPrefix("UC") }

    var body: some View {
        if !fromCard && account.isSignedIn && !isArtist {
            addToPlaylist
        }
        Section {
            Button { withSongs { player.play($0, source: route.title) } } label: { Label("Lecture", systemImage: "play.fill") }
            Button { withSongs { player.shuffle($0, source: route.title) } } label: { Label("Aléatoire", systemImage: "shuffle") }
            if fromCard && account.isSignedIn && !isArtist { addToPlaylist }
            Button {
                withSongs { player.playNext(contentsOf: $0); Navigator.shared.show("Lira ensuite") }
            } label: { Label("Lire ensuite", systemImage: "text.line.first.and.arrowtriangle.forward") }
            Button {
                withSongs { songs in songs.forEach { player.addToQueue($0) }; Navigator.shared.show("Ajouté à la file") }
            } label: { Label("Ajouter à la file d'attente", systemImage: "text.line.last.and.arrowtriangle.forward") }
        }
        Section {
            if fromCard {
                Button { Navigator.shared.open(route) } label: {
                    Label(openLabel, systemImage: "arrow.up.forward.app")
                }
            }
            if let item {
                let pinned = LibraryPins.shared.isPinned(item)
                Button { LibraryPins.shared.toggle(item) } label: {
                    Label(pinned ? "Désépingler" : "Épingler dans la bibliothèque", systemImage: pinned ? "pin.slash" : "pin")
                }
            }
            if let url = shareURL {
                ShareLink(item: url, subject: Text(route.title)) { Label("Partager", systemImage: "square.and.arrow.up") }
            }
        }
    }

    private var addToPlaylist: some View {
        Button {
            withSongs { Navigator.shared.playlistTarget = .init(songs: $0, fromPlayer: inPlayer) }
        } label: { Label("Ajouter à la playlist", systemImage: "text.badge.plus") }
    }

    private var openLabel: String {
        let id = route.browseId
        if id.hasPrefix("MPRE") { return "Ouvrir l'album" }
        if id.hasPrefix("UC") { return "Ouvrir l'artiste" }
        if id.hasPrefix("VL") { return "Ouvrir la playlist" }
        return "Ouvrir"
    }

    private var shareURL: URL? {
        let id = route.browseId
        if id.hasPrefix("UC") { return URL(string: "https://music.youtube.com/channel/\(id)") }
        if id.hasPrefix("VL") { return URL(string: "https://music.youtube.com/playlist?list=\(id.dropFirst(2))") }
        return URL(string: "https://music.youtube.com/browse/\(id)")
    }

    /// The page's tracks, fetched first when only its card is in hand.
    private func withSongs(_ action: @escaping @MainActor ([Song]) -> Void) {
        if let songs, !songs.isEmpty { action(songs); return }
        let route = self.route
        Task { @MainActor in
            guard let page = try? await InnerTube.shared.page(route), !page.songs.isEmpty else {
                Navigator.shared.show("Impossible de charger ces titres")
                return
            }
            action(page.songs)
        }
    }
}

/// Song info (SongInfoDialog): the album, the release date, the counts of
/// this exact upload and its credits, loaded when it opens.
struct SongInfoSheet: View {
    let song: Song
    @Environment(\.dismiss) private var dismiss
    @State private var info: SongInfo?
    @State private var attempt = 0

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(spacing: 4) {
                        Text(song.title)
                            .font(Typo.scaled(15, .semibold))
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                        if !song.artist.isEmpty {
                            Text(song.artist)
                                .font(Typo.scaled(13))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
                }
                Section {
                    row("Album", info?.album ?? song.album)
                    row("Date de sortie", info?.releaseDate ?? info?.releaseYear)
                    row("Écoutes / vues", info?.views)
                    row("Mentions J’aime", info?.likes)
                    row("Commentaires", info?.comments)
                } footer: {
                    if info?.failed == true {
                        Text("Certaines informations n’ont pas pu être chargées.").foregroundStyle(.red)
                    }
                }
                if let credits = info?.credits, !credits.isEmpty {
                    Section("Crédits") {
                        ForEach(credits, id: \.self) { credit in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(credit.role).font(.footnote).foregroundStyle(.secondary)
                                Text(credit.text)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Informations sur le titre")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Terminé") { dismiss() } }
                if info?.failed == true {
                    ToolbarItem(placement: .cancellationAction) { Button("Réessayer") { attempt += 1 } }
                }
            }
        }
        .task(id: attempt) {
            info = nil
            info = await SongInfoRepository.load(song)
        }
        .presentationDetents([.medium, .large])
    }

    /// Label on the left, value on the right; a small spinner while it loads.
    private func row(_ label: String, _ value: String?) -> some View {
        HStack {
            Text(label).foregroundStyle(.secondary)
            Spacer(minLength: 12)
            if let value {
                Text(value).multilineTextAlignment(.trailing)
            } else if info == nil {
                ProgressView().controlSize(.small)
            } else {
                Text("Non disponible").foregroundStyle(.tertiary)
            }
        }
    }
}

/// Opens a page or plays, depending on what the card is.
struct ShelfItemButton<Content: View>: View {
    let item: ShelfItem
    @ViewBuilder let content: () -> Content
    @EnvironmentObject private var player: PlayerModel

    var body: some View {
        if let browseId = item.browseId {
            NavigationLink(value: BrowseRoute(browseId: browseId, title: item.title)) {
                content().modifier(ZoomSource(route: BrowseRoute(browseId: browseId, title: item.title)))
            }
                .buttonStyle(.plain)
                .contextMenu { PageMenuItems(route: BrowseRoute(browseId: browseId, title: item.title), fromCard: true, item: item) }
        } else if let song = item.song {
            Button { player.playRadio(song) } label: { content() }
                .buttonStyle(.plain)
                .contextMenu { SongMenuItems(song: song) }
        } else {
            content()
        }
    }
}

/// Loading and error states, shared by every screen that fetches.
struct LoadingOverlay: View {
    let isLoading: Bool
    let error: String?
    let isEmpty: Bool
    let retry: () -> Void

    var body: some View {
        if isEmpty {
            if isLoading {
                ProgressView().controlSize(.large)
            } else if let error {
                ContentUnavailableView {
                    Label("Impossible de charger", systemImage: "wifi.exclamationmark")
                } description: {
                    Text(error)
                } actions: {
                    Button("Réessayer", action: retry).buttonStyle(.bordered)
                }
            }
        }
    }
}

extension View {
    /// Album, playlist, artist and mood pages, reachable from any tab.
    func browseDestinations() -> some View {
        navigationDestination(for: BrowseRoute.self) { route in
            Group {
                if route.browseId == MoodGenrePlaylistsView.browseId, let params = route.params {
                    MoodGenrePlaylistsView(title: route.title, params: params)
                } else if route.browseId.hasPrefix(ShelfGridView.routePrefix) {
                    ShelfGridView(title: route.title, items: ShelfGridView.shelf(for: route.browseId)?.items ?? [])
                } else {
                    BrowseView(route: route)
                }
            }
            .modifier(ZoomDestination(route: route))
        }
    }
}
