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
    @ObservedObject private var canvasSettings = CanvasSettings.shared
    @Environment(\.dismiss) private var dismissPage
    /// Apple Music's photo, title logo and clip for an artist, once proved to be them.
    @State private var appleArt: AppleArtistArt?
    /// An album's animated cover, or an artist's clip.
    @State private var canvas: CanvasArtwork?
    @State private var viewport = CGSize(width: 390, height: 844)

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
                    // A release's blurb sits above its tracks; an artist's closes the page.
                    if isAlbum, let about = page.about, !about.isEmpty {
                        AboutBlurb(title: "À propos de l'album", text: about, tint: palette.accent)
                            .padding(.bottom, 12)
                    }
                    songs(page)
                    ForEach(page.shelves) { ShelfSection(shelf: $0) }
                    if isArtist, let about = page.about, !about.isEmpty {
                        AboutBlurb(title: "À propos de l'artiste", text: about, tint: palette.accent)
                            .padding(.top, 28)
                    }
                }
                .padding(.bottom, 24)
            }
        }
        // The artist photo runs up under the bar; a release's sleeve is framed below it.
        .ignoresSafeArea(edges: isArtist ? .top : [])
        .onGeometryChange(for: CGSize.self) { $0.size } action: { viewport = $0 }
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

    /// Album and playlist (ReleaseHeader): the framed sleeve, its clip inside
    /// the frame, the title, the credit (tap for the artist), the meta line,
    /// then Shuffle · Play · Add to library.
    private func releaseHeader(_ page: BrowsePage) -> some View {
        let sleeve = max(min(viewport.width * 0.76, viewport.height * 0.5), 120)
        let artist = page.songs.first
        return VStack(spacing: 0) {
            ZStack {
                palette.base.opacity(0.6)
                AsyncImage(url: page.thumbnailURL.map(largeArtwork), transaction: Transaction(animation: .easeOut(duration: 0.25))) { phase in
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
                        .font(.system(size: 19, weight: .regular))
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
                ZStack(alignment: .bottom) {
                    Color.clear.frame(height: max(artHeight + 44 - 64, 0))
                    ArtistTitle(name: page.title, logo: appleArt?.logoURL, aspect: appleArt?.logoAspect ?? 1,
                                width: width, artHeight: artHeight)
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

    // MARK: Songs

    @ViewBuilder private func songs(_ page: BrowsePage) -> some View {
        if !page.songs.isEmpty {
            if isArtist {
                ArtistTopSongs(songs: Array(page.songs.prefix(20)), source: page.title, tint: palette.accent)
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(Array(page.songs.enumerated()), id: \.offset) { offset, song in
                        SongRow(song: song, showArtwork: !isAlbum, number: offset + 1,
                                playlistId: page.isEditable ? route.browseId : nil, rowBackground: palette.base) {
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
        ZStack {
            wash.opacity(0.6)
            photo
            if let canvas {
                FadingCanvas(canvas: canvas)
            } else {
                // The picture loses its detail before its colour. Not under a
                // clip: a still blurred over a moving foot would freeze it.
                photo
                    .blur(radius: 48, opaque: true)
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
        .clipped()
    }

    private var photo: some View {
        AsyncImage(url: url, transaction: Transaction(animation: .easeOut(duration: 0.3))) { phase in
            if case .success(let image) = phase { image.resizable().scaledToFill() } else { Color.clear }
        }
    }
}

/// Apple's title logo, capped at 82 % of the width and 30 % of the photo's
/// height; the name stands in until it has drawn, or if it never does.
private struct ArtistTitle: View {
    let name: String
    let logo: URL?
    let aspect: Double
    let width: CGFloat
    let artHeight: CGFloat

    var body: some View {
        if let logo {
            let ratio = CGFloat(min(max(aspect, 0.4), 6))
            let height = min(width * 0.82 / ratio, artHeight * 0.30)
            AsyncImage(url: logo, transaction: Transaction(animation: .easeOut(duration: 0.25))) { phase in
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
            Text("Meilleures chansons")
                .font(Typo.headlineMedium)
                .padding(.horizontal, Theme.gutter)
                .padding(.top, 10)
                .padding(.bottom, 8)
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
                .frame(width: song.isVideo ? 48 * 16 / 9 : 48, height: 48)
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
    @State private var expanded = false
    @State private var fullHeight: CGFloat = 0
    @State private var shownHeight: CGFloat = 0

    private var clipped: Bool { !expanded && fullHeight > shownHeight + 1 }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(Typo.titleMedium)
                .padding(.top, 2)
                .padding(.bottom, 6)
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
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Theme.gutter + 6)
    }
}
