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
    @State private var reordering = false
    @State private var saved: Bool?
    @State private var subscribed: Bool?
    @ObservedObject private var account = AccountStore.shared
    @ObservedObject private var canvasSettings = CanvasSettings.shared
    @Environment(\.dismiss) private var dismissPage
    /// Apple Music's photo, title logo and clip for an artist, once proved to be them.
    @State private var appleArt: AppleArtistArt?
    /// An album's animated cover, or an artist's clip.
    @State private var canvas: CanvasArtwork?
    @State private var viewport = CGSize(width: 390, height: 844)
    /// The tallest the page has been at its current width. The sleeve's
    /// layout is decided on it, not on the height of the moment: that one
    /// shrinks as the tab bar folds on a scroll and as the page zooms in,
    /// and the sleeve went back to a square each time (IMG_0450).
    @State private var tallest: CGFloat = 844
    /// The filter box under the header, and what is typed in it (DetailSearchField).
    @State private var searching = false
    @State private var query = ""
    @FocusState private var searchFocused: Bool
    @AppStorage("detail.songSort") private var sortRaw = DetailSongSort.standard.rawValue
    @State private var loadingMore = false
    @AppStorage(AppPrefs.fullBleedDetailArtwork) private var fullBleedDetail = false
    /// A handwritten signature from the user's own API, where Apple has no title logo.
    @State private var signature: ArtistSignature?
    @AppStorage(AppPrefs.signaturesEnabled) private var signaturesOn = false
    @AppStorage(AppPrefs.signaturesURL) private var signaturesBase = ""

    private var isArtist: Bool { route.browseId.hasPrefix("UC") }
    /// "Pochette d'album/playlist plein écran": the sleeve the page's width, off
    /// the top of the screen, where the window is tall enough to keep a page under it.
    private var bleedsSleeve: Bool {
        fullBleedDetail && !isArtist && !isCollection && page?.thumbnailURL != nil
            && viewport.width <= tallest * 0.62
    }
    private var isAlbum: Bool { route.browseId.hasPrefix("MPRE") }
    /// Library and mood pages are lists of cards, with no release header.
    private var isCollection: Bool { route.browseId.hasPrefix("FE") }
    private var isLibraryFeed: Bool {
        route.browseId.hasPrefix("FEmusic_liked") || route.browseId.hasPrefix("FEmusic_library")
    }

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
                        if searching { searchField }
                    }
                    // A release's blurb sits above its tracks; an artist's closes the page.
                    if isAlbum, let about = page.about, !about.isEmpty {
                        AboutBlurb(title: "À propos de l'album", text: about, tint: palette.accent)
                            .padding(.bottom, 12)
                    }
                    songs(page)
                    if isLibraryFeed {
                        // A library feed opened in full is a grid of its cards.
                        ForEach(page.shelves) { shelf in
                            if page.shelves.count > 1 { SectionHeader(title: shelf.title) }
                            ShelfGrid(items: shelf.items, width: viewport.width)
                                .padding(.bottom, 20)
                        }
                    } else {
                        // An artist's rows stop at five, the rest behind Tout afficher.
                        // An artist's or an album's carousels take the page's heading
                        // (SectionHeading), like Meilleures chansons above them.
                        ForEach(page.shelves) {
                            ShelfSection(shelf: $0, maxItems: isArtist ? 5 : nil, prominent: true,
                                         tint: isCollection ? Theme.primary : palette.accent)
                        }
                    }
                    // The counts close the section, so a page with no blurb still gets it for them.
                    // The signature closes the section when Apple's logo has the header.
                    let aboutSignature = appleArt?.logoURL != nil ? signature : nil
                    if isArtist, page.about?.isEmpty == false || page.subscriberCountText != nil || page.monthlyListeners != nil
                        || aboutSignature != nil {
                        AboutBlurb(title: "À propos de l'artiste", text: page.about ?? "", tint: palette.accent,
                                   subscribers: page.subscriberCountText, listeners: page.monthlyListeners,
                                   signature: aboutSignature, signer: page.title)
                            .padding(.top, 28)
                    }
                }
                .padding(.bottom, 24)
            }
        }
        // The page fades in over the spinner rather than cutting in.
        .animation(.easeOut(duration: 0.3), value: page == nil)
        // The artist photo runs up under the bar; a release's sleeve is framed below it.
        .ignoresSafeArea(edges: isArtist || bleedsSleeve ? .top : [])
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
            // A new width (a turn of the phone, a split screen) starts over.
            tallest = size.width == viewport.width ? max(tallest, size.height) : size.height
            viewport = size
        }
        .background(background.ignoresSafeArea())
        .environment(\.colorScheme, isCollection ? colorScheme : .dark)
        .overlay { LoadingOverlay(isLoading: isLoading, error: error, isEmpty: page == nil) { Task { await load() } } }
        .reloadOnReconnect(when: error != nil && page == nil) { await load() }
        .navigationTitle(isCollection ? (page?.title ?? route.title) : "")
        .navigationBarTitleDisplayMode(isCollection ? .large : .inline)
        // Over a photo the back button is the chevron alone, as Apple Music's:
        // the previous page's name would be lost in the picture.
        .toolbarRole(isArtist || bleedsSleeve ? .editor : .automatic)
        .toolbar {
            if let page, !isCollection {
                // Search and sort flank the menu on a release, as Apple Music's
                // share and "…" do; an artist has no single list to narrow.
                if !isArtist && !page.songs.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                searching.toggle()
                                if !searching { query = "" }
                            }
                            searchFocused = searching
                        } label: {
                            Image(systemName: searching ? "xmark" : "magnifyingglass")
                        }
                        .accessibilityLabel(searching ? "Fermer la recherche" : "Rechercher dans cette liste")
                    }
                    ToolbarItem(placement: .topBarTrailing) { sortMenu }
                }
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
        .fullScreenCover(isPresented: $reordering) {
            ReorderPlaylistView(route: route, title: page?.title ?? route.title, palette: palette) { songs in
                // In the new order straight away, rather than after a re-fetch
                // the feed may still answer with the old one.
                page?.songs = songs
                page?.continuation = nil
            }
        }
        .task(id: route) { if page == nil { await load() } }
        .task(id: SignatureLookup(title: page?.title, settled: page != nil, enabled: signaturesOn, base: signaturesBase)) {
            await lookUpSignature()
        }
        .task(id: MotionLookup(title: page?.title, credit: releaseCredit, songs: page?.songs.count ?? -1, allowed: canvasSettings.allowedNow)) {
            await lookUpMotion()
        }
        .miniPlayerInset()
    }

    @Environment(\.colorScheme) private var colorScheme

    @ViewBuilder private var background: some View {
        if isCollection {
            Color(uiColor: .systemBackground)
        } else {
            // One flat colour: the artist photo dissolves into it, a release's sleeve sits framed on it.
            palette.base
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
            PageMenuItems(route: route, songs: page.songs)
            if account.isSignedIn && page.isEditable {
                Section {
                    Button { newName = page.title; renaming = true } label: { Label("Renommer", systemImage: "pencil") }
                    if page.songs.count > 1 {
                        Button { reordering = true } label: {
                            Label("Réorganiser les titres", systemImage: "arrow.up.arrow.down")
                        }
                    }
                    Button(role: .destructive) { confirmDelete = true } label: { Label("Supprimer la playlist", systemImage: "trash") }
                }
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

    /// Album and playlist (ReleaseHeader): the framed sleeve, its clip inside
    /// the frame, the title, the credit (tap for the artist), the meta line,
    /// then Shuffle · Play · Add to library.
    private func releaseHeader(_ page: BrowsePage) -> some View {
        let sleeve = max(min(viewport.width * 0.76, viewport.height * 0.5), 120)
        let artist = page.songs.first
        return VStack(spacing: 0) {
            if bleedsSleeve {
                // Laid out 44pt shorter than it draws, so the title rides up into the dissolve.
                ZStack {
                    FadingHero(url: page.thumbnailURL.map(largeArtwork))
                    if let canvas, isAlbum {
                        FadingCanvas(canvas: canvas)
                            .mask(LinearGradient(stops: [
                                .init(color: .black, location: 0.58),
                                .init(color: .clear, location: 1),
                            ], startPoint: .top, endPoint: .bottom))
                    }
                }
                .frame(width: viewport.width, height: viewport.width)
                .padding(.bottom, -44)
            } else {
                framedSleeve(page, side: sleeve)
            }

            Text(page.title)
                .font(Typo.headlineMedium)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .padding(.horizontal, Self.headerGutter)
                .padding(.top, 20)
            if let credit = releaseCredit, !credit.isEmpty {
                Button {
                    if let id = artist?.artistId { Navigator.shared.open(BrowseRoute(browseId: id, title: artist?.artist ?? credit)) }
                } label: {
                    Text(credit)
                        .font(Typo.scaled(19, .regular))
                        .foregroundStyle(palette.accent)
                        .lineLimit(1)
                }
                .buttonStyle(.plain)
                .disabled(artist?.artistId == nil)
                .padding(.horizontal, Self.headerGutter)
                .padding(.top, 2)
            }
            if !page.meta.isEmpty {
                Text(page.meta)
                    .font(Typo.labelMedium)
                    .foregroundStyle(palette.accent.opacity(0.8))
                    .lineLimit(1)
                    .padding(.horizontal, Self.headerGutter)
                    .padding(.top, 4)
            }
            if !page.songs.isEmpty {
                HStack(spacing: 14) {
                    LightCircleButton(systemImage: "shuffle") { player.shuffle(page.songs, source: page.title) }
                    ActionPill(title: "Lecture", systemImage: "play.fill", filled: true) {
                        player.play(page.songs, source: page.title)
                    }
                    let playlistId = page.playlistId ?? (route.browseId.hasPrefix("VL") ? route.browseId : nil)
                    let isSaved = saved ?? false
                    LightCircleButton(systemImage: isSaved ? "checkmark" : "plus",
                                      enabled: account.isSignedIn && playlistId != nil && !page.isEditable) {
                        guard let playlistId else { return }
                        saved = !isSaved
                        Navigator.shared.perform(isSaved ? "Retiré de la bibliothèque" : "Ajouté à la bibliothèque") {
                            try await InnerTube.shared.savePlaylist(playlistId, saved: !isSaved)
                        }
                    }
                }
                .frame(maxWidth: 420)
                .padding(.horizontal, Self.headerGutter)
                .padding(.top, 18)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.bottom, 18)
    }

    /// The sleeve in its frame, its clip inside it.
    private func framedSleeve(_ page: BrowsePage, side sleeve: CGFloat) -> some View {
        ZStack {
            palette.base.opacity(0.6)
            CachedAsyncImage(url: page.thumbnailURL.map(largeArtwork), transaction: Transaction(animation: .easeOut(duration: 0.25))) { phase in
                if case .success(let image) = phase { image.resizable().scaledToFill() } else { Color.clear }
            }
            if let canvas, isAlbum {
                FadingCanvas(canvas: canvas)
            }
        }
        .frame(width: sleeve, height: sleeve)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.white.opacity(0.08), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.35), radius: 18, y: 6)
        .padding(.top, 8)
    }

    /// Artist (ArtistHeader, PageBackground): the photo, or Apple's clip, the
    /// page's width and a little taller, dissolving into the page colour;
    /// Apple's title logo over its foot where there is one, the name until it
    /// has drawn; then Shuffle · Play · Subscribe.
    private func artistHeader(_ page: BrowsePage) -> some View {
        let width = viewport.width
        let artHeight = min(width / 0.95, viewport.height * 0.6)
        return VStack(spacing: 0) {
            ZStack(alignment: .top) {
                ArtistBackdrop(url: appleArt?.heroURL ?? page.thumbnailURL.map(largeArtwork), canvas: canvas, wash: palette.base)
                    .frame(width: width, height: artHeight)
                    // Pulled down, the photo stretches to fill the gap (Apple Music's
                    // artist page); scrolled up, it goes a little slower than the page.
                    .visualEffect { content, proxy in
                        let y = proxy.frame(in: .scrollView(axis: .vertical)).minY
                        let height = max(proxy.size.height, 1)
                        return content
                            .scaleEffect(y > 0 ? 1 + y / height : 1, anchor: .bottom)
                            .offset(y: y < 0 ? -y * 0.3 : 0)
                    }
                ZStack(alignment: .bottom) {
                    Color.clear.frame(height: max(artHeight + 44 - 64, 0))
                    ArtistTitle(name: page.title, logo: appleArt?.logoURL, aspect: appleArt?.logoAspect ?? 1,
                                signature: signature, width: width, artHeight: artHeight)
                }
            }
            if !page.meta.isEmpty || !page.subtitle.isEmpty {
                Text(page.meta.isEmpty ? page.subtitle : page.meta)
                    .font(Typo.labelMedium)
                    .foregroundStyle(.white.opacity(0.7))
                    .lineLimit(1)
                    .padding(.horizontal, Self.headerGutter)
                    .padding(.bottom, 14)
            }
            if !page.songs.isEmpty {
                HStack(spacing: 24) {
                    LightCircleButton(systemImage: "shuffle", size: 52) { player.shuffle(page.songs, source: page.title) }
                    PunchedPlayButton(size: 70, fill: appleArt?.keyColor.map { Color(hex: $0) } ?? .white) {
                        player.play(page.songs, source: page.title)
                    }
                    let isSubscribed = subscribed ?? page.subscribed ?? false
                    LightCircleButton(systemImage: isSubscribed ? "star.fill" : "star", size: 52,
                                      enabled: account.isSignedIn) {
                        subscribed = !isSubscribed
                        Navigator.shared.perform(isSubscribed ? "Abonnement annulé" : "Abonné à \(page.title)") {
                            try await InnerTube.shared.setSubscribed(channelId: route.browseId, !isSubscribed)
                        }
                    }
                }
                .padding(.horizontal, Self.headerGutter)
                .padding(.bottom, 22)
            }
        }
    }

    /// The inset the header text and the action row share (HEADER_GUTTER).
    static let headerGutter: CGFloat = Theme.gutter + 8

    /// Who made a release, as the catalogue services know them: the header's
    /// credit, or the tracks' own when the header leaves it out.
    private var releaseCredit: String? {
        guard let page else { return nil }
        if let credit = page.credit, !credit.isEmpty { return credit }
        return page.songs.first?.artist
    }

    private struct MotionLookup: Equatable {
        var title: String?
        var credit: String?
        var songs: Int
        var allowed: Bool
    }

    private struct SignatureLookup: Equatable {
        var title: String?
        var settled: Bool
        var enabled: Bool
        var base: String
    }

    /// The artist's signature, asked again a few times: a sleeping self-hosted
    /// API can take most of a minute to wake.
    private func lookUpSignature() async {
        guard isArtist, let page else { return }
        guard let base = ArtistSignatures.effectiveBase(enabled: signaturesOn, base: signaturesBase) else {
            signature = nil
            return
        }
        for wait in [0, 5, 15, 30] {
            if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
            guard !Task.isCancelled else { return }
            if let found = await ArtistSignatures.signature(for: page.title, base: base) {
                signature = found
                return
            }
        }
    }

    /// An album's clip from the same lookups the player uses; an artist's
    /// from the Apple lookup that finds its photo, once the songs are in,
    /// since they are what proves Apple's artist is this one.
    private func lookUpMotion() async {
        guard let page, !isCollection else { return }
        if isArtist {
            if appleArt == nil { appleArt = AppleArtistArtRepository.cached(route.browseId) }
            if !page.songs.isEmpty || !page.shelves.isEmpty {
                let found = await AppleArtistArtRepository.artFor(browseId: route.browseId, artistName: page.title) {
                    AppleCatalogue.titlesOf(page)
                }
                guard !Task.isCancelled else { return }
                if let found {
                    appleArt = found
                    withAnimation(.easeInOut(duration: 0.4)) {
                        palette = ArtPalette.from(background: found.background, accent: found.accent)
                    }
                }
            }
            canvas = canvasSettings.allowedNow ? appleArt?.videoURL.map { CanvasArtwork(url: $0) } : nil
            return
        }
        guard isAlbum, canvasSettings.allowedNow else {
            canvas = nil
            return
        }
        guard let credit = releaseCredit, !credit.isEmpty else { return }
        // The credit can fill in once the tracks load: keep a playing clip if a second pass finds nothing.
        if let found = await CanvasRepository.shared.canvas(album: page.title, artist: credit), !Task.isCancelled {
            canvas = found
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

    // MARK: Search and sort

    private var sort: DetailSongSort { DetailSongSort(rawValue: sortRaw) ?? .standard }

    private var sortMenu: some View {
        Menu {
            Picker("Trier les morceaux", selection: $sortRaw) {
                ForEach(DetailSongSort.allCases) { option in
                    Text(option.label).tag(option.rawValue)
                }
            }
        } label: {
            Image(systemName: "arrow.up.arrow.down")
        }
        .accessibilityLabel("Trier les morceaux")
    }

    /// Live, since the list it narrows is already in hand; clearing and
    /// closing are the same tap once the box is empty.
    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(palette.accent.opacity(0.8))
            ZStack(alignment: .leading) {
                if query.isEmpty {
                    Text("Rechercher dans cette liste")
                        .font(Typo.bodyLarge)
                        .foregroundStyle(.white.opacity(0.55))
                        .lineLimit(1)
                }
                TextField("", text: $query)
                    .font(Typo.bodyLarge)
                    .foregroundStyle(.white)
                    .tint(palette.accent)
                    .focused($searchFocused)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .submitLabel(.search)
            }
            Button {
                if query.isEmpty {
                    withAnimation(.easeInOut(duration: 0.2)) { searching = false }
                } else {
                    query = ""
                }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.55))
                    .frame(width: 30, height: 30)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(query.isEmpty ? "Fermer la recherche" : "Effacer la recherche")
        }
        .padding(.horizontal, 12)
        .frame(height: 46)
        .background(Theme.surface.opacity(0.6), in: Capsule())
        .overlay(Capsule().stroke(.white.opacity(0.10), lineWidth: 0.5))
        .padding(.horizontal, Self.headerGutter)
        .padding(.bottom, 10)
        .transition(.opacity.combined(with: .move(edge: .top)))
    }

    // MARK: Songs

    @ViewBuilder private func songs(_ page: BrowsePage) -> some View {
        if !page.songs.isEmpty {
            if isArtist {
                ArtistTopSongs(songs: Array(page.songs.prefix(20)), source: page.title, tint: palette.accent)
            } else {
                let matches = DetailSongSort.matching(sort.apply(Array(page.songs.enumerated())), query)
                let queue = matches.map(\.element)
                let editable = page.isEditable ? route.browseId : nil
                LazyVStack(spacing: 0) {
                    if matches.isEmpty {
                        MessageState(message: "Rien ne correspond à « \(query) »")
                    }
                    ForEach(Array(matches.enumerated()), id: \.element.offset) { position, entry in
                        let song = entry.element
                        // The track's place on the release, not in what the filter or a sort left.
                        SongRow(song: song, showArtwork: !isAlbum, number: entry.offset + 1,
                                playlistId: editable, rowBackground: palette.base) {
                            self.page?.songs.removeAll { $0.setVideoId == song.setVideoId }
                        }
                            .contentShape(Rectangle())
                            .onTapGesture { player.play(queue, startAt: position, source: page.title) }
                            .contextMenu {
                                SongMenuItems(song: song, playlistId: editable) {
                                    self.page?.songs.removeAll { $0.setVideoId == song.setVideoId }
                                }
                            }
                            .onAppear { if entry.offset >= page.songs.count - 8 { loadMore() } }
                        if position < matches.count - 1 {
                            Divider()
                                .overlay(Theme.outline)
                                .padding(.leading, isAlbum ? Theme.numberedRowDividerInset : Theme.rowDividerInset)
                        }
                    }
                    if loadingMore {
                        ProgressView().tint(.white).padding(.vertical, 16)
                    }
                }
                .padding(.bottom, 26)
            }
        }
        suggestions(page)
    }

    /// What YouTube offers to round an owned playlist out, each with its own add button.
    @ViewBuilder private func suggestions(_ page: BrowsePage) -> some View {
        let suggested = DetailSongSort.matching(Array(page.suggested.enumerated()), query).map(\.element)
        if !suggested.isEmpty && !isArtist {
            VStack(alignment: .leading, spacing: 0) {
                Text("Suggestions")
                    .font(Typo.titleLarge)
                    .foregroundStyle(.white)
                    .padding(.horizontal, Theme.gutter)
                    .padding(.bottom, 8)
                ForEach(Array(suggested.enumerated()), id: \.element.videoId) { index, song in
                    SuggestedSongRow(song: song, tint: palette.accent) {
                        addSuggested(song)
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { player.play(suggested, startAt: index, source: page.title) }
                    .contextMenu { SongMenuItems(song: song) }
                    if index < suggested.count - 1 {
                        Divider().overlay(Theme.outline).padding(.leading, Theme.rowDividerInset)
                    }
                }
            }
            .padding(.bottom, 26)
        }
    }

    /// Into the playlist, where YouTube puts it: at its end.
    private func addSuggested(_ song: Song) {
        guard account.isSignedIn else { return }
        let id = String(route.browseId.hasPrefix("VL") ? route.browseId.dropFirst(2) : Substring(route.browseId))
        page?.suggested.removeAll { $0.videoId == song.videoId }
        Task { @MainActor in
            do {
                try await InnerTube.shared.addToPlaylist(id, videoIds: [song.videoId])
                if page?.continuation == nil, page?.songs.contains(where: { $0.videoId == song.videoId }) == false {
                    page?.songs.append(song)
                }
                Navigator.shared.show("Ajouté à la playlist")
            } catch {
                page?.suggested.append(song)
                Navigator.shared.show("Impossible d'ajouter ce titre")
            }
        }
    }

    /// The playlist's next hundred rows, asked as the list nears its end.
    private func loadMore() {
        guard !loadingMore, let token = page?.continuation else { return }
        loadingMore = true
        let artist = page?.credit, art = page?.thumbnailURL
        Task { @MainActor in
            defer { loadingMore = false }
            guard let next = try? await InnerTube.shared.pageContinuation(token, fallbackArtist: artist, fallbackThumbnail: art),
                  var current = page, current.continuation == token else { return }
            var known = Set(current.songs.map(\.videoId))
            let added = next.songs.filter { known.insert($0.videoId).inserted }
            var knownSuggested = Set(current.suggested.map(\.videoId))
            let addedSuggested = next.suggested.filter { !known.contains($0.videoId) && knownSuggested.insert($0.videoId).inserted }
            current.songs += added
            current.suggested += addedSuggested
            // A page with nothing new has looped back rather than run dry.
            current.continuation = added.isEmpty && addedSuggested.isEmpty ? nil : next.continuation
            page = current
        }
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
                // Apple's own colours for the artist's picture win once they are in.
                if !(isArtist && appleArt != nil) {
                    withAnimation(.easeInOut(duration: 0.4)) { palette = colours }
                }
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
                CachedAsyncImage(url: url, transaction: Transaction(animation: .easeOut(duration: 0.3))) { phase in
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

/// A clip over a still, shown once a frame of it is on screen.
struct FadingCanvas: View {
    let canvas: CanvasArtwork
    var playing = true
    @State private var rendered = false

    var body: some View {
        CanvasVideo(canvas: canvas, playing: playing, onRendered: { if rendered != $0 { rendered = $0 } })
            .id(canvas.url)
            .opacity(rendered ? 1 : 0)
            .animation(.easeInOut(duration: 0.4), value: rendered)
    }
}

/// The artist photo behind the header (PageBackground): Apple's clip over it
/// when there is one; its foot blurred, then dissolved into the page colour.
private struct ArtistBackdrop: View {
    let url: URL?
    let canvas: CanvasArtwork?
    let wash: Color

    var body: some View {
        // Every layer held to the frame: a photo taller than it used to spill
        // past the foot, its blurred copy showing under the wash as a hard
        // line between the name and the buttons (IMG_0435).
        Color.clear.overlay {
            ZStack {
                wash.opacity(0.6)
                photo()
                if let canvas {
                    FadingCanvas(canvas: canvas)
                } else {
                    // The picture loses its detail before its colour. Not under a
                    // clip: a still blurred over a moving foot would freeze it.
                    // Blurred once, small, by ImagePipeline: a live 48 pt blur
                    // was redrawn on every frame of the page's scroll.
                    photo(blur: 0.1)
                        .mask(LinearGradient(stops: [
                            .init(color: .clear, location: 0.55),
                            .init(color: .black, location: 0.85),
                        ], startPoint: .top, endPoint: .bottom))
                }
                LinearGradient(stops: [
                    .init(color: wash.opacity(0), location: 0.45),
                    .init(color: wash.opacity(0.30), location: 0.65),
                    .init(color: wash.opacity(0.72), location: 0.82),
                    .init(color: wash.opacity(0.95), location: 0.94),
                    .init(color: wash, location: 1),
                ], startPoint: .top, endPoint: .bottom)
            }
        }
        .clipped()
    }

    private func photo(blur: CGFloat = 0) -> some View {
        Color.clear.overlay {
            CachedAsyncImage(url: url, blur: blur, transaction: Transaction(animation: .easeOut(duration: 0.3))) { phase in
                if case .success(let image) = phase { image.resizable().scaledToFill() } else { Color.clear }
            }
        }
        .clipped()
    }
}

/// Apple's title logo, capped at 82 % of the width and 30 % of the photo's
/// height; the name stands in until it has drawn, or if it never does.
private struct ArtistTitle: View {
    let name: String
    let logo: URL?
    let aspect: Double
    var signature: ArtistSignature? = nil
    let width: CGFloat
    let artHeight: CGFloat
    @State private var signatureShown = false

    var body: some View {
        if logo == nil, let signature {
            // A panoramic ink strip, drawn at 70 % of a title logo's size;
            // the name stays until it has drawn.
            let ratio = CGFloat(min(max(signature.aspect, 0.4), 6))
            let height = min(width * 0.82 / ratio, artHeight * 0.30) * 0.7
            ZStack {
                if !signatureShown { nameText }
                VStack(spacing: 6) {
                    SignatureImage(signature: signature, onShown: { signatureShown = true })
                        .frame(width: height * ratio, height: height)
                    if signatureShown { SignedBy(name: name, alignment: .center) }
                }
                .padding(.top, 14)
                .padding(.bottom, 20)
                .opacity(signatureShown ? 1 : 0)
            }
        } else if let logo {
            let ratio = CGFloat(min(max(aspect, 0.4), 6))
            let height = min(width * 0.82 / ratio, artHeight * 0.30)
            CachedAsyncImage(url: logo, transaction: Transaction(animation: .easeOut(duration: 0.25))) { phase in
                if case .success(let image) = phase {
                    image.resizable().scaledToFit()
                        .frame(width: height * ratio, height: height)
                        .padding(.top, 14)
                        .padding(.bottom, 20)
                } else {
                    nameText
                }
            }
        } else {
            nameText
        }
    }

    private var nameText: some View {
        Text(name)
            .font(Typo.displayLarge)
            .multilineTextAlignment(.center)
            .lineLimit(2)
            .padding(.horizontal, BrowseView.headerGutter)
            .padding(.top, 14)
            .padding(.bottom, 7)
    }
}

/// Shuffle and its partners beside Play: a light veil with a hairline edge
/// (CircleIconButton), dimmed rather than dropped when it can't be used.
struct LightCircleButton: View {
    let systemImage: String
    var size: CGFloat = 50
    var enabled = true
    let action: () -> Void

    var body: some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            action()
        } label: {
            Image(systemName: systemImage)
                .font(.system(size: size * 0.44 * 0.8, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: size, height: size)
                .background(.white.opacity(0.07), in: Circle())
                .overlay(Circle().strokeBorder(.white.opacity(0.10), lineWidth: 1))
                .contentShape(Circle())
        }
        .buttonStyle(PressScaleStyle())
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.38)
    }
}

/// The artist page's Play (PlayCircle): a filled circle with the triangle
/// punched out of it, so the page shows through, as Apple's does.
struct PunchedPlayButton: View {
    let size: CGFloat
    let fill: Color
    let action: () -> Void

    var body: some View {
        Button {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            action()
        } label: {
            Canvas { context, canvasSize in
                context.fill(Path(ellipseIn: CGRect(origin: .zero, size: canvasSize)), with: .color(fill))
                let box = min(canvasSize.width, canvasSize.height) * 0.56
                let unit = box / 24
                let origin = CGPoint(x: (canvasSize.width - box) / 2, y: (canvasSize.height - box) / 2)
                var triangle = Path()
                triangle.move(to: CGPoint(x: origin.x + 6.8 * unit, y: origin.y + 4.8 * unit))
                triangle.addLine(to: CGPoint(x: origin.x + 19.2 * unit, y: origin.y + 12 * unit))
                triangle.addLine(to: CGPoint(x: origin.x + 6.8 * unit, y: origin.y + 19.2 * unit))
                triangle.closeSubpath()
                context.blendMode = .destinationOut
                context.fill(triangle, with: .color(.black))
                context.stroke(triangle, with: .color(.black),
                               style: StrokeStyle(lineWidth: 2 * unit, lineCap: .round, lineJoin: .round))
            }
            .compositingGroup()
            .frame(width: size, height: size)
            .contentShape(Circle())
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityLabel("Lecture")
    }
}

/// An artist's songs, sideways four at a time and stopping at twenty, so they
/// don't bury the release shelves (the top songs pager in DetailScreen).
private struct ArtistTopSongs: View {
    let songs: [Song]
    let source: String
    let tint: Color
    @EnvironmentObject private var player: PlayerModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHeader(title: "Meilleures chansons", prominent: true)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(Array(stride(from: 0, to: songs.count, by: 4)), id: \.self) { start in
                        VStack(spacing: 0) {
                            ForEach(start..<min(start + 4, songs.count), id: \.self) { position in
                                row(songs[position], at: position)
                            }
                        }
                        .containerRelativeFrame(.horizontal) { width, _ in Theme.trackColumnWidth(width) }
                    }
                }
                .scrollTargetLayout()
            }
            .contentMargins(.horizontal, Theme.gutter, for: .scrollContent)
            .scrollTargetBehavior(.viewAligned)
        }
        .padding(.bottom, 8)
    }

    private func row(_ song: Song, at position: Int) -> some View {
        let isCurrent = player.current?.videoId == song.videoId
        return HStack(spacing: 12) {
            Artwork(url: song.thumbnailURL, cornerRadius: 7)
                .frame(width: VideoThumbnails.width(song.isVideo, height: 48), height: 48)
            VStack(alignment: .leading, spacing: 1) {
                Text(song.title)
                    .font(Typo.titleMedium)
                    .foregroundStyle(isCurrent ? tint : .white)
                    .lineLimit(1)
                Text(song.artist)
                    .font(Typo.bodyMedium)
                    .foregroundStyle(.white.opacity(0.6))
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            SongMenu(song: song)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .onTapGesture { player.play(songs, startAt: position, source: source) }
        .contextMenu { SongMenuItems(song: song) }
    }
}

/// A release's or an artist's blurb (AboutSection): two lines, then Plus to
/// read the rest.
private struct AboutBlurb: View {
    let title: String
    let text: String
    let tint: Color
    var subscribers: String? = nil
    var listeners: String? = nil
    var signature: ArtistSignature? = nil
    var signer = ""
    @State private var expanded = false
    @State private var signatureShown = false
    @State private var fullHeight: CGFloat = 0
    @State private var shownHeight: CGFloat = 0

    private var clipped: Bool { !expanded && fullHeight > shownHeight + 1 }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(Typo.titleMedium)
                .padding(.top, 2)
                .padding(.bottom, 6)
            if !text.isEmpty { blurb }
            if subscribers != nil || listeners != nil {
                // Only the number is kept, the label said again in the app's own words.
                VStack(alignment: .leading, spacing: 6) {
                    if let subscribers {
                        StatChip(systemImage: "person.fill", text: "\(Self.number(subscribers)) abonnés")
                    }
                    if let listeners {
                        StatChip(systemImage: "waveform", text: "\(Self.number(listeners)) auditeurs mensuels")
                    }
                }
                .padding(.top, text.isEmpty ? 4 : 12)
            }
            if let signature {
                SignatureImage(signature: signature, onShown: { signatureShown = true })
                    .frame(width: 56 * CGFloat(min(max(signature.aspect, 0.4), 6)), height: 56)
                    .padding(.top, 20)
                    .padding(.bottom, 6)
                if signatureShown { SignedBy(name: signer, alignment: .leading) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Theme.gutter + 6)
    }

    /// "1.2M subscribers" → "1.2M", "1,2 M d'abonnés" → "1,2 M": YouTube's
    /// own count with its unit, before its words.
    static func number(_ text: String) -> String {
        let units: Set<String> = ["k", "K", "M", "Md", "Mrd", "B", "G", "Mio", "Mio."]
        var kept: [Substring] = []
        for token in text.split(separator: " ") {
            if token.contains(where: \.isNumber) || (!kept.isEmpty && units.contains(String(token))) {
                kept.append(token)
            } else {
                break
            }
        }
        return kept.isEmpty ? text : kept.joined(separator: " ")
    }

    @ViewBuilder private var blurb: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(text)
                .font(Typo.bodyLarge.weight(.medium))
                .foregroundStyle(.white.opacity(0.62))
                .lineLimit(expanded ? nil : 2)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { shownHeight = $0 }
                .background(alignment: .top) {
                    // The whole text at the same width, to know whether Plus is needed.
                    Text(text)
                        .font(Typo.bodyLarge.weight(.medium))
                        .fixedSize(horizontal: false, vertical: true)
                        .hidden()
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { fullHeight = $0 }
                }
                .onTapGesture { if clipped || expanded { withAnimation(.easeInOut(duration: 0.25)) { expanded.toggle() } } }
            if clipped || expanded {
                Button(expanded ? "Moins" : "Plus") {
                    withAnimation(.easeInOut(duration: 0.25)) { expanded.toggle() }
                }
                .font(Typo.labelLarge)
                .foregroundStyle(tint)
                .buttonStyle(.plain)
                .padding(.vertical, 4)
            }
        }
    }
}

/// One of the artist's counts, on a frosted capsule (StatChip).
private struct StatChip: View {
    let systemImage: String
    let text: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: systemImage).font(.system(size: 12, weight: .semibold))
            Text(text).font(Typo.labelMedium)
        }
        .foregroundStyle(.white.opacity(0.62))
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .glassCapsule()
    }
}

/// The order a release's tracks are listed in (SongSort). A catalogue row
/// carries no added date, so its place in the running order stands in for one.
enum DetailSongSort: String, CaseIterable, Identifiable {
    case standard, titleAsc, titleDesc, addedOldest, addedNewest

    var id: String { rawValue }

    var label: String {
        switch self {
        case .standard: "Ordre par défaut"
        case .titleAsc: "Alphabétique (A à Z)"
        case .titleDesc: "Alphabétique (Z à A)"
        case .addedOldest: "Date d'ajout (plus anciens)"
        case .addedNewest: "Date d'ajout (plus récent d'abord)"
        }
    }

    func apply(_ rows: [(offset: Int, element: Song)]) -> [(offset: Int, element: Song)] {
        switch self {
        case .standard, .addedOldest: rows
        case .addedNewest: Array(rows.reversed())
        case .titleAsc: rows.sorted { $0.element.title.localizedCaseInsensitiveCompare($1.element.title) == .orderedAscending }
        case .titleDesc: rows.sorted { $0.element.title.localizedCaseInsensitiveCompare($1.element.title) == .orderedDescending }
        }
    }

    /// Title, artist or album containing the query, ignoring case (matchesSearch).
    static func matching(_ rows: [(offset: Int, element: Song)], _ query: String) -> [(offset: Int, element: Song)] {
        let query = query.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return rows }
        return rows.filter { row in
            let song = row.element
            return song.title.localizedCaseInsensitiveContains(query)
                || song.artist.localizedCaseInsensitiveContains(query)
                || song.album?.localizedCaseInsensitiveContains(query) == true
        }
    }
}

/// A suggested track (SuggestedSongRow): a song row with a tinted "+" that adds it to the playlist.
private struct SuggestedSongRow: View {
    let song: Song
    let tint: Color
    let onAdd: () -> Void
    @EnvironmentObject private var player: PlayerModel

    var body: some View {
        let isCurrent = player.current?.videoId == song.videoId
        HStack(spacing: 0) {
            Artwork(url: song.thumbnailURL, cornerRadius: 8)
                .frame(width: VideoThumbnails.width(song.isVideo, height: 52), height: 52)
                .thumbnailBorder(cornerRadius: 8)
            Spacer().frame(width: 14)
            VStack(alignment: .leading, spacing: 2) {
                SongTitle(song: song, color: isCurrent ? tint : .white)
                Text(song.artist)
                    .font(Typo.bodyMedium)
                    .foregroundStyle(.white.opacity(0.6))
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Button(action: onAdd) {
                Image(systemName: "plus")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 36, height: 36)
                    .background(tint.opacity(0.16), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Ajouter à la playlist")
        }
        .padding(.horizontal, Theme.gutter)
        .padding(.vertical, 4)
    }
}
