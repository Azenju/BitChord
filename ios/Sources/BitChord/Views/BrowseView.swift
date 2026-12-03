import SwiftUI

/// An album, playlist, artist or mood page (DetailScreen.kt): the artwork full
/// bleed at the top, dissolving into a page in the artwork's own colour.
struct BrowseView: View {
    let route: BrowseRoute
    @EnvironmentObject private var player: PlayerModel
    @EnvironmentObject private var library: LibraryStore
    @State private var page: BrowsePage?
    @State private var isLoading = false
    @State private var error: String?
    @State private var palette = ArtPalette.fallback
    @State private var renaming = false
    @State private var newName = ""
    @State private var confirmDelete = false
    @State private var saved: Bool?
    @State private var subscribed: Bool?
    @ObservedObject private var account = AccountStore.shared
    @Environment(\.dismiss) private var dismissPage

    private var isArtist: Bool { route.browseId.hasPrefix("UC") }
    private var isAlbum: Bool { route.browseId.hasPrefix("MPRE") }
    /// Library and mood pages are lists of cards, with no release header.
    private var isCollection: Bool { route.browseId.hasPrefix("FE") }

    var body: some View {
        ScrollView {
            if let page {
                VStack(spacing: 0) {
                    if isCollection {
                        collectionHeader(page)
                    } else if isArtist {
                        artistHeader(page)
                    } else {
                        releaseHeader(page)
                    }
                    songs(page)
                    ForEach(page.shelves) { ShelfSection(shelf: $0) }
                    if let about = page.about, !isCollection {
                        aboutSection(about)
                    }
                }
                .padding(.bottom, 24)
            }
        }
        .ignoresSafeArea(edges: isCollection ? [] : .top)
        .background(background.ignoresSafeArea())
        .environment(\.colorScheme, isCollection ? colorScheme : .dark)
        .overlay { LoadingOverlay(isLoading: isLoading, error: error, isEmpty: page == nil) { Task { await load() } } }
        .navigationTitle(isCollection ? (page?.title ?? route.title) : "")
        .navigationBarTitleDisplayMode(isCollection ? .large : .inline)
        .toolbar {
            if let page, !isCollection {
                ToolbarItem(placement: .topBarTrailing) { pageMenu(page) }
            }
        }
        .alert("Renommer la playlist", isPresented: $renaming) {
            TextField("Nom", text: $newName)
            Button("Renommer") { rename() }
            Button("Annuler", role: .cancel) {}
        }
        .confirmationDialog("Supprimer cette playlist de ton compte ?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Supprimer", role: .destructive) { deletePlaylist() }
        }
        .task(id: route) { if page == nil { await load() } }
        .miniPlayerInset()
    }

    @Environment(\.colorScheme) private var colorScheme

    @ViewBuilder private var background: some View {
        if isCollection {
            Color(uiColor: .systemBackground)
        } else {
            LinearGradient(colors: [palette.base, palette.base.opacity(0.85), Color(white: 0.06)],
                           startPoint: .top, endPoint: .bottom)
        }
    }

    private var shareURL: URL? {
        let id = route.browseId
        if id.hasPrefix("UC") { return URL(string: "https://music.youtube.com/channel/\(id)") }
        if id.hasPrefix("VL") { return URL(string: "https://music.youtube.com/playlist?list=\(id.dropFirst(2))") }
        return URL(string: "https://music.youtube.com/browse/\(id)")
    }

    // MARK: Page menu (BrowseActionsMenu.kt)

    private func pageMenu(_ page: BrowsePage) -> some View {
        Menu {
            if !page.songs.isEmpty {
                Button { player.playNext(contentsOf: page.songs); Navigator.shared.show("Lira ensuite") } label: {
                    Label("Lire ensuite", systemImage: "text.line.first.and.arrowtriangle.forward")
                }
                Button { page.songs.forEach { player.addToQueue($0) }; Navigator.shared.show("Ajouté à la file") } label: {
                    Label("Ajouter à la file", systemImage: "text.line.last.and.arrowtriangle.forward")
                }
            }
            if account.isSignedIn {
                if isArtist {
                    let isSubscribed = subscribed ?? page.subscribed ?? false
                    Button {
                        subscribed = !isSubscribed
                        Navigator.shared.perform(isSubscribed ? "Abonnement annulé" : "Abonné à \(page.title)") {
                            try await InnerTube.shared.setSubscribed(channelId: route.browseId, !isSubscribed)
                        }
                    } label: {
                        isSubscribed
                            ? Label("Se désabonner", systemImage: "person.badge.minus")
                            : Label("S'abonner", systemImage: "person.badge.plus")
                    }
                } else if page.isEditable {
                    Button { newName = page.title; renaming = true } label: { Label("Renommer", systemImage: "pencil") }
                    Button(role: .destructive) { confirmDelete = true } label: { Label("Supprimer la playlist", systemImage: "trash") }
                } else if let playlistId = page.playlistId ?? (route.browseId.hasPrefix("VL") ? route.browseId : nil) {
                    let isSaved = saved ?? false
                    Button {
                        saved = !isSaved
                        Navigator.shared.perform(isSaved ? "Retiré de la bibliothèque" : "Ajouté à la bibliothèque") {
                            try await InnerTube.shared.savePlaylist(playlistId, saved: !isSaved)
                        }
                    } label: {
                        isSaved
                            ? Label("Retirer de la bibliothèque", systemImage: "minus.circle")
                            : Label("Ajouter à la bibliothèque", systemImage: "plus.circle")
                    }
                }
                if !page.songs.isEmpty {
                    Button {
                        Navigator.shared.playlistTarget = .init(songs: page.songs, fromPlayer: false)
                    } label: { Label("Ajouter à une playlist…", systemImage: "text.badge.plus") }
                }
            }
            if let url = shareURL {
                ShareLink(item: url, subject: Text(page.title)) { Label("Partager", systemImage: "square.and.arrow.up") }
            }
        } label: {
            Image(systemName: "ellipsis")
        }
    }

    private func rename() {
        let name = newName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        page?.title = name
        let id = route.browseId
        Navigator.shared.perform("Playlist renommée") { try await InnerTube.shared.renamePlaylist(id, title: name) }
    }

    private func deletePlaylist() {
        let id = route.browseId
        Navigator.shared.perform("Playlist supprimée") { try await InnerTube.shared.deletePlaylist(id) }
        dismissPage()
    }

    // MARK: Headers

    /// Album and playlist: square sleeve, title, credit in the page's tint, meta,
    /// then Play (white) and Shuffle (glass).
    private func releaseHeader(_ page: BrowsePage) -> some View {
        VStack(spacing: 0) {
            FadingHero(url: page.thumbnailURL.map(largeArtwork), aspect: 1)
                .padding(.bottom, -56)
            VStack(spacing: 2) {
                Text(page.title)
                    .font(.system(size: 22, weight: .bold))
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                if let credit = page.credit {
                    Text(credit)
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(palette.accent)
                        .lineLimit(1)
                }
                if !page.meta.isEmpty {
                    Text(page.meta.uppercased())
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.top, 4)
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                }
            }
            .padding(.horizontal, Theme.gutter)
            if !page.songs.isEmpty {
                HStack(spacing: 12) {
                    ActionPill(title: "Lecture", systemImage: "play.fill", filled: true) {
                        player.play(page.songs, source: page.title)
                    }
                    ActionPill(title: "Aléatoire", systemImage: "shuffle") {
                        player.shuffle(page.songs, source: page.title)
                    }
                }
                .padding(.horizontal, Theme.gutter)
                .padding(.top, 18)
            }
        }
        .padding(.bottom, 18)
    }

    /// Artist: a hero photo under the name, then shuffle · ▶ · radio.
    private func artistHeader(_ page: BrowsePage) -> some View {
        VStack(spacing: 0) {
            ZStack(alignment: .bottomLeading) {
                FadingHero(url: page.thumbnailURL.map(largeArtwork), aspect: 1)
                Text(page.title)
                    .font(.system(size: 38, weight: .heavy))
                    .tracking(-0.8)
                    .lineLimit(2)
                    .minimumScaleFactor(0.6)
                    .shadow(color: .black.opacity(0.35), radius: 10)
                    .padding(.horizontal, Theme.gutter)
                    .padding(.bottom, 64)
            }
            .padding(.bottom, -48)
            if !page.meta.isEmpty || !page.subtitle.isEmpty {
                Text(page.meta.isEmpty ? page.subtitle : page.meta)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Theme.gutter)
                    .padding(.bottom, 14)
            }
            HStack(spacing: 22) {
                GlassCircleButton(systemImage: "shuffle", size: 50, glyph: 18) {
                    player.shuffle(page.songs, source: page.title)
                }
                Button {
                    player.play(page.songs, source: page.title)
                } label: {
                    Image(systemName: "play.fill")
                        .font(.system(size: 26, weight: .bold))
                        .foregroundStyle(.black)
                        .offset(x: 2)
                        .frame(width: 66, height: 66)
                        .background(.white, in: Circle())
                }
                .buttonStyle(PressScaleStyle())
                .disabled(page.songs.isEmpty)
                GlassCircleButton(systemImage: "dot.radiowaves.left.and.right", size: 50, glyph: 18) {
                    if let first = page.songs.first { player.startRadio(from: first, source: "Radio \(page.title)") }
                }
            }
            .padding(.bottom, 22)
        }
    }

    /// Library and mood pages: no artwork, just the cards (large title above).
    private func collectionHeader(_ page: BrowsePage) -> some View {
        Group {
            if !page.songs.isEmpty {
                HStack(spacing: 12) {
                    ActionPill(title: "Lecture", systemImage: "play.fill", filled: true) {
                        player.play(page.songs, source: page.title)
                    }
                    .environment(\.colorScheme, .dark)
                    ActionPill(title: "Aléatoire", systemImage: "shuffle") {
                        player.shuffle(page.songs, source: page.title)
                    }
                }
                .padding(.horizontal, Theme.gutter)
                .padding(.vertical, 12)
            }
        }
    }

    // MARK: Songs

    @ViewBuilder private func songs(_ page: BrowsePage) -> some View {
        if !page.songs.isEmpty {
            if isArtist {
                // Top songs, four to a page, as Recents on the home.
                ShelfSection(shelf: HomeShelf(
                    title: "Titres populaires", strapline: nil,
                    items: page.songs.map { ShelfItem(title: $0.title, subtitle: $0.album ?? $0.artist, thumbnailURL: $0.thumbnailURL, videoId: $0.videoId) },
                    isList: true
                ))
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(Array(page.songs.enumerated()), id: \.offset) { offset, song in
                        SongRow(song: song, showArtwork: !isAlbum, number: offset + 1,
                                playlistId: page.isEditable ? route.browseId : nil) {
                            self.page?.songs.removeAll { $0.setVideoId == song.setVideoId }
                        }
                            .contentShape(Rectangle())
                            .onTapGesture { player.play(page.songs, startAt: offset, source: page.title) }
                            .contextMenu {
                                SongMenuItems(song: song, playlistId: page.isEditable ? route.browseId : nil) {
                                    self.page?.songs.removeAll { $0.setVideoId == song.setVideoId }
                                }
                            }
                        Divider()
                            .overlay(Theme.outline)
                            .padding(.leading, isAlbum ? Theme.numberedRowDividerInset : Theme.rowDividerInset)
                    }
                }
                .padding(.bottom, 26)
            }
        }
    }

    private func aboutSection(_ about: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("À propos").font(.system(size: 20, weight: .bold))
            Text(about)
                .font(.system(size: 15))
                .foregroundStyle(.secondary)
                .lineLimit(6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .glass(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .padding(.horizontal, Theme.gutter)
        .padding(.bottom, 26)
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            let fresh = try await InnerTube.shared.page(route)
            page = fresh
            error = nil
            if !isCollection {
                let colours = await ArtPalette.load(fresh.thumbnailURL)
                withAnimation(.easeInOut(duration: 0.4)) { palette = colours }
            }
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// A picture at full width whose lower part dissolves into the page.
struct FadingHero: View {
    let url: URL?
    var aspect: CGFloat = 1

    var body: some View {
        Color.clear
            .aspectRatio(aspect, contentMode: .fit)
            .frame(maxWidth: .infinity)
            .overlay {
                AsyncImage(url: url, transaction: Transaction(animation: .easeOut(duration: 0.3))) { phase in
                    if case .success(let image) = phase {
                        image.resizable().scaledToFill()
                    } else {
                        Theme.placeholder
                    }
                }
            }
            .clipped()
            .mask(
                LinearGradient(stops: [
                    .init(color: .black, location: 0),
                    .init(color: .black, location: 0.6),
                    .init(color: .black.opacity(0.5), location: 0.8),
                    .init(color: .clear, location: 1),
                ], startPoint: .top, endPoint: .bottom)
            )
    }
}
