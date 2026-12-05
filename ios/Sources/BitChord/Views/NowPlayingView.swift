import AVKit
import MediaPlayer
import UIKit
import SwiftUI

/// The full player (NowPlayingScreen.kt, PlayerControls.kt): the artwork full
/// bleed at the top dissolving into its own colours, glass discs for ☆ and ⋯,
/// a thin scrubber, large transport glyphs, volume, and the lyrics · shuffle /
/// repeat / ∞ · queue row.
struct NowPlayingView: View {
    @ObservedObject private var account = AccountStore.shared
    @State private var titleCrawls = false
    /// Where the title row ends on the page: the edge-to-edge sleeve runs down to it.
    @State private var titleBottom: CGFloat = 0
    @AppStorage(AppPrefs.hideSongStatus) private var hideSongStatus = false
    @AppStorage(AppPrefs.hideVolumeBar) private var hideVolumeBar = false
    @AppStorage(AppPrefs.showTotalDuration) private var showTotalDuration = false
    @AppStorage(AppPrefs.showNerdStats) private var showNerdStats = false
    @AppStorage(AppPrefs.squareVideoThumbnails) private var squareVideo = false
    @State private var videoFullscreen = false
    @AppStorage(AppPrefs.showListenTogetherButton) private var showPartyButton = false
    @ObservedObject private var party = ListenTogether.shared
    @State private var partyPage = false
    @AppStorage(AppPrefs.fullBleedArtwork) private var fullBleed = true
    @AppStorage(AppPrefs.playerTheme) private var playerTheme = "default"
    @AppStorage(AppPrefs.reduceAnimation) private var reduceAnimation = false
    @State private var partyMembers = false
    @State private var lyricsOffsetOpen = false
    /// The landscape lyrics' two buttons, up for a moment after a tap.
    @State private var stageChrome = false
    @State private var stageTick = 0
    /// The half player under the portrait lyrics, away after a few seconds of reading.
    @State private var lyricsControlsOpen = true
    /// Presses of back and next, each one a pass of the skip glyph's conveyor.
    @State private var backTaps = 0
    @State private var nextTaps = 0
    /// How far a sideways swipe over the sleeve has gone; it springs back on release.
    @GestureState(resetTransaction: Transaction(animation: .spring(duration: 0.35)))
    private var swipe: CGFloat = 0
    @State private var scrubbing = false

    /// A music video shows its picture in the sleeve's place (showsMusicVideo).
    /// A music video shows its picture, unless "Version musicale seule" plays it as audio.
    private var videoMode: Bool { player.current.map { player.showsPicture($0) } ?? false }
    enum Panel { case artwork, lyrics, queue }

    @EnvironmentObject private var player: PlayerModel
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.dismiss) private var dismiss
    /// Written while the page is pulled down, never watched here (PlayerCover moves it).
    private let pull = PlayerPull.shared
    @State private var panel: Panel = .artwork
    @State private var palette = ArtPalette.fallback
    @ObservedObject private var navigator = Navigator.shared
    @ObservedObject private var canvasSettings = CanvasSettings.shared
    /// The playing track's looping clip, if it has one (rememberCanvasArtwork).
    @State private var canvas: CanvasArtwork?
    @State private var clipAspect: CGFloat = 0
    @State private var clipRendered = false

    /// The clip stands in for the still only once a frame of it is on screen.
    private var clipShown: Bool { canvas != nil && clipRendered && clipAspect > 0 }

    var body: some View {
        GeometryReader { geo in
            // Wider than tall: the two columns, or the lyrics alone (LandscapePlayer).
            if geo.size.width > geo.size.height {
                landscape(geo)
            } else {
                portrait(geo)
            }
        }
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .environment(\.inPlayer, true)
        .overlay { NoticeOverlay() }
        .fullScreenCover(isPresented: $videoFullscreen) {
            if let song = player.current { MusicVideoFullscreen(videoId: song.videoId, clock: player.clock) }
        }
        .onChange(of: videoMode) { _, video in if !video { videoFullscreen = false } }
        // Present on arrival, out of the way once the words are being read
        // (LYRICS_CONTROLS_IDLE_MS); never while a finger is on the scrubber.
        .task(id: LyricsIdle(panel: panel, open: lyricsControlsOpen, scrubbing: scrubbing)) {
            guard panel == .lyrics, lyricsControlsOpen, !scrubbing else { return }
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            setLyricsControls(false)
        }
        .sheet(isPresented: $partyPage) {
            NavigationStack { ListenTogetherView() }
                .environmentObject(account)
                .environment(\.colorScheme, .dark)
        }
        .sheet(isPresented: $lyricsOffsetOpen) { LyricsOffsetSheet() }
        .sheet(isPresented: $partyMembers) {
            ListenTogetherMembersSheet()
                .environmentObject(account)
                .presentationDetents([.medium, .large])
                .environment(\.colorScheme, .dark)
        }
        .sheet(item: Binding(
            get: { navigator.playlistTarget.flatMap { $0.fromPlayer ? $0 : nil } },
            set: { navigator.playlistTarget = $0 }
        )) { PlaylistPickerSheet(target: $0).environment(\.colorScheme, .dark) }
        .sheet(item: Binding(
            get: { navigator.songInfo.flatMap { $0.fromPlayer ? $0 : nil } },
            set: { navigator.songInfo = $0 }
        )) { SongSheet(target: $0).environment(\.colorScheme, .dark) }
        .task(id: player.current?.videoId) {
            if let image = player.artworkImage { palette = ArtPalette.from(image) }
        }
        .task(id: CanvasLookup(videoId: player.current?.videoId, album: player.current?.album, allowed: canvasSettings.allowedNow)) {
            await lookUpCanvas()
        }
        .onChange(of: canvas?.url) {
            clipAspect = 0
            clipRendered = false
        }
        .onChange(of: player.artworkImage) { _, image in
            guard let image else { return }
            withAnimation(.easeInOut(duration: 0.6)) { palette = ArtPalette.from(image) }
        }
    }

    // MARK: Portrait

    @ViewBuilder private func portrait(_ geo: GeometryProxy) -> some View {
        let width = geo.size.width
        // The page runs under the status bar now (PlayerCover): what is not
        // edge to edge starts below it.
        let top = geo.safeAreaInsets.top
        // Edge to edge, the sleeve reaches down to the title (IMG_0438): taller
        // than it is wide, it is cropped at the sides and fades out on the title.
        let heroHeight = max(width, titleBottom + top)
        ZStack(alignment: .top) {
            PlayerBackdrop(image: player.artworkImage, palette: palette, theme: playerTheme, still: reduceAnimation)

            // The sleeve, edge to edge, fading out into the page; its clip
            // over it, as tall as the clip is, the dissolve kept to the
            // banner's own height.
            ZStack(alignment: .top) {
                Group {
                    if fullBleed {
                        HeroArtwork(url: player.current?.thumbnailURL.map(largeArtwork), image: player.artworkImage)
                            .frame(width: width, height: heroHeight)
                            .animation(.easeInOut(duration: 0.3), value: heroHeight)
                    } else {
                        // "Pochette plein écran" off: the sleeve as a square, inset.
                        HeroArtwork(url: player.current?.thumbnailURL.map(largeArtwork), image: player.artworkImage, fades: false)
                            .frame(width: width - 48, height: width - 48)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .shadow(color: .black.opacity(0.35), radius: 18, y: 10)
                            .scaleEffect(sleeveScale)
                            .animation(Self.sleeveSpring, value: player.isPlaying)
                            .offset(x: swipe * Self.swipeFollow)
                            .padding(.top, 40 + top)
                            .frame(width: width, height: width + top, alignment: .top)
                    }
                }
                .opacity(clipShown || videoMode ? 0 : 1)
                if let canvas {
                    let height = width / (clipAspect > 0 ? clipAspect : 1)
                    CanvasVideo(
                        canvas: canvas,
                        playing: player.isPlaying && panel == .artwork,
                        onAspect: { if abs(clipAspect - $0) > 0.001 { clipAspect = $0 } },
                        onRendered: { if clipRendered != $0 { clipRendered = $0 } }
                    )
                    .id(canvas.url)
                    // Turned away and back, the new one shows only once it has a frame.
                    .onDisappear { clipRendered = false }
                    .frame(width: width, height: height)
                    .mask(BottomFadeMask(fraction: min(width * Self.heroFade / height, 1)))
                    .opacity(clipShown ? 1 : 0)
                }
            }
            .frame(width: width, alignment: .top)
            .overlay {
                // Across the player's width, the same gutters as everything
                // under it, centred where the sleeve's square sits.
                if videoMode, panel == .artwork, let song = player.current {
                    MusicVideoCard(videoId: song.videoId, clock: player.clock, square: squareVideo) {
                        videoFullscreen = true
                    }
                    .padding(.horizontal, squareVideo ? 48 : 24)
                    .padding(.top, 40 + top)
                    .frame(width: width, height: width + top)
                }
            }
            .opacity(panel == .artwork ? 1 : 0)
            .scaleEffect(panel == .artwork ? 1 : 1.08, anchor: .top)
            .animation(.easeInOut(duration: 0.35), value: panel)
            .animation(.easeInOut(duration: 0.4), value: clipShown)
            .ignoresSafeArea(edges: .top)

            // A clip tall enough to run on under the controls stays visible
            // through them; the scrim keeps the text readable (PortraitClipScrim).
            if clipShown && clipAspect < 0.7 {
                LinearGradient(stops: [
                    .init(color: .clear, location: 0),
                    .init(color: .clear, location: 0.4),
                    .init(color: .black.opacity(0.7), location: 1),
                ], startPoint: .top, endPoint: .bottom)
                .opacity(panel == .artwork ? 1 : 0)
                .animation(.easeInOut(duration: 0.35), value: panel)
                .allowsHitTesting(false)
                .ignoresSafeArea()
            }

            VStack(spacing: 0) {
                header
                Group {
                    switch panel {
                    case .artwork:
                        VStack(spacing: 0) {
                            Spacer(minLength: 0)
                            if showNerdStats, let stats = player.nerdStats {
                                // SleeveNerdStats: the measured stream at the sleeve's foot.
                                Text(stats)
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(.white.opacity(0.65))
                                    .shadow(color: .black.opacity(0.55), radius: 2, y: 1)
                                    .lineLimit(1)
                                    .padding(.horizontal, 24)
                                    .padding(.bottom, 8)
                            }
                            if let song = player.current {
                                BestPartPill(song: song).padding(.bottom, 8)
                            }
                        }
                        // The sleeve's whole height takes the swipe; a video keeps its own buttons.
                        .swipeArea(!videoMode, skipSwipe)
                    // One column each: a Group hands its frame to every child,
                    // which floated the title halfway down on its own (IMG_0434).
                    case .lyrics:
                        VStack(spacing: 0) {
                            compactTitle.padding(.horizontal, 24).padding(.top, 6)
                            LyricsPanel(controls: LyricsControls(
                                open: lyricsControlsOpen,
                                reveal: { setLyricsControls(true) },
                                hide: { setLyricsControls(false) }
                            ))
                            .padding(.horizontal, 24)
                        }
                    case .queue:
                        VStack(spacing: 0) {
                            compactTitle.padding(.horizontal, 24).padding(.top, 6)
                            QueuePanel()
                        }
                    }
                }
                .frame(maxHeight: .infinity)
                if panel != .lyrics || lyricsControlsOpen {
                    controls
                        .padding(.horizontal, 24)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .padding(.bottom, max(geo.safeAreaInsets.bottom, 12))
        }
        .contentShape(Rectangle())
        // Pulled down anywhere on the page, it closes (PlayerCover): alongside
        // every other touch, so buttons still press and the sliders, dragged
        // sideways, are left alone. Not over the lyrics and the queue, whose
        // lists scroll the same way; their title above still pulls.
        .simultaneousGesture(pullDown, including: panel == .artwork ? .all : .subviews)
        .coordinateSpace(name: Self.portraitSpace)
    }

    private static let portraitSpace = "nowPlaying.portrait"

    // MARK: Landscape

    private static let landscapeGutter: CGFloat = 20
    /// The strip along the top that holds the handle (LANDSCAPE_HANDLE_STRIP).
    private static let handleStrip: CGFloat = 24

    /// The lyrics up, nothing but the lyrics, large; otherwise two columns,
    /// the sleeve and its row on the left, the credits and the transport or
    /// the queue on the right (LandscapePlayer).
    @ViewBuilder private func landscape(_ geo: GeometryProxy) -> some View {
        ZStack {
            PlayerBackdrop(image: player.artworkImage, palette: palette, theme: playerTheme, still: reduceAnimation)
            if panel == .lyrics {
                lyricsStage(geo).transition(.opacity)
            } else {
                landscapeColumns(geo).transition(.opacity)
            }
        }
    }

    private func landscapeColumns(_ geo: GeometryProxy) -> some View {
        let gutter = Self.landscapeGutter
        let width = min(geo.size.width, 1100)
        let column = max((width - gutter * 3) / 2, 0)
        let bottom: CGFloat = 12
        let room = geo.size.height - Self.handleStrip - bottom
        let side = max(min(column, room - Self.bottomAction - 14), 120)
        let compact = geo.size.height < 330
        return VStack(spacing: 0) {
            landscapeHandle
            HStack(alignment: .center, spacing: gutter) {
                VStack(spacing: 14) {
                    landscapeSleeve(side: side)
                    actionRow.frame(width: side)
                }
                .frame(width: column)
                Group {
                    if panel == .queue {
                        VStack(spacing: 0) {
                            compactTitle.padding(.top, 6)
                            QueuePanel()
                        }
                    } else {
                        landscapeMain(compact: compact)
                    }
                }
                .frame(width: column)
                .frame(maxHeight: .infinity)
            }
            .frame(maxHeight: .infinity)
            .padding(.horizontal, gutter)
            .padding(.bottom, bottom)
        }
        .frame(width: width)
        .frame(maxWidth: .infinity)
    }

    private var landscapeHandle: some View {
        Capsule()
            .fill(.white.opacity(0.45))
            .frame(width: 38, height: 5)
            .frame(maxWidth: .infinity)
            .frame(height: Self.handleStrip)
            .contentShape(Rectangle())
            .onTapGesture { pull.close { dismiss() } }
            .gesture(pullDown)
    }

    /// The sleeve as a square, or the music video in its place.
    @ViewBuilder private func landscapeSleeve(side: CGFloat) -> some View {
        if videoMode, let song = player.current {
            MusicVideoCard(videoId: song.videoId, clock: player.clock, square: squareVideo) {
                videoFullscreen = true
            }
            .frame(width: side, height: side)
        } else {
            HeroArtwork(url: player.current?.thumbnailURL.map(largeArtwork), image: player.artworkImage, fades: false)
                .frame(width: side, height: side)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .shadow(color: .black.opacity(0.35), radius: 18, y: 10)
                .scaleEffect(sleeveScale)
                .animation(Self.sleeveSpring, value: player.isPlaying)
                .offset(x: swipe * Self.swipeFollow)
                // Here only the sleeve skips: the right column is all sliders.
                .contentShape(Rectangle())
                .gesture(skipSwipe)
        }
    }

    // MARK: Swipe to skip

    /// The swipe that changes the song (SWIPE_THRESHOLD).
    private static let swipeThreshold: CGFloat = 72
    /// The sleeve follows the finger this much: a hint, not a drag to position.
    private static let swipeFollow: CGFloat = 0.35

    /// Apple Music's touch: the sleeve shrinks back while paused (artScale).
    private var sleeveScale: CGFloat { player.isPlaying ? 1 : 0.86 }
    private static let sleeveSpring = Animation.spring(response: 0.44, dampingFraction: 0.75)

    /// Sideways over the sleeve: left for the next song, right for the one before.
    /// Downwards it pulls the page to close it instead (PlayerCover).
    private var skipSwipe: some Gesture {
        // Global: the page moves under the finger while it is pulled.
        DragGesture(minimumDistance: 20, coordinateSpace: .global)
            .updating($swipe) { drag, state, _ in
                if abs(drag.translation.width) > abs(drag.translation.height) { state = drag.translation.width }
            }
            .onChanged { pull.track($0) }
            .onEnded { drag in
                if pull.release(drag, close: { dismiss() }) { return }
                let total = drag.translation.width
                guard abs(total) > abs(drag.translation.height) else { return }
                if party.controlsLocked {
                    if abs(total) >= Self.swipeThreshold { Navigator.shared.show("Seul l'hôte peut contrôler la musique") }
                    return
                }
                if total <= -Self.swipeThreshold {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    player.next()
                } else if total >= Self.swipeThreshold {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    player.previous()
                }
            }
    }

    /// The page pulled down anywhere but on the sliders and the scrolling
    /// lyrics and queue: let go far enough and it closes.
    private var pullDown: some Gesture {
        DragGesture(minimumDistance: 10, coordinateSpace: .global)
            .onChanged { if !scrubbing { pull.track($0) } }
            .onEnded { pull.release($0, close: { dismiss() }) }
    }

    /// The credits, the line being sung, the scrubber, the transport and the
    /// volume; on a short screen only what plays the song.
    private func landscapeMain(compact: Bool) -> some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            if let from = player.playingFrom, !hideSongStatus, !compact {
                Text("Lecture depuis \(from)")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.7))
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.bottom, 8)
            }
            titleRow.padding(.bottom, 10)
            if !compact { lyricPreview.padding(.bottom, 8) }
            Scrubber(duration: player.duration, label: qualityLabel,
                     showsTotal: showTotalDuration) { player.seek(to: $0) }
            transport.padding(.vertical, compact ? 0 : 6)
            if !hideVolumeBar && !compact {
                VolumeSlider().frame(height: 32)
            }
            Spacer(minLength: 0)
        }
    }

    /// Only the lyrics, large, scrolling with the song. A tap brings up a way
    /// back and play/pause for a moment; the screen stays awake meanwhile.
    private func lyricsStage(_ geo: GeometryProxy) -> some View {
        let stage = LyricsStage(size: LyricsStage.size(forHeight: geo.size.height), height: geo.size.height) {
            tapStage()
        }
        return ZStack(alignment: .top) {
            Color.black.opacity(0.25).ignoresSafeArea()
            LyricsPanel(stage: stage)
                .frame(maxWidth: 1000)
                .padding(.horizontal, 32)
                .frame(maxWidth: .infinity)
            if stageChrome {
                HStack(spacing: 0) {
                    GlassCircleButton(systemImage: "chevron.down", size: 42, glyph: 17) { toggle(.lyrics) }
                        .accessibilityLabel("Quitter les paroles")
                    Spacer(minLength: 0)
                    GlassCircleButton(systemImage: player.isPlaying ? "pause.fill" : "play.fill", size: 42, glyph: 17) {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        player.togglePlay()
                        stageTick += 1
                    }
                    .accessibilityLabel(player.isPlaying ? "Pause" : "Lecture")
                }
                .padding(.horizontal, 20)
                .padding(.top, 10)
                .transition(.opacity)
            }
        }
        // Anywhere the lines and buttons leave free.
        .contentShape(Rectangle())
        .onTapGesture { tapStage() }
        .persistentSystemOverlays(.hidden)
        .task(id: stageTick) {
            guard stageChrome else { return }
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.3)) { stageChrome = false }
        }
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            stageChrome = false
        }
    }

    private func tapStage() {
        withAnimation(.easeInOut(duration: 0.2)) { stageChrome.toggle() }
        if stageChrome { stageTick += 1 }
    }

    // MARK: Animated cover

    /// Share of the banner's height given over to its dissolve (HERO_FADE_FRACTION).
    static let heroFade: CGFloat = 0.42

    private struct CanvasLookup: Equatable {
        var videoId: String?
        var album: String?
        var allowed: Bool
    }

    /// Whatever is settled for the track paints at once; a clip found for the
    /// last cut of the same song is carried while it still answers to it.
    /// Without an album the search waits a moment for one, since that is the
    /// field the catalogues match on, then goes out anyway. An empty answer
    /// never pulls a playing clip out from under itself.
    private func lookUpCanvas() async {
        guard let song = player.current, canvasSettings.allowedNow, !song.isVideo else {
            canvas = nil
            return
        }
        let phone = UIDevice.current.userInterfaceIdiom == .phone
        if let known = await CanvasRepository.shared.cached(song) {
            canvas = known.nowPlayingRendition(fullWindow: phone)
        } else if let carried = canvas, !carried.matches(title: song.title, artist: song.artist, album: song.album) {
            canvas = nil
        }
        if canvas == nil && song.album == nil {
            try? await Task.sleep(for: .milliseconds(700))
        }
        guard !Task.isCancelled else { return }
        let found = await CanvasRepository.shared.canvas(for: song)
        guard !Task.isCancelled, player.current?.videoId == song.videoId else { return }
        if let found { canvas = found.nowPlayingRendition(fullWindow: phone) }
    }

    // MARK: Header

    private var header: some View {
        VStack(spacing: 8) {
            Capsule()
                .fill(.white.opacity(0.45))
                .frame(width: 38, height: 5)
                .padding(.top, 8)
            if let from = player.playingFrom, panel == .artwork, !hideSongStatus {
                Text("Lecture depuis \(from)")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.85))
                    .lineLimit(1)
                    .padding(.horizontal, 40)
                    .shadow(color: .black.opacity(0.35), radius: 6)
            }
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .onTapGesture { pull.close { dismiss() } }
        .gesture(pullDown)
    }

    // MARK: Controls

    private var controls: some View {
        VStack(spacing: 0) {
            if panel == .artwork {
                titleRow
                    .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(Self.portraitSpace)).maxY } action: {
                        if abs(titleBottom - $0) > 1 { titleBottom = $0 }
                    }
                    .padding(.bottom, 10)
                lyricPreview.padding(.bottom, 8)
            }
            Scrubber(duration: player.duration, label: qualityLabel,
                     showsTotal: showTotalDuration, onSeek: { player.seek(to: $0) },
                     onScrubbing: { scrubbing = $0 })
            transport.padding(.vertical, 8)
            if !hideVolumeBar {
                VolumeSlider().frame(height: 32).padding(.bottom, 14)
            } else {
                Color.clear.frame(height: 10)
            }
            actionRow
        }
    }

    private var titleRow: some View {
        HStack(alignment: .center, spacing: 10) {
            if let song = player.current {
                // A new song's lines fade in over the last one's, in place.
                ZStack(alignment: .leading) {
                VStack(alignment: .leading, spacing: 1) {
                    // Only the tracks YouTube hands a browse id for lead anywhere.
                    HStack(spacing: 6) {
                        if song.isExplicit { ExplicitBadge(color: .white.opacity(0.55)) }
                        MarqueeText(text: song.title, font: .system(size: 20, weight: .semibold), tracking: -0.3,
                                    color: .white, enabled: panel == .artwork) { titleCrawls = $0 }
                    }
                    // The album, every time: looked for when the track came without it.
                    .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .onTapGesture { Navigator.shared.openAlbum(of: song) }
                    .accessibilityAddTraits(.isLink)
                    // Several linked artists: each name opens its own page (ArtistCreditsMarquee).
                    let credits = ArtistCredits.credits(song)
                    let several = credits.filter { $0.browseId != nil }.count > 1
                    MarqueeText(text: song.artist, font: .system(size: 20, weight: .medium), tracking: -0.3,
                                color: .white.opacity(0.55), enabled: panel == .artwork,
                                startDelay: titleCrawls ? MarqueeText.artistStagger : 0,
                                segments: several ? ArtistCredits.segments(song.artist, credits) : nil,
                                onCredit: { credit in Navigator.shared.openArtist(credit.name, id: credit.browseId) })
                        // One artist (or none linked): the lead's page, found by name if need be.
                        .modifier(OpensArtist(enabled: !several, name: credits.first?.name ?? song.artist,
                                              id: credits.first?.browseId ?? song.artistId))
                }
                .id(song.videoId)
                .transition(.opacity.animation(.easeInOut(duration: 0.3)))
                }
                Spacer(minLength: 0)
                // Guests get no star: there is no account to record it against.
                if account.isSignedIn {
                    let liked = library.isLiked(song)
                    GlassCircleButton(systemImage: liked ? "star.fill" : "star", size: 34, glyph: 16, active: liked, bounces: true) {
                        library.toggleLike(song)
                    }
                    .accessibilityLabel(liked ? "Retirer des titres aimés" : "Ajouter aux titres aimés")
                }
                Menu {
                    SongMenuItems(song: song)
                    // The player's own: about the track playing right now.
                    Section {
                        Button { lyricsOffsetOpen = true } label: {
                            Label("Décalage des paroles", systemImage: "slider.horizontal.3")
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 16, weight: .bold))
                        .frame(width: 34, height: 34)
                        .contentShape(Circle())
                }
                .glass(Circle(), interactive: true)
                .accessibilityLabel("Plus d'options")
            }
        }
    }

    /// The line being sung, under the title, lit as it is sung; tapping it opens the lyrics.
    @ViewBuilder private var lyricPreview: some View {
        if player.lyricsState == .loaded, LyricsSettings.shared.showPreview,
           player.lyrics.contains(where: { $0.timeMs > 0 }) {
            Button {
            lyricsControlsOpen = true
            withAnimation(.spring(duration: 0.4)) { panel = .lyrics }
        } label: {
                HStack(spacing: 6) {
                    LyricStrip()
                    Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)).opacity(0.7)
                    Spacer(minLength: 0)
                }
            }
            .buttonStyle(.plain)
        } else {
            Color.clear.frame(height: 4)
        }
    }

    private var compactTitle: some View {
        HStack(spacing: 12) {
            Artwork(url: player.current?.thumbnailURL, cornerRadius: 8).frame(width: 52, height: 52)
                // The sleeve takes the page back to itself, out of the lyrics or the queue.
                .contentShape(Rectangle())
                .onTapGesture { withAnimation(.spring(duration: 0.4)) { panel = .artwork } }
                .accessibilityAddTraits(.isButton)
                .accessibilityLabel("Revenir à la pochette")
            VStack(alignment: .leading, spacing: 1) {
                Text(player.current?.title ?? "").font(.system(size: 17, weight: .semibold)).lineLimit(1)
                Text(player.current?.artist ?? "").font(.system(size: 15)).foregroundStyle(.white.opacity(0.62)).lineLimit(1)
            }
            Spacer(minLength: 0)
            if let song = player.current {
                let liked = library.isLiked(song)
                GlassCircleButton(systemImage: liked ? "star.fill" : "star", active: liked, bounces: true) { library.toggleLike(song) }
                    .accessibilityLabel(liked ? "Retirer des titres aimés" : "Ajouter aux titres aimés")
            }
        }
        .padding(.bottom, 8)
        .contentShape(Rectangle())
        .gesture(pullDown)
    }

    /// "Lossless" on Android; here the codec and the source actually playing.
    private var qualityLabel: String? {
        guard let label = player.streamLabel else { return nil }
        return label.replacingOccurrences(of: #" · itag \d+"#, with: "", options: .regularExpression)
    }

    /// Back, play/pause, next (TransportRow): each centred in a third of the
    /// row, so the outer margins take half a gap; the skip glyphs drawn a
    /// little flatter than they are wide.
    private var transport: some View {
        HStack(spacing: 0) {
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                backTaps += 1
                player.previous()
            } label: {
                SkipGlyph(previous: true, trigger: backTaps, still: reduceAnimation)
                    .frame(width: 60, height: 60).contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle())
            // Faded and inert while the host holds the controls, so the row keeps its shape.
            .opacity(party.controlsLocked ? 0.3 : 1)
            .disabled(party.controlsLocked)
            .frame(maxWidth: .infinity)
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                player.togglePlay()
            } label: {
                ZStack {
                    if player.isLoading {
                        ProgressView().controlSize(.large).tint(.white)
                    } else {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 58))
                            .contentTransition(.symbolEffect(.replace))
                    }
                }
                .frame(width: 92, height: 92)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle())
            .frame(maxWidth: .infinity)
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                nextTaps += 1
                player.next()
            } label: {
                SkipGlyph(previous: false, trigger: nextTaps, still: reduceAnimation)
                    .frame(width: 60, height: 60).contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle())
            .opacity(party.controlsLocked ? 0.3 : 1)
            .disabled(party.controlsLocked)
            .frame(maxWidth: .infinity)
        }
        .frame(height: 92)
    }

    /// Lyrics, the capsule, the queue (PlayerActionRow): the output glyph
    /// alone in the middle, the three playback modes in a capsule while the
    /// queue is up, the two glyphs drawing in beside the lone one.
    private var actionRow: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let edgeInset = max((width - Self.bottomAction * 2 - Self.pillWidth(3)) / 4, 0)
            let compactInset = max((width - Self.bottomAction * 2 - Self.pillWidth(2)) / 4, 0)
            let closeIn = panel == .queue ? 0 : compactInset - edgeInset
            ZStack {
                HStack(spacing: 0) {
                    BottomGlyph(systemImage: "quote.bubble", highlighted: panel == .lyrics) { toggle(.lyrics) }
                        .accessibilityLabel(panel == .lyrics ? "Masquer les paroles" : "Paroles")
                        .offset(x: closeIn)
                    Spacer(minLength: 0)
                    BottomGlyph(systemImage: "list.bullet", highlighted: panel == .queue) { toggle(.queue) }
                        .accessibilityLabel(panel == .queue ? "Masquer la file d'attente" : "File d'attente")
                        .offset(x: -closeIn)
                }
                .padding(.horizontal, edgeInset)
                Group {
                    if panel == .queue {
                        HStack(spacing: 0) {
                            PillSegment(systemImage: "shuffle", highlighted: player.shuffleEnabled) { player.toggleShuffle() }
                                .accessibilityLabel("Aléatoire")
                                .accessibilityValue(player.shuffleEnabled ? "activé" : "désactivé")
                            pillDivider
                            PillSegment(systemImage: player.repeatMode == .one ? nil : "repeat", label: player.repeatMode == .one ? "1" : nil,
                                        highlighted: player.repeatMode != .off) { player.cycleRepeat() }
                                .accessibilityLabel("Répéter")
                                .accessibilityValue(player.repeatMode == .off ? "non" : player.repeatMode == .one ? "ce titre" : "tout")
                            pillDivider
                            PillSegment(systemImage: "infinity", highlighted: player.autoplay) { player.autoplay.toggle() }
                                .accessibilityLabel("Lecture automatique")
                                .accessibilityValue(player.autoplay ? "activée" : "désactivée")
                        }
                        .frame(height: Self.bottomAction)
                        .background(.white.opacity(0.12), in: Capsule())
                        .clipShape(Capsule())
                        .transition(.opacity.animation(.easeOut(duration: 0.18).delay(0.14)))
                    } else if showPartyButton || party.inParty {
                        // Output and Listen Together in one capsule (OutputPartyPill).
                        HStack(spacing: 0) {
                            AirPlayButton()
                                .frame(width: Self.pillSegment, height: Self.bottomAction)
                            pillDivider
                            PillSegment(systemImage: "person.fill",
                                        trailing: party.inParty ? "\(party.members.count)" : nil,
                                        highlighted: party.inParty) {
                                if party.inParty { partyMembers = true } else { partyPage = true }
                            }
                            .accessibilityLabel(party.inParty ? "Membres de la session" : "Écouter ensemble")
                        }
                        .frame(height: Self.bottomAction)
                        .background(.white.opacity(0.12), in: Capsule())
                        .clipShape(Capsule())
                        .transition(.opacity.animation(.easeOut(duration: 0.14)))
                    } else {
                        AirPlayButton()
                            .frame(width: Self.bottomAction, height: Self.bottomAction)
                            .transition(.opacity.animation(.easeOut(duration: 0.14)))
                    }
                }
            }
            .frame(width: width, height: Self.bottomAction)
            .animation(.easeInOut(duration: 0.22), value: panel == .queue)
        }
        .frame(height: Self.bottomAction)
    }

    private static let bottomAction: CGFloat = 44
    private static let pillSegment: CGFloat = 64
    private static func pillWidth(_ segments: Int) -> CGFloat {
        pillSegment * CGFloat(segments) + CGFloat(segments - 1)
    }

    private var pillDivider: some View {
        Rectangle().fill(.white.opacity(0.2)).frame(width: 1, height: Self.bottomAction)
    }

    private func toggle(_ target: Panel) {
        // The lyrics always arrive with the controls under them.
        if target == .lyrics && panel != .lyrics { lyricsControlsOpen = true }
        withAnimation(.spring(duration: 0.4)) { panel = panel == target ? .artwork : target }
    }

    private func setLyricsControls(_ open: Bool) {
        guard lyricsControlsOpen != open else { return }
        withAnimation(.spring(duration: 0.4, bounce: 0.05)) { lyricsControlsOpen = open }
    }

    private struct LyricsIdle: Equatable {
        var panel: Panel
        var open: Bool
        var scrubbing: Bool
    }
}

private extension View {
    /// Takes `gesture` across the whole frame, or leaves the view alone so
    /// whatever is under it keeps its taps.
    @ViewBuilder func swipeArea(_ enabled: Bool, _ gesture: some Gesture) -> some View {
        if enabled {
            contentShape(Rectangle()).gesture(gesture)
        } else {
            self
        }
    }
}

/// Back and next as the expanded player draws them pressed (PlayerSkipGlyph):
/// a conveyor, the leading arrowhead shrinking away, the other sliding into
/// its place and a new one growing in behind, over a faint disc.
private struct SkipGlyph: View {
    let previous: Bool
    /// Bumped on every press.
    let trigger: Int
    /// "Réduire les animations": the glyph only stands still.
    var still = false
    @State private var began: Date?

    private static let size: CGFloat = 40
    private static let duration = 0.6
    /// The pose is the glyph itself from here on (SkipMotion.Settled).
    private static let settled = 0.9

    var body: some View {
        TimelineView(.animation(paused: began == nil)) { context in
            let p = began.map { context.date.timeIntervalSince($0) / Self.duration } ?? 1
            ZStack {
                Circle()
                    .fill(.white.opacity(0.08 * Self.disc(p)))
                    .frame(width: Self.size * 1.7, height: Self.size * 1.7)
                if p > 0 && p < Self.settled {
                    moving(p)
                } else {
                    glyph
                }
            }
        }
        .onChange(of: trigger) {
            guard !still else { return }
            began = Date()
        }
        .task(id: began) {
            guard began != nil else { return }
            try? await Task.sleep(for: .seconds(Self.duration))
            if !Task.isCancelled { began = nil }
        }
    }

    /// Drawn a little flatter than it is wide, as the transport row has it.
    private var glyph: some View {
        Image(systemName: previous ? "backward.fill" : "forward.fill")
            .font(.system(size: Self.size))
            .scaleEffect(x: 1, y: 0.85)
    }

    /// One arrowhead: the glyph's half on the side it sits.
    private func half(leading: Bool) -> some View {
        glyph.mask {
            HStack(spacing: 0) {
                Rectangle().opacity(leading ? 1 : 0)
                Rectangle().opacity(leading ? 0 : 1)
            }
        }
    }

    @ViewBuilder private func moving(_ p: Double) -> some View {
        let contraction = min(max(p / 0.35, 0), 1)
        let frontScale = 1 - Self.smooth(contraction)
        let frontAlpha = 1 - Self.smooth(contraction * contraction)
        let t = min(max(p / Self.settled, 0), 1)
        let travel = CGFloat(t + t * t * (1 - t))
        let growth = Self.smooth((p - 0.28) / (Self.settled - 0.28))
        let direction: CGFloat = previous ? -1 : 1
        // Next leads with its right-hand arrowhead, back with its left.
        let frontAnchor = UnitPoint(x: previous ? 0.25 : 0.75, y: 0.5)
        let backAnchor = UnitPoint(x: previous ? 0.75 : 0.25, y: 0.5)
        ZStack {
            half(leading: previous)
                .scaleEffect(max(frontScale, 0.001), anchor: frontAnchor)
                .opacity(frontAlpha)
            half(leading: !previous)
                .visualEffect { content, proxy in
                    content.offset(x: direction * proxy.size.width / 2 * travel)
                }
            half(leading: !previous)
                .scaleEffect(max(growth, 0.001), anchor: backAnchor)
                .opacity(growth)
        }
    }

    private static func smooth(_ x: Double) -> Double {
        let t = min(max(x, 0), 1)
        return t * t * (3 - 2 * t)
    }

    /// The disc: in over 45ms, held, gone by 270ms.
    private static func disc(_ p: Double) -> Double {
        let ms = p * duration * 1000
        if ms <= 0 || ms >= 270 { return 0 }
        if ms < 45 { return ms / 45 }
        if ms < 170 { return 1 }
        return 1 - (ms - 170) / 100
    }
}

/// The lyrics and queue glyphs (BottomGlyph): lit, Apple's way, as a rounded
/// tile with the glyph cut out of it, so the artwork shows through.
private struct BottomGlyph: View {
    let systemImage: String
    var highlighted = false
    let action: () -> Void

    var body: some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            action()
        } label: {
            ZStack {
                if highlighted {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(.white.opacity(0.62))
                        .frame(width: 35, height: 35)
                        .overlay(glyph.foregroundStyle(.black).blendMode(.destinationOut))
                        .compositingGroup()
                } else {
                    glyph.foregroundStyle(.white.opacity(0.75))
                }
            }
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var glyph: some View {
        Image(systemName: systemImage).font(.system(size: 20, weight: .medium))
    }
}

/// One segment of the playback-modes capsule (PillSegment): lit with a faint
/// veil, its glyph full white; otherwise three quarters.
private struct PillSegment: View {
    var systemImage: String?
    var label: String? = nil
    /// A count beside the glyph (the party's members).
    var trailing: String? = nil
    var highlighted = false
    let action: () -> Void

    var body: some View {
        Button {
            UISelectionFeedbackGenerator().selectionChanged()
            action()
        } label: {
            ZStack {
                if let systemImage {
                    HStack(spacing: 4) {
                        Image(systemName: systemImage).font(.system(size: 19, weight: .medium))
                        if let trailing { Text(trailing).font(.system(size: 15, weight: .semibold)).monospacedDigit() }
                    }
                } else if let label {
                    Text(label).font(.system(size: 17, weight: .bold))
                }
            }
            .foregroundStyle(.white.opacity(highlighted ? 1 : 0.75))
            .frame(width: 64, height: 44)
            .background(highlighted ? Color.white.opacity(0.14) : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Glyphs that dip when pressed, as the Android transport does.
struct PressScaleStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.86 : 1)
            .opacity(configuration.isPressed ? 0.7 : 1)
            .animation(.spring(duration: 0.25), value: configuration.isPressed)
    }
}

/// YouTube Music artwork asked for at a size fit for a full-width hero.
func largeArtwork(_ url: URL) -> URL {
    let text = url.absoluteString
    guard let range = text.range(of: #"=w\d+-h\d+"#, options: .regularExpression) else { return url }
    return URL(string: text.replacingCharacters(in: range, with: "=w1200-h1200")) ?? url
}

/// The sleeve at full width, its lower part dissolving (artworkBottomFade).
private struct HeroArtwork: View {
    let url: URL?
    let image: UIImage?
    var fades = true
    /// The last sleeve, kept through the gap between two songs (the model
    /// has none until the next is in), so a skip crossfades instead of
    /// dropping to black.
    @State private var kept: UIImage?

    private var picture: UIImage? { image ?? kept }

    var body: some View {
        ZStack {
            if let picture {
                Image(uiImage: picture).resizable().scaledToFill()
                    .id(ObjectIdentifier(picture))
                    .transition(.opacity)
            }
            CachedAsyncImage(url: url, transaction: Transaction(animation: .easeOut(duration: 0.3))) { phase in
                if case .success(let hd) = phase { hd.resizable().scaledToFill() } else { Color.clear }
            }
        }
        .animation(.easeInOut(duration: 0.45), value: picture.map { ObjectIdentifier($0) })
        .onAppear { if let image { kept = image } }
        .onChange(of: image) { _, new in if let new { kept = new } }
        .clipped()
        .mask(BottomFadeMask(fraction: fades ? NowPlayingView.heroFade : 0))
    }
}

/// The blurred sleeve, half again the screen's size, turning once in two
/// minutes and swaying sideways (PlayerMeshBackdrop's motion), both run as
/// repeating animations so no frame is built on the main thread.
private struct DriftingArt: View {
    let image: UIImage
    var still = false
    @State private var moving = false

    var body: some View {
        GeometryReader { geo in
            let side = max(geo.size.width, geo.size.height) * 1.5
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: side, height: side)
                .rotationEffect(.degrees(moving ? 360 : 0))
                .animation(moving ? .linear(duration: 120).repeatForever(autoreverses: false) : .easeOut(duration: 0.6),
                           value: moving)
                .offset(x: moving ? 30 : 0)
                .animation(moving ? .easeInOut(duration: 9 * .pi).repeatForever(autoreverses: true) : .easeOut(duration: 0.6),
                           value: moving)
                .position(x: geo.size.width / 2, y: geo.size.height * 0.62)
                .opacity(0.75)
        }
        .onAppear { moving = !still }
        .onChange(of: still) { _, now in moving = !now }
    }
}

/// The page under the sleeve: its colours, blurred and drifting
/// (PlayerMeshBackdrop), darkened so white text always reads.
private struct PlayerBackdrop: View {
    let image: UIImage?
    let palette: ArtPalette
    /// "Thème du lecteur": default, simple (the sleeve blurred behind it all)
    /// or legacy (v1.5's drifting colour shapes).
    var theme = "default"
    /// "Réduire les animations": the backdrop holds still.
    var still = false
    /// The sleeve blurred once, small (ImagePipeline): stretched and turned by
    /// the render server, it reads as the live 60–80 pt blur it replaces and
    /// costs the main thread nothing, at the screen's full rate.
    @State private var soft: UIImage?

    var body: some View {
        ZStack {
            palette.base
            if theme == "simple", let soft {
                Image(uiImage: soft)
                    .resizable()
                    .scaledToFill()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()
                    .opacity(0.8)
                    .id(ObjectIdentifier(soft))
                    .transition(.opacity)
            } else if theme == "legacy" {
                MeshGradientBackground(palette: legacyPalette, continuous: true, paused: still)
            } else if let soft {
                DriftingArt(image: soft, still: still)
                    .id(ObjectIdentifier(soft))
                    .transition(.opacity)
            }
            LinearGradient(colors: [.black.opacity(0.0), palette.base.opacity(0.35), .black.opacity(0.45)],
                           startPoint: .top, endPoint: .bottom)
        }
        .ignoresSafeArea()
        .task(id: image.map { ObjectIdentifier($0) }) {
            // Between two songs the last one stays, and the next fades in over it.
            guard let image else { return }
            let blurred = await ImagePipeline.shared.blurredCopy(of: image)
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.6)) { soft = blurred }
        }
    }

    private var legacyPalette: MeshPalette {
        MeshPalette(colors: [palette.base, palette.base.opacity(0.7), .white.opacity(0.25), palette.base.opacity(0.5), .black.opacity(0.6)])
    }
}

/// The system volume, as a thin white slider between two speaker glyphs.
private struct VolumeSlider: View {
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "speaker.fill").font(.system(size: 12)).opacity(0.65)
            SystemVolumeView().frame(height: 22)
            Image(systemName: "speaker.wave.3.fill").font(.system(size: 12)).opacity(0.65)
        }
    }
}

private struct SystemVolumeView: UIViewRepresentable {
    func makeUIView(context: Context) -> MPVolumeView {
        let view = MPVolumeView(frame: .zero)
        view.tintColor = .white
        view.setVolumeThumbImage(Self.thumb, for: .normal)
        return view
    }

    func updateUIView(_ view: MPVolumeView, context: Context) {}

    /// A small round thumb, as the Android player's thin slider has.
    private static let thumb: UIImage = UIGraphicsImageRenderer(size: CGSize(width: 14, height: 14)).image { _ in
        UIColor.white.setFill()
        UIBezierPath(ovalIn: CGRect(x: 1, y: 1, width: 12, height: 12)).fill()
    }
}

/// The thin progress bar (ThinSlider.kt): grows while held, times under it,
/// and the playing quality between them.
struct Scrubber: View {
    /// The playhead, watched here so only the bar redraws as it moves.
    @ObservedObject private var progress = PlaybackProgress.shared
    private var position: Double { progress.position }
    let duration: Double
    var label: String? = nil
    /// The track's whole length at the end rather than the time left.
    var showsTotal = false
    let onSeek: (Double) -> Void
    /// A finger down on the bar, and lifted.
    var onScrubbing: ((Bool) -> Void)? = nil
    @State private var dragValue: Double?

    var body: some View {
        let value = dragValue ?? position
        let fraction = duration > 0 ? min(max(value / duration, 0), 1) : 0
        VStack(spacing: 4) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.22))
                    Capsule().fill(.white.opacity(dragValue == nil ? 0.7 : 1))
                        .frame(width: geo.size.width * fraction)
                }
                .frame(height: dragValue == nil ? 6 : 11)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { gesture in
                            guard duration > 0 else { return }
                            if dragValue == nil { onScrubbing?(true) }
                            dragValue = min(max(gesture.location.x / geo.size.width, 0), 1) * duration
                        }
                        .onEnded { _ in
                            if let dragValue { onSeek(dragValue) }
                            dragValue = nil
                            onScrubbing?(false)
                        }
                )
                .animation(.spring(duration: 0.25), value: dragValue == nil)
            }
            .frame(height: 22)
            ZStack {
                HStack {
                    Text(formatTime(value))
                    Spacer()
                    Text(showsTotal ? formatTime(duration) : "-" + formatTime(max(duration - value, 0)))
                }
                .font(.system(size: 12, weight: .medium).monospacedDigit())
                .foregroundStyle(.white.opacity(0.55))
                if let label {
                    Text(label)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.7))
                        .lineLimit(1)
                        .padding(.horizontal, 60)
                }
            }
        }
    }
}

/// The live queue (InlineQueue): what the listener queued, then the rest of
/// what they chose to play, then AutoPlay's picks under its own heading. Rows
/// are dragged within their own group, swiped away, tapped to play.
private struct QueuePanel: View {
    @EnvironmentObject private var player: PlayerModel
    @ObservedObject private var account = AccountStore.shared
    @AppStorage(QueuePrefs.showHistoryKey) private var showHistory = false
    @AppStorage(QueuePrefs.swipeToPlayNextKey) private var swipeToPlayNext = false
    /// Picking several rows at once (QueueSelectionState), by their place in the queue.
    @State private var selecting = false
    @State private var selected: Set<Int> = []

    /// A group's songs go to a playlist at once (QueueAddAllButton), for a signed-in account.
    private var canAddAll: Bool { account.isSignedIn }

    private struct Groups {
        var user: [(offset: Int, element: Song)] = []
        var context: [(offset: Int, element: Song)] = []
        var autoplay: [(offset: Int, element: Song)] = []
    }

    private var groups: Groups {
        var groups = Groups()
        for entry in player.upNext {
            switch player.tier(of: entry.element) {
            case .user: groups.user.append(entry)
            case .context: groups.context.append(entry)
            case .autoplay: groups.autoplay.append(entry)
            }
        }
        return groups
    }

    var body: some View {
        let groups = self.groups
        let history = showHistory ? player.history : []
        let selectable = history + player.upNext
        VStack(alignment: .leading, spacing: 4) {
            header(selectable)
            List {
                if !history.isEmpty {
                    Section {
                        rows(history, movable: false)
                    } header: {
                        heading("Lus précédemment") { addAllButton(history) }
                            .padding(.top, 12)
                    }
                }
                if !groups.user.isEmpty {
                    Section {
                        rows(groups.user)
                    } header: {
                        heading("Suivant dans la file d'attente") {
                            HStack(spacing: 4) {
                                addAllButton(groups.user)
                                Button("Effacer") { withAnimation { player.clearUserQueue() } }
                                    .font(Typo.labelLarge)
                                    .foregroundStyle(.white.opacity(0.75))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .contentShape(Capsule())
                                    .buttonStyle(.plain)
                            }
                        }
                        .padding(.top, 16)
                    }
                }
                if !groups.context.isEmpty {
                    Section {
                        rows(groups.context)
                    } header: {
                        heading(player.playingFrom.map { "À suivre depuis : \($0)" } ?? "File d'attente") {
                            addAllButton(groups.context)
                        }
                        .padding(.top, groups.user.isEmpty && history.isEmpty ? 0 : 16)
                    }
                }
                if player.autoplay || !groups.autoplay.isEmpty {
                    Section {
                        rows(groups.autoplay)
                    } header: {
                        autoplayHeading(hasTracks: !groups.autoplay.isEmpty) {
                            if !groups.autoplay.isEmpty { addAllButton(groups.autoplay) }
                        }
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .environment(\.defaultMinListHeaderHeight, 0)
            .mask(LinearGradient(stops: [
                .init(color: .clear, location: 0),
                .init(color: .black, location: 0.04),
                .init(color: .black, location: 0.94),
                .init(color: .clear, location: 1),
            ], startPoint: .top, endPoint: .bottom))
            if selecting {
                selectionBar(selectable)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.25), value: selecting)
        // Entries that left the queue leave the selection too.
        .onChange(of: player.queue.count) {
            let valid = Set(selectable.map(\.offset))
            selected = selected.intersection(valid)
        }
    }

    private func header(_ selectable: [(offset: Int, element: Song)]) -> some View {
        let title: String = selecting ? "Sélection : \(selected.count)" : "File d'attente"
        return HStack(spacing: 4) {
            Text(title)
                .font(Typo.titleLarge)
                .foregroundStyle(.white)
                .lineLimit(1)
            Spacer(minLength: 8)
            if selecting {
                Button("Tout sélectionner") { selected = Set(selectable.map(\.offset)) }
                    .font(Typo.labelLarge)
                    .foregroundStyle(.white)
                    .buttonStyle(.plain)
                    .disabled(selectable.isEmpty)
                    .padding(.horizontal, 8)
                Button { closeSelection() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 36, height: 36)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Quitter la sélection")
            } else if !selectable.isEmpty {
                Button {
                    selected = []
                    selecting = true
                } label: {
                    Text("Sélectionner")
                        .font(Typo.titleMedium)
                        .foregroundStyle(.white.opacity(0.75))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .frame(minHeight: 36)
        .padding(.horizontal, 12)
    }

    private func closeSelection() {
        selecting = false
        selected = []
    }

    /// Add the picked rows to a playlist, or take them out of the queue (QueueSelectionBar).
    private func selectionBar(_ selectable: [(offset: Int, element: Song)]) -> some View {
        let picked = selectable.filter { selected.contains($0.offset) }
        let enabled = !picked.isEmpty
        return HStack(spacing: 0) {
            if canAddAll {
                bulkButton("plus", label: "Playlist", enabled: enabled) {
                    Navigator.shared.playlistTarget = .init(songs: picked.map(\.element), fromPlayer: true)
                    closeSelection()
                }
            }
            bulkButton("trash", label: "Retirer", enabled: enabled) {
                let offsets = picked.map(\.offset)
                withAnimation { player.removeFromQueue(offsets: offsets) }
                closeSelection()
            }
        }
        .frame(maxWidth: 520)
        .padding(.horizontal, 4)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity)
        .glass(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func bulkButton(_ icon: String, label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 20, weight: .medium))
                Text(label).font(.system(size: 12, weight: .medium)).lineLimit(1).minimumScaleFactor(0.75)
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.38)
    }

    @ViewBuilder private func rows(_ entries: [(offset: Int, element: Song)], movable: Bool = true) -> some View {
        if selecting {
            ForEach(entries, id: \.offset) { entry in
                let checked = selected.contains(entry.offset)
                QueueRow(song: entry.element, draggable: false, checked: checked)
                    .listRowInsets(EdgeInsets(top: 0, leading: 12, bottom: 0, trailing: 12))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        UISelectionFeedbackGenerator().selectionChanged()
                        if checked { selected.remove(entry.offset) } else { selected.insert(entry.offset) }
                    }
            }
        } else {
            playingRows(entries, movable: movable)
        }
    }

    private func playingRows(_ entries: [(offset: Int, element: Song)], movable: Bool) -> some View {
        ForEach(entries, id: \.offset) { entry in
            QueueRow(song: entry.element, draggable: movable)
                .listRowInsets(EdgeInsets(top: 0, leading: 12, bottom: 0, trailing: 12))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .contentShape(Rectangle())
                .onTapGesture { player.jump(to: entry.offset) }
                .contextMenu { SongMenuItems(song: entry.element, fromQueue: true) }
                // One way out of the queue, the other into the listener's own (QueueSwipeRow).
                .swipeActions(edge: .trailing) {
                    Button(role: .destructive) { withAnimation { player.removeFromQueue(at: entry.offset) } } label: {
                        Label("Retirer de la file d'attente", systemImage: "trash.fill")
                    }
                    .tint(Color(hex: 0xE35B67))
                }
                .swipeActions(edge: .leading) {
                    if entry.offset > player.index {
                        Button { withAnimation { player.requeue(at: entry.offset) } } label: {
                            Label(swipeToPlayNext ? "Lire ensuite" : "Ajouter à la file",
                                  systemImage: swipeToPlayNext ? "text.line.first.and.arrowtriangle.forward" : "text.badge.plus")
                        }
                        // Not Theme.primary: white in the player, so the white
                        // label vanished into a blank pill (IMG_0439).
                        .tint(Color(hex: 0x5B6CE3))
                    }
                }
        }
        // Held and dragged, within its own group, as on Android.
        .onMove(perform: movable ? { player.move(entries.map(\.offset), from: $0, to: $1) } : nil)
    }

    @ViewBuilder private func addAllButton(_ entries: [(offset: Int, element: Song)]) -> some View {
        if canAddAll && !entries.isEmpty {
            Button {
                Navigator.shared.playlistTarget = .init(songs: entries.map(\.element), fromPlayer: true)
            } label: {
                Image(systemName: "text.badge.plus")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(.white.opacity(0.75))
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Tout ajouter à la playlist")
        }
    }

    private func heading<Trailing: View>(_ title: String, @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack {
            Text(title)
                .font(Typo.titleMedium)
                .foregroundStyle(.white.opacity(0.75))
                .lineLimit(1)
            Spacer(minLength: 8)
            trailing()
        }
        .textCase(nil)
        .padding(.bottom, 6)
        .padding(.horizontal, 12)
        .listRowInsets(EdgeInsets())
    }

    private func autoplayHeading<Trailing: View>(hasTracks: Bool, @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "infinity")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white.opacity(0.75))
            VStack(alignment: .leading, spacing: 1) {
                Text("Lecture automatique").font(Typo.titleMedium).foregroundStyle(.white)
                Text(hasTracks ? "Musique similaire, sélectionnée pour être lue ensuite"
                               : "De la musique similaire continuera d'être lue")
                    .font(Typo.bodyMedium)
                    .foregroundStyle(.white.opacity(0.55))
            }
            Spacer(minLength: 0)
            trailing()
        }
        .textCase(nil)
        .padding(.vertical, 14)
        .padding(.horizontal, 12)
        .listRowInsets(EdgeInsets())
    }
}

/// A queue row (InlineQueueRow): 44pt art, title and artist, the handle at the end.
private struct QueueRow: View {
    let song: Song
    var draggable = true
    /// Set while picking rows: the tick at the front, and a lit row when picked.
    var checked: Bool? = nil

    var body: some View {
        HStack(spacing: 12) {
            if let checked {
                Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 22, weight: .regular))
                    .foregroundStyle(checked ? Color.white : Color.white.opacity(0.45))
                    .frame(width: 28)
            }
            Artwork(url: song.thumbnailURL, cornerRadius: 6)
                .frame(width: VideoThumbnails.width(song.isVideo, height: 44), height: 44)
            VStack(alignment: .leading, spacing: 1) {
                Text(song.title)
                    .font(Typo.titleMedium)
                    .foregroundStyle(.white.opacity(0.92))
                    .lineLimit(1)
                Text(song.artist)
                    .font(Typo.bodyMedium)
                    .foregroundStyle(.white.opacity(0.55))
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if draggable {
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(.white.opacity(0.4))
                    .frame(width: 20)
                    .offset(x: 4)
            }
        }
        .padding(.vertical, 6)
        .background(checked == true ? Color.white.opacity(0.06) : Color.clear,
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

private struct AirPlayButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.tintColor = .white
        view.activeTintColor = UIColor(Theme.accent)
        view.prioritizesVideoDevices = false
        return view
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}

/// "Meilleur passage" (BestPartPill): a glass pill at the sleeve's foot that
/// jumps to the most replayed stretch of the track, while it is still ahead.
/// A track with no best part known never shows it, rather than guessing.
private struct BestPartPill: View {
    let song: Song
    @EnvironmentObject private var player: PlayerModel
    @ObservedObject private var progress = PlaybackProgress.shared
    @AppStorage(AppPrefs.showBestPart) private var enabled = true
    @State private var startMs: Int?
    /// Having been heard is what puts the button away, for this track.
    @State private var heard = false

    private var ahead: Bool {
        guard let startMs else { return false }
        return player.position * 1000 < Double(startMs) - 400
    }

    var body: some View {
        Group {
            if enabled, let startMs, ahead, !heard {
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    heard = true
                    player.seek(to: Double(startMs) / 1000)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "music.note").font(.system(size: 13, weight: .semibold))
                        Text("Meilleur passage").font(.system(size: 14, weight: .bold)).lineLimit(1)
                    }
                    .foregroundStyle(.white)
                    .padding(.leading, 12)
                    .padding(.trailing, 15)
                    .padding(.vertical, 7)
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .glassCapsule(interactive: true)
                .accessibilityLabel("Aller au meilleur passage")
                .transition(.opacity.combined(with: .scale(scale: 0.95)))
            }
        }
        .animation(.easeInOut(duration: 0.28), value: enabled && startMs != nil && ahead && !heard)
        .task(id: "\(song.videoId)|\(player.lyrics.count)|\(enabled)") {
            if startMs == nil || player.lyrics.isEmpty == false { await find() }
        }
        .onChange(of: song.videoId) {
            startMs = nil
            heard = false
        }
        .onChange(of: progress.position) {
            // Only a playhead inside the best part counts as hearing it.
            guard let startMs else { return }
            let ms = player.position * 1000
            if ms >= Double(startMs) - 400 && ms <= Double(startMs) + 20_000 { heard = true }
        }
    }

    private func find() async {
        guard enabled, !LocalLibrary.isLocal(song.videoId) else { return }
        let heat = await BestPart.heatmap(for: song.videoId)
        guard !Task.isCancelled, player.current?.videoId == song.videoId else { return }
        let duration = Int((song.durationSeconds ?? player.duration) * 1000)
        let pick = BestPart.pick(heat, lines: player.lyrics, durationMs: duration)
        startMs = pick.source == .fallback ? nil : pick.startMs
    }
}

/// A tap on the artist line opens the lead artist's page.
private struct OpensArtist: ViewModifier {
    let enabled: Bool
    let name: String
    let id: String?

    func body(content: Content) -> some View {
        if enabled && !name.isEmpty {
            content
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .onTapGesture { Navigator.shared.openArtist(name, id: id) }
                .accessibilityAddTraits(.isLink)
        } else {
            content
        }
    }
}
