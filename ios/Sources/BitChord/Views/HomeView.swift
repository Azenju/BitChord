import SwiftUI

/// The Home feed as MainViewModel.loadHome assembles it: the core feed, the
/// account's Recents at the head, and the supplementary browses, each shown
/// as it lands; shelves that repeat one already up are dropped, and the feed
/// pages on as the list nears its end.
@MainActor
final class HomeFeedModel: ObservableObject {
    enum State {
        case loading
        case failure(String)
        case success([HomeShelf])
    }

    @Published private(set) var state: State = .loading
    @Published private(set) var loadingMore = false
    @Published private(set) var recentlyPlayedLoading = false

    private var generation = 0
    private var continuation: String?
    private var seenTitles = Set<String>()

    var shelves: [HomeShelf] {
        if case .success(let shelves) = state { return shelves }
        return []
    }

    var hasLoaded: Bool {
        if case .loading = state { return false }
        return true
    }

    func load(signedIn: Bool) async {
        generation += 1
        let current = generation
        state = .loading
        continuation = nil
        seenTitles = []
        loadingMore = false
        recentlyPlayedLoading = signedIn
        await withTaskGroup(of: Void.self) { group in
            group.addTask { @MainActor in
                do {
                    let feed = try await InnerTube.shared.homeFeed()
                    guard current == self.generation else { return }
                    self.continuation = feed.continuation
                    // YouTube's lead shelf stays first; the rest in the listener's order.
                    self.publish(TasteProfile.shared.orderShelves(feed.shelves, keepFirst: true))
                } catch {
                    guard current == self.generation else { return }
                    if case .success = self.state { return }
                    self.state = .failure(error.localizedDescription)
                }
            }
            if signedIn {
                group.addTask { @MainActor in
                    let shelf = try? await InnerTube.shared.homeRecentlyPlayed()
                    guard current == self.generation else { return }
                    self.recentlyPlayedLoading = false
                    if let shelf { self.publish([shelf], prepend: true) }
                }
            }
            for browseId in InnerTube.homeSupplementBrowseIds {
                group.addTask { @MainActor in
                    guard let shelves = try? await InnerTube.shared.homeSupplement(browseId),
                          current == self.generation else { return }
                    self.publish(TasteProfile.shared.orderShelves(shelves, keepFirst: false))
                }
            }
        }
    }

    /// A pull to refresh: the feed again without blanking the page first.
    func refresh(signedIn: Bool) async {
        generation += 1
        let current = generation
        async let recent = signedIn ? (try? await InnerTube.shared.homeRecentlyPlayed()) : nil
        if let feed = try? await InnerTube.shared.homeFeed(), current == generation {
            continuation = feed.continuation
            seenTitles = []
            let shelves = TasteProfile.shared.orderShelves(feed.shelves, keepFirst: true)
                .withoutRepeats(of: []).filter { seenTitles.insert($0.title.lowercased()).inserted }
            if !shelves.isEmpty { state = .success(shelves) }
        }
        if let shelf = await recent, current == generation { publish([shelf], prepend: true) }
    }

    private func publish(_ shelves: [HomeShelf], prepend: Bool = false) {
        let existing = self.shelves
        if prepend {
            // YouTube's own feed can carry a stale "Recently played": the history wins.
            let replacing = Set(shelves.map { $0.title.lowercased() })
            seenTitles.formUnion(replacing)
            state = .success(shelves + existing.filter { !replacing.contains($0.title.lowercased()) })
            return
        }
        let added = shelves.withoutRepeats(of: existing).filter { seenTitles.insert($0.title.lowercased()).inserted }
        if !added.isEmpty { state = .success(existing + added) }
    }

    /// The next page of the feed, asked within three shelves of the end. A
    /// page with nothing new means the feed has looped: treat it as the end.
    func loadMore() {
        guard let token = continuation, !loadingMore, hasLoaded else { return }
        let current = generation
        loadingMore = true
        Task {
            if let feed = try? await InnerTube.shared.moreHome(token), current == generation {
                let existing = shelves
                // Each new page in the listener's order, below what is already up.
                let added = TasteProfile.shared.orderShelves(feed.shelves, keepFirst: false)
                    .withoutRepeats(of: existing)
                    .filter { seenTitles.insert($0.title.lowercased()).inserted }
                continuation = added.isEmpty ? nil : feed.continuation
                if !added.isEmpty { state = .success(existing + added) }
            }
            if current == generation { loadingMore = false }
        }
    }
}

struct HomeView: View {
    @StateObject private var feed = HomeFeedModel()
    @State private var showSettings = false
    @EnvironmentObject private var account: AccountStore

    @EnvironmentObject private var library: LibraryStore
    @ObservedObject private var topPicks = TopPicksModel.shared
    @State private var showMoods = false
    /// The year Home offers the Replay year story for (December only), once read.
    @State private var replayYear: ReplayYear?
    @State private var showYear = false
    @AppStorage(AppPrefs.hideRecents) private var hideRecents = false
    @AppStorage(AppPrefs.hideHomeVideos) private var hideHomeVideos = false
    @AppStorage(AppPrefs.hideTopPicks) private var hideTopPicks = false
    @AppStorage(AppPrefs.hideHomeMoods) private var hideHomeMoods = false
    @AppStorage(TasteSettings.enabledKey) private var recsEnabled = false

    private var feedFailed: Bool {
        if case .failure = feed.state { return true }
        return false
    }

    /// Only what Home draws: Top Picks reads the unfiltered feed.
    private func visible(_ shelves: [HomeShelf]) -> [HomeShelf] {
        var shelves = shelves
        if hideRecents { shelves.removeAll { $0.title == InnerTube.recentsTitle } }
        if hideHomeVideos { shelves = shelves.withoutVideos() }
        return shelves
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                HomeTitle(replayYear: replayYear) { showYear = true }
                if !account.isSignedIn {
                    SignInBanner { showSettings = true }
                        .padding(.bottom, 8)
                }
                if hideTopPicks {
                    EmptyView()
                } else if let picks = topPicks.picks, !picks.isEmpty {
                    TopPicksShelf(picks: picks, listenerName: account.session?.name)
                } else if topPicks.picks == nil && topPicks.loading {
                    TopPicksSkeleton()
                }
                // "Recommandations personnalisées": a mix per taste group.
                if recsEnabled { DailyMixShelf() }
                switch feed.state {
                case .loading:
                    if feed.recentlyPlayedLoading && !hideRecents { RecentlyPlayedSkeleton() }
                    FeedSkeleton()
                case .failure(let message):
                    MessageState(message: message, actionLabel: "Réessayer") { Task { await load() } }
                case .success(let all):
                    let shelves = visible(all)
                    if feed.recentlyPlayedLoading && !hideRecents { RecentlyPlayedSkeleton() }
                    ForEach(Array(shelves.enumerated()), id: \.element.id) { index, shelf in
                        // Find Your Mood follows the lead shelf, as on Apple Music's Home.
                        if index == 1 && !hideHomeMoods { FindYourMoodShelf { showMoods = true } }
                        ShelfSection(shelf: shelf, index: index)
                            .onAppear { if index >= shelves.count - 3 { feed.loadMore() } }
                    }
                    if feed.loadingMore { ShelfSkeleton(index: 0) }
                }
            }
            // The grey blocks give way to the shelves in a fade, not a cut.
            .animation(.easeInOut(duration: 0.3), value: feedPhase)
            .padding(.bottom, 8)
        }
        .background(Theme.background)
        .scrollContentBackground(.hidden)
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { showSettings = true } label: { AccountBadge(size: 30) }
                    .accessibilityLabel("Compte et réglages")
            }
        }
        .navigationDestination(isPresented: $showMoods) { MoodGridPage() }
        .fullScreenCover(isPresented: $showYear) {
            if let replayYear { ReplayYearStoriesView(year: replayYear) }
        }
        .task { await loadYear() }
        .sheet(isPresented: $showSettings, onDismiss: {
            NotificationCenter.default.post(name: Typo.settingsClosed, object: nil)
        }) { SettingsView() }
        .refreshable {
            loadTopPicks()
            await feed.refresh(signedIn: account.isSignedIn)
        }
        // Back online after a failed load: try again without being asked.
        .reloadOnReconnect(when: feedFailed) { await load() }
        .task {
            topPicks.restore(listener: TopPicksModel.listenerKey(account.session))
            if !feed.hasLoaded || feed.shelves.isEmpty { await load() }
        }
        // Signed in or out: the home is not the same one.
        .onChange(of: account.generation) { Task { await load() } }
        // Back in the foreground in a new hour of the clock: the next row.
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in
            loadTopPicks()
        }
        .browseDestinations()
        .miniPlayerInset()
    }

    private var feedPhase: Int {
        switch feed.state {
        case .loading: 0
        case .failure: 1
        case .success: 2
        }
    }

    private func load() async {
        // Top Picks reads the account's mixes off the first page when it is up.
        Task { @MainActor in
            for _ in 0..<16 where !feed.hasLoaded { try? await Task.sleep(for: .milliseconds(500)) }
            loadTopPicks()
        }
        await feed.load(signedIn: account.isSignedIn)
    }

    /// After Home has settled, the year this December's story tells, if anything was played in it.
    private func loadYear() async {
        guard let shown = ReplayYear.yearShown(Date()) else {
            replayYear = nil
            return
        }
        try? await Task.sleep(nanoseconds: 900_000_000)
        if Task.isCancelled { return }
        let year = await Task.detached(priority: .utility) { () -> ReplayYear? in
            let data = ListeningStats.shared.year(shown)
            return data.summary.isEmpty ? nil : ReplayYear(data)
        }.value
        replayYear = year
    }

    private func loadTopPicks() {
        topPicks.load(listener: TopPicksModel.listenerKey(account.session), shelves: feed.shelves,
                      local: TopPicksModel.localTaste(library))
    }
}

/// The account's photo, or a plain person icon when signed out.
struct AccountBadge: View {
    @EnvironmentObject private var account: AccountStore
    var size: CGFloat

    var body: some View {
        if let url = account.session?.photoURL {
            CachedAsyncImage(url: url) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                Image(systemName: "person.crop.circle.fill").resizable()
            }
            .frame(width: size, height: size)
            .clipShape(Circle())
        } else {
            Image(systemName: account.isSignedIn ? "person.crop.circle.fill" : "person.crop.circle")
                .font(.system(size: size * 0.75))
        }
    }
}

/// The BitChord mark at the head of Home (HomeTitle): the logo alone, set
/// at 90% of the 34pt display size.
struct HomeTitle: View {
    /// The year story's button beside the wordmark, or nil for none (ReplayYearButton).
    var replayYear: ReplayYear? = nil
    var onOpenYear: () -> Void = {}

    var body: some View {
        let height: CGFloat = 34 * 0.9
        HStack(spacing: 14) {
            BitChordMark()
                .fill(Theme.onBackground)
                .frame(width: height * BitChordMark.aspect, height: height)
                .accessibilityLabel("BitChord")
            if let replayYear {
                ReplayYearButton(year: replayYear.year,
                                 artworkURL: replayYear.data.summary.songs.first?.song.thumbnailURL,
                                 height: height * 0.68, action: onOpenYear)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.3), value: replayYear?.year)
        .padding(.bottom, 14)
        .padding(.horizontal, Theme.gutter)
        .padding(.vertical, 8)
    }
}
