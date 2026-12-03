import SwiftUI

struct RootView: View {
    enum TabID: Hashable { case home, explore, radio, library, search }

    @EnvironmentObject private var player: PlayerModel
    @State private var tab: TabID = .home
    @State private var paths: [TabID: NavigationPath] = [:]
    @ObservedObject private var navigator = Navigator.shared

    private func path(_ id: TabID) -> Binding<NavigationPath> {
        Binding(get: { paths[id] ?? NavigationPath() }, set: { paths[id] = $0 })
    }

    var body: some View {
        content
            .overlay { NoticeOverlay() }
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
            .sheet(isPresented: $player.showNowPlaying) {
                NowPlayingView()
                    .presentationDragIndicator(.hidden)
                    .presentationCornerRadius(32)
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

    /// The mini player is not laid out here but on every page, through
    /// `miniPlayerInset()`: the iOS 26 tab-bar accessory never showed on a
    /// device, and an overlay cannot know the tab bar's height on every iOS.
    @ViewBuilder private var content: some View {
        if #available(iOS 26.0, *) {
            modernTabs.tabBarMinimizeBehavior(.onScrollDown)
        } else if #available(iOS 18.0, *) {
            modernTabs
        } else {
            legacyTabs
        }
    }

    /// Search as its own glass circle at the end of the bar, as on Android
    /// (GlassNavBar.kt), which copies iOS 26.
    @available(iOS 18.0, *)
    private var modernTabs: some View {
        TabView(selection: $tab) {
            Tab("Accueil", systemImage: "house.fill", value: TabID.home) {
                NavigationStack(path: path(.home)) { HomeView() }
            }
            Tab("Explorer", systemImage: "square.grid.2x2.fill", value: TabID.explore) {
                NavigationStack(path: path(.explore)) { ExploreView() }
            }
            Tab("Radio", systemImage: "dot.radiowaves.left.and.right", value: TabID.radio) {
                NavigationStack(path: path(.radio)) { RadioView() }
            }
            Tab("Bibliothèque", systemImage: "square.stack.fill", value: TabID.library) {
                NavigationStack(path: path(.library)) { LibraryView() }
            }
            Tab(value: TabID.search, role: .search) {
                NavigationStack(path: path(.search)) { SearchView() }
            }
        }
    }

    private var legacyTabs: some View {
        TabView(selection: $tab) {
            NavigationStack(path: path(.home)) { HomeView() }
                .tabItem { Label("Accueil", systemImage: "house.fill") }
                .tag(TabID.home)
            NavigationStack(path: path(.explore)) { ExploreView() }
                .tabItem { Label("Explorer", systemImage: "square.grid.2x2.fill") }
                .tag(TabID.explore)
            NavigationStack(path: path(.radio)) { RadioView() }
                .tabItem { Label("Radio", systemImage: "dot.radiowaves.left.and.right") }
                .tag(TabID.radio)
            NavigationStack(path: path(.library)) { LibraryView() }
                .tabItem { Label("Bibliothèque", systemImage: "square.stack.fill") }
                .tag(TabID.library)
            NavigationStack(path: path(.search)) { SearchView() }
                .tabItem { Label("Recherche", systemImage: "magnifyingglass") }
                .tag(TabID.search)
        }
    }
}

/// The floating bar above the tabs (MiniPlayer.kt): artwork, title, play/pause, next.
struct MiniPlayerContent: View {
    @EnvironmentObject private var player: PlayerModel

    var body: some View {
        HStack(spacing: 12) {
            Artwork(url: player.current?.thumbnailURL, cornerRadius: 8)
                .frame(width: 40, height: 40)
                .shadow(color: .black.opacity(0.15), radius: 3, y: 1)
            VStack(alignment: .leading, spacing: 0) {
                Text(player.current?.title ?? "Pas de lecture en cours")
                    .font(.system(size: 15, weight: .semibold))
                    .lineLimit(1)
                if let artist = player.current?.artist {
                    Text(artist).font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            Group {
                if player.isLoading {
                    ProgressView().controlSize(.small)
                } else {
                    Button { player.togglePlay() } label: {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .contentTransition(.symbolEffect(.replace))
                            .frame(width: 40, height: 40)
                            .contentShape(Rectangle())
                    }
                }
            }
            .font(.system(size: 22))
            .frame(width: 40, height: 40)
            Button { player.next() } label: {
                Image(systemName: "forward.fill").font(.system(size: 20)).frame(width: 40, height: 40).contentShape(Rectangle())
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(.primary)
        .padding(.leading, 8)
        .padding(.trailing, 10)
        .frame(height: 56)
        .contentShape(Capsule())
        .onTapGesture { if player.current != nil { player.showNowPlaying = true } }
        .gesture(
            DragGesture(minimumDistance: 16).onEnded { value in
                if value.translation.height < -24, player.current != nil { player.showNowPlaying = true }
            }
        )
    }
}

extension View {
    /// Leaves room under scrolling content for the floating mini player
    /// (iOS 17–18; iOS 26 lays the accessory out itself).
    func miniPlayerInset() -> some View {
        modifier(MiniPlayerInset())
    }
}

private struct MiniPlayerInset: ViewModifier {
    @EnvironmentObject private var player: PlayerModel

    func body(content: Content) -> some View {
        content.safeAreaInset(edge: .bottom, spacing: 0) {
            if player.current != nil {
                MiniPlayerContent()
                    .glass(RoundedRectangle(cornerRadius: 28, style: .continuous), interactive: true)
                    .shadow(color: .black.opacity(0.18), radius: 14, y: 4)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 6)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(duration: 0.35), value: player.current != nil)
    }
}
