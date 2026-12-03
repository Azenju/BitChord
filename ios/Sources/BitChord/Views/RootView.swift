import SwiftUI

struct RootView: View {
    enum TabID: Hashable { case home, explore, radio, library, search }

    @EnvironmentObject private var player: PlayerModel
    @State private var tab: TabID = .home

    var body: some View {
        content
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
    private var content: some View { tabs }

    private var tabs: some View {
        TabView(selection: $tab) {
            NavigationStack { HomeView() }
                .tabItem { Label("Accueil", systemImage: "house.fill") }
                .tag(TabID.home)
            NavigationStack { ExploreView() }
                .tabItem { Label("Explorer", systemImage: "square.grid.2x2.fill") }
                .tag(TabID.explore)
            NavigationStack { RadioView() }
                .tabItem { Label("Radio", systemImage: "dot.radiowaves.left.and.right") }
                .tag(TabID.radio)
            NavigationStack { LibraryView() }
                .tabItem { Label("Bibliothèque", systemImage: "square.stack.fill") }
                .tag(TabID.library)
            NavigationStack { SearchView() }
                .tabItem { Label("Recherche", systemImage: "magnifyingglass") }
                .tag(TabID.search)
        }
    }
}

/// The bar above the tabs: what is playing, play/pause, next.
struct MiniPlayerContent: View {
    @EnvironmentObject private var player: PlayerModel

    var body: some View {
        HStack(spacing: 12) {
            Artwork(url: player.current?.thumbnailURL, cornerRadius: 6)
                .frame(width: 40, height: 40)
            VStack(alignment: .leading, spacing: 1) {
                Text(player.current?.title ?? "Pas de lecture en cours")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                if let artist = player.current?.artist {
                    Text(artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            Group {
                if player.isLoading {
                    ProgressView()
                } else {
                    Button { player.togglePlay() } label: {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    }
                }
            }
            .font(.title3)
            .frame(width: 40, height: 40)
            Button { player.next() } label: {
                Image(systemName: "forward.fill").font(.title3).frame(width: 40, height: 40)
            }
        }
        .foregroundStyle(.primary)
        .padding(.horizontal, 12)
        .frame(height: 56)
        .contentShape(Rectangle())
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
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(.primary.opacity(0.08))
                    )
                    .shadow(color: .black.opacity(0.18), radius: 10, y: 3)
                    .padding(.horizontal, 10)
                    .padding(.bottom, 6)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(duration: 0.35), value: player.current != nil)
    }
}
