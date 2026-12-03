import SwiftUI

struct HomeView: View {
    @State private var shelves: [HomeShelf] = []
    @State private var isLoading = false
    @State private var error: String?
    @State private var showSettings = false
    @EnvironmentObject private var account: AccountStore

    @EnvironmentObject private var library: LibraryStore
    @ObservedObject private var topPicks = TopPicksModel.shared
    @State private var showMoods = false

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                HomeTitle()
                if !account.isSignedIn {
                    SignInBanner { showSettings = true }
                        .padding(.bottom, 8)
                }
                if let picks = topPicks.picks, !picks.isEmpty {
                    TopPicksShelf(picks: picks, listenerName: account.session?.name)
                } else if topPicks.picks == nil && topPicks.loading {
                    TopPicksSkeleton()
                }
                if shelves.isEmpty && error == nil {
                    FeedSkeleton()
                } else if shelves.isEmpty, let error {
                    MessageState(message: error, actionLabel: "Réessayer") { Task { await load() } }
                } else {
                    ForEach(Array(shelves.enumerated()), id: \.element.id) { index, shelf in
                        if index == 1 { FindYourMoodShelf { showMoods = true } }
                        ShelfSection(shelf: shelf, index: index)
                    }
                }
            }
            .padding(.bottom, 8)
        }
        .background(Theme.background)
        .scrollContentBackground(.hidden)
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { showSettings = true } label: { AccountBadge(size: 30) }
            }
        }
        .navigationDestination(isPresented: $showMoods) { MoodGridPage() }
        .sheet(isPresented: $showSettings) { SettingsView() }
        .refreshable { await load() }
        .task {
            topPicks.restore(listener: TopPicksModel.listenerKey(account.session))
            if shelves.isEmpty { await load() }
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

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            shelves = try await InnerTube.shared.home()
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
        loadTopPicks()
    }

    private func loadTopPicks() {
        topPicks.load(listener: TopPicksModel.listenerKey(account.session), shelves: shelves,
                      local: TopPicksModel.localTaste(library))
    }
}

/// The account's photo, or a plain person icon when signed out.
struct AccountBadge: View {
    @EnvironmentObject private var account: AccountStore
    var size: CGFloat

    var body: some View {
        if let url = account.session?.photoURL {
            AsyncImage(url: url) { image in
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
    var body: some View {
        let height: CGFloat = 34 * 0.9
        BitChordMark()
            .fill(Theme.onBackground)
            .frame(width: height * BitChordMark.aspect, height: height)
            .padding(.bottom, 14)
            .padding(.horizontal, Theme.gutter)
            .padding(.vertical, 8)
            .accessibilityLabel("BitChord")
    }
}
