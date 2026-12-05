import SwiftUI

struct RootView: View {
    enum TabID: Hashable { case home, explore, radio, library, search }

    @EnvironmentObject private var player: PlayerModel
    @State private var tab: TabID = .home
    @State private var paths: [TabID: NavigationPath] = [:]
    /// The player's cover, following `player.showNowPlaying` with its own motion.
    @State private var coverShown = false
    @ObservedObject private var navigator = Navigator.shared
    /// The cards' and pages' zoom (ZoomTransition.swift).
    @Namespace private var zoom
    @AppStorage(AppPrefs.zoomTransition) private var zoomOn = true
    @AppStorage(AppPrefs.reduceAnimation) private var reduceAnimation = false
    private var zoomSpace: Namespace.ID? { zoomOn && !reduceAnimation ? zoom : nil }

    private func path(_ id: TabID) -> Binding<NavigationPath> {
        Binding(get: { paths[id] ?? NavigationPath() }, set: { paths[id] = $0 })
    }

    var body: some View {
        root
            .overlay { NoticeOverlay() }
            // "Pas de connexion", and "De retour en ligne" once it is back.
            .overlay { ConnectivityBanner() }
            // "Go to artist / album" from any menu: push it on the tab in front.
            .onChange(of: navigator.request) { _, route in
                guard let route else { return }
                player.showNowPlaying = false
                paths[tab, default: NavigationPath()].append(route)
                navigator.request = nil
            }
            .sheet(item: Binding(
                get: { navigator.playlistTarget.flatMap { $0.fromPlayer ? nil : $0 } },
                set: { navigator.playlistTarget = $0 }
            )) { PlaylistPickerSheet(target: $0) }
            .sheet(item: Binding(
                get: { navigator.songInfo.flatMap { $0.fromPlayer ? nil : $0 } },
                set: { navigator.songInfo = $0 }
            )) { SongSheet(target: $0) }
            // A party invite (bitchord://party/CODE or …/invite/CODE).
            .onOpenURL { url in
                // The widget: straight to the player.
                if url.scheme == "bitchord" && url.host == "nowplaying" {
                    if player.current != nil { player.showNowPlaying = true }
                    return
                }
                guard let parsed = JamInviteLink.parse(url.absoluteString) else { return }
                player.showNowPlaying = false
                navigator.partyInvite = PartyInvite(code: parsed.code, server: parsed.server)
            }
            .sheet(item: $navigator.partyInvite) { invite in
                NavigationStack { ListenTogetherView(invite: invite) }
            }
            // A party this phone was in before the app went away is rejoined.
            .task { _ = ListenTogether.shared }
            // "Masquer la barre d'état dans le lecteur": while the player is up.
            .statusBarHidden(player.showNowPlaying && hideStatusBarInPlayer)
            // The whole screen, not a card under a strip of the page (PlayerCover).
            // Put up and taken away without the system's slide: it rises out
            // of the mini player and glides back into it (PlayerPull).
            .onChange(of: player.showNowPlaying) { _, show in
                var quiet = Transaction()
                quiet.disablesAnimations = true
                if show {
                    guard !coverShown else { return }
                    PlayerPull.shared.prepareOpen()
                    withTransaction(quiet) { coverShown = true }
                } else if coverShown && !PlayerPull.shared.closing {
                    PlayerPull.shared.close { withTransaction(quiet) { coverShown = false } }
                }
            }
            .onChange(of: coverShown) { _, shown in
                if !shown && player.showNowPlaying { player.showNowPlaying = false }
            }
            .fullScreenCover(isPresented: $coverShown) {
                PlayerCover()
                    .statusBarHidden(hideStatusBarInPlayer)
                    .preferredColorScheme(.dark)
            }
            // The welcome pages, once (OnboardingScreen).
            .fullScreenCover(isPresented: Binding(get: { !onboarded }, set: { _ in })) {
                OnboardingView { onboarded = true }
                    .environmentObject(AccountStore.shared)
            }
            .alert(
                "Lecture",
                isPresented: Binding(get: { player.errorMessage != nil }, set: { if !$0 { player.errorMessage = nil } }),
                actions: {
                    Button("Suivant") { player.next() }
                    Button("OK", role: .cancel) {}
                },
                message: { Text(player.errorMessage ?? "") }
            )
    }

    static let tabs: [NavTab] = [
        NavTab(id: .home, label: "Accueil", systemImage: "house.fill"),
        NavTab(id: .explore, label: "Explorer", systemImage: "square.grid.2x2.fill"),
        // No Radio tab on iOS (Julien, 2026-12-04): a station starts from any track's menu.
        NavTab(id: .library, label: "Bibliothèque", systemImage: "square.stack.fill"),
        NavTab(id: .search, label: "Rechercher", systemImage: "magnifyingglass"),
    ]

    /// The tabs opened so far: each is built the first time it is shown and
    /// then kept, so it comes back where it was left.
    @State private var opened: Set<TabID> = [.home]
    @AppStorage(AppPrefs.progressiveBlur) private var progressiveBlur = false
    @AppStorage(AppPrefs.hideStatusBarInPlayer) private var hideStatusBarInPlayer = false
    @AppStorage(AppPrefs.reduceDynamicBlur) private var reduceDynamicBlur = false
    @AppStorage(AppPrefs.liquidGlass) private var liquidGlass = true
    @AppStorage(AppPrefs.nativeTabBar) private var nativeTabBar = true
    @AppStorage(OnboardingView.doneKey) private var onboarded = false

    /// iOS 26's own tab bar, with its glass lens, unless "Barre d'onglets
    /// d'iOS" is off; before iOS 26, and with it off, BitChord's floating bar.
    @ViewBuilder private var root: some View {
        if #available(iOS 26.0, *) {
            if nativeTabBar {
                nativeTabs
            } else {
                content
            }
        } else {
            content
        }
    }

    /// Apple Music's iOS 26 layout: the tabs in the system's Liquid Glass bar,
    /// Search as its round button apart, what is playing in the accessory
    /// above it, and the bar shrinking into one row as a page scrolls down.
    @available(iOS 26.0, *)
    private var nativeTabs: some View {
        TabView(selection: Binding(get: { tab }, set: { picked in
            // Tapping the tab in front again goes back to its first page.
            if picked == tab { paths[tab] = NavigationPath() }
            tab = picked
        })) {
            Tab("Accueil", systemImage: "house.fill", value: TabID.home) { stack(.home) }
            Tab("Explorer", systemImage: "square.grid.2x2.fill", value: TabID.explore) { stack(.explore) }
            Tab("Bibliothèque", systemImage: "square.stack.fill", value: TabID.library) { stack(.library) }
            Tab("Rechercher", systemImage: "magnifyingglass", value: TabID.search, role: .search) { stack(.search) }
        }
        .tabViewBottomAccessory { NativeNowPlaying() }
        .tabBarMinimizeBehavior(.onScrollDown)
    }

    private func stack(_ id: TabID) -> some View {
        NavigationStack(path: path(id)) { page(id) }
            .environment(\.zoomSpace, zoomSpace)
    }

    /// The pages under the floating bar (GlassNavBar.kt). The system tab bar
    /// is not used: the bar folds with the now playing controls into one row,
    /// which it cannot do, and its iOS 26 accessory never showed on a device.
    private var content: some View {
        GeometryReader { proxy in
            let safeBottom = proxy.safeAreaInsets.bottom
            ZStack {
                ForEach(Self.tabs) { item in
                    if opened.contains(item.id) {
                        NavigationStack(path: path(item.id)) { page(item.id) }
                            .environment(\.zoomSpace, zoomSpace)
                            .safeAreaPadding(.bottom, NavBarMetrics.contentInset(hasAccessory: player.current != nil,
                                                                                 safeBottom: safeBottom))
                            .opacity(tab == item.id ? 1 : 0)
                            .allowsHitTesting(tab == item.id)
                            .accessibilityHidden(tab != item.id)
                    }
                }
            }
            .overlay(alignment: .top) {
                // "Flou progressif": the pages blur away under the status bar.
                if progressiveBlur && liquidGlass && !reduceDynamicBlur {
                    Rectangle()
                        .fill(.ultraThinMaterial)
                        .mask(LinearGradient(colors: [.black, .black.opacity(0.6), .clear], startPoint: .top, endPoint: .bottom))
                        .frame(height: proxy.safeAreaInsets.top + 18)
                        .offset(y: -proxy.safeAreaInsets.top)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .overlay(alignment: .bottom) {
                FloatingNavBar(tabs: Self.tabs, selection: $tab) {
                    // Tapping the tab in front again goes back to its first page.
                    paths[tab] = NavigationPath()
                }
                // Never wider than the screen, whatever its contents ask for.
                .frame(width: proxy.size.width)
                // The foot 21pt off the screen's edge; under the keyboard while it is up.
                .offset(y: safeBottom - (safeBottom > 0 ? NavBarMetrics.footOffset : 12))
            }
        }
        .onChange(of: tab) { _, new in
            opened.insert(new)
            TabBarState.shared.expand()
        }
    }

    @ViewBuilder private func page(_ id: TabID) -> some View {
        switch id {
        case .home: HomeView()
        case .explore: ExploreView()
        case .radio: RadioView()
        case .library: LibraryView()
        case .search: SearchView()
        }
    }
}

extension View {
    /// Folds the floating bar with the page's scrolling. The room under the
    /// page for the bar is left by RootView.
    func miniPlayerInset() -> some View {
        collapsesTabBar()
    }
}

/// What is playing, in the system tab bar's accessory: the floating bar's own
/// row (GlassNowPlaying), drawn smaller once the bar has shrunk inline.
@available(iOS 26.0, *)
private struct NativeNowPlaying: View {
    @Environment(\.tabViewBottomAccessoryPlacement) private var placement
    @EnvironmentObject private var player: PlayerModel

    var body: some View {
        if player.current != nil {
            GlassNowPlaying(isInline: placement == .inline, contentColor: .primary)
        } else {
            Text(verbatim: "Pas de lecture en cours")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
        }
    }
}
