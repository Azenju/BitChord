import SwiftUI

/// Radio (MixesScreen.kt): YouTube Music's "Mixed for you", laid out as Apple
/// Music lays out its stations. The named mixes as tiles three across, the
/// listener's own as a feature carousel, then a shelf per mood.
struct RadioView: View {
    @EnvironmentObject private var account: AccountStore
    @State private var state: LoadState = .loading
    @State private var showLogin = false

    private enum LoadState { case loading, failed, loaded(MixSections) }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                // Every mix is made from an account's listening: signed out there is only the way in.
                if !account.isSignedIn {
                    SignInBanner { showLogin = true }.padding(.vertical, 8)
                } else {
                    switch state {
                    case .loading:
                        FeedSkeleton()
                    case .failed:
                        MessageState(message: "Impossible de charger les mix", actionLabel: "Réessayer") {
                            Task { await load() }
                        }
                        .padding(.vertical, 24)
                    case .loaded(let sections):
                        if sections.isEmpty {
                            MessageState(message: "Pas encore de mix. Continuez à écouter et YouTube Music en créera pour vous.")
                                .padding(.horizontal, Theme.gutter)
                                .padding(.vertical, 24)
                        } else {
                            if !sections.stations.isEmpty { StationGrid(items: sections.stations) }
                            if !sections.yours.isEmpty { FeatureCarousel(title: "Vos mix", items: sections.yours) }
                            ForEach(sections.moods, id: \.key) { mood in
                                ShelfSection(shelf: HomeShelf(title: mood.name, strapline: nil, items: mood.items, isList: false))
                            }
                        }
                    }
                }
            }
            .padding(.bottom, 16)
        }
        .navigationTitle("Radio")
        .navigationBarTitleDisplayMode(.large)
        .sheet(isPresented: $showLogin) { LoginView().environmentObject(account) }
        .task(id: account.generation) { await load() }
        .refreshable { await load() }
        .browseDestinations()
        .miniPlayerInset()
    }

    private func load() async {
        guard account.isSignedIn else { return }
        if case .loaded = state {} else { state = .loading }
        do {
            state = .loaded(MixSections.group(try await InnerTube.shared.mixedForYouKeyed()))
        } catch {
            if case .loaded = state {} else { state = .failed }
        }
    }
}

/// The named mixes as square tiles, three across, six on a wide screen.
private struct StationGrid: View {
    let items: [ShelfItem]

    var body: some View {
        let columns = UIDevice.current.userInterfaceIdiom == .pad ? 6 : 3
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: columns), spacing: 12) {
            ForEach(items) { item in
                ShelfItemButton(item: item) { StationTile(item: item) }
            }
        }
        .padding(.horizontal, Theme.gutter)
        .padding(.bottom, 26)
    }
}

/// One named mix as a station (StationTile): its artwork blurred down to
/// colour alone, the BitChord mark in the room above its name.
private struct StationTile: View {
    let item: ShelfItem

    var body: some View {
        ZStack {
            Theme.surfaceVariant
            // Blurred once by ImagePipeline, not live on every scrolled frame.
            CachedAsyncImage(url: item.thumbnailURL, blur: 0.09) { phase in
                if case .success(let image) = phase {
                    image.resizable().scaledToFill()
                        .scaleEffect(1.5)
                } else { Color.clear }
            }
            Color.black.opacity(0.18)
            VStack(spacing: 0) {
                GeometryReader { geo in
                    BitChordLogo()
                        .fill(.white)
                        .frame(width: geo.size.width * 0.42, height: geo.size.width * 0.42 / BitChordLogo.aspect)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                Text(item.title)
                    .font(Typo.labelMedium.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 8)
                    .padding(.bottom, 9)
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.white.opacity(0.06), lineWidth: 0.5))
    }
}

/// The listener's own mixes, a size up from Home's cards, each captioned on a
/// band tinted from its own artwork (FeatureCarousel).
private struct FeatureCarousel: View {
    let title: String
    let items: [ShelfItem]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHeader(title: title)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(items) { item in
                        ShelfItemButton(item: item) { FeatureCard(item: item) }
                    }
                }
                .scrollTargetLayout()
            }
            .contentMargins(.horizontal, Theme.gutter, for: .scrollContent)
            .scrollTargetBehavior(.viewAligned)
        }
        .padding(.bottom, 26)
    }
}

private struct FeatureCard: View {
    let item: ShelfItem
    @State private var palette = ArtPalette.fallback

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Artwork(url: item.thumbnailURL, cornerRadius: 0)
                .aspectRatio(1, contentMode: .fit)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title)
                    .font(Typo.titleMedium)
                    .foregroundStyle(.white)
                    .lineLimit(1)
                // Two lines held even when short, so every card stands the same height.
                Text(item.subtitle)
                    .font(Typo.bodyMedium)
                    .foregroundStyle(palette.accent)
                    .lineLimit(2, reservesSpace: true)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
        }
        .frame(width: 240)
        .background(palette.base)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(0.06), lineWidth: 0.5))
        .task(id: item.thumbnailURL) { palette = await ArtPalette.load(item.thumbnailURL) }
    }
}
