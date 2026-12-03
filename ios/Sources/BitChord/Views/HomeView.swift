import SwiftUI

struct HomeView: View {
    @State private var shelves: [HomeShelf] = []
    @State private var isLoading = false
    @State private var error: String?
    @State private var showSettings = false
    @EnvironmentObject private var account: AccountStore

    @EnvironmentObject private var library: LibraryStore

    /// Top Picks: the listener's stations, the mood of the day, and the newest
    /// releases the feed offers (TopPicksShelf.kt).
    private var topPicks: [TopPick] {
        var picks: [TopPick] = []
        if !(library.history.isEmpty && library.liked.isEmpty) { picks.append(.personal) }
        picks.append(.mood(Mood.ofTheDay))
        let releases = shelves.flatMap(\.items)
            .filter { ($0.browseId ?? "").hasPrefix("MPRE") }
        var seen = Set<String>()
        for item in releases where seen.insert(item.browseId ?? "").inserted {
            picks.append(.release(item))
            if seen.count == 3 { break }
        }
        if library.liked.count + library.history.count > 3 { picks.append(.discovery) }
        return picks
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                Wordmark(height: 30)
                    .padding(.horizontal, Theme.gutter)
                    .padding(.top, 4)
                    .padding(.bottom, 18)
                if !account.isSignedIn {
                    SignInBanner { showSettings = true }
                        .padding(.bottom, 22)
                }
                if !shelves.isEmpty {
                    TopPicksShelf(picks: topPicks)
                }
                ForEach(Array(shelves.enumerated()), id: \.element.id) { index, shelf in
                    if index == 1 { FindYourMoodShelf() }
                    ShelfSection(shelf: shelf)
                }
            }
            .padding(.bottom, 8)
        }
        .scrollContentBackground(.hidden)
        .overlay { LoadingOverlay(isLoading: isLoading, error: error, isEmpty: shelves.isEmpty) { Task { await load() } } }
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { showSettings = true } label: { AccountBadge(size: 30) }
            }
        }
        .sheet(isPresented: $showSettings) { SettingsView() }
        .refreshable { await load() }
        .task { if shelves.isEmpty { await load() } }
        // Signed in or out: the home is not the same one.
        .onChange(of: account.generation) { Task { await load() } }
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

/// The invitation to sign in at the head of a guest's home (SignInBanner).
struct SignInBanner: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                BitChordMark().fill(.white)
                    .frame(width: 30 * BitChordMark.aspect, height: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Connecte-toi à YouTube Music").font(.system(size: 16, weight: .semibold))
                    Text("Ton accueil, tes playlists et tes mixes.").font(.system(size: 14)).opacity(0.85)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.system(size: 14, weight: .semibold)).opacity(0.7)
            }
            .foregroundStyle(.white)
            .padding(16)
            .background(
                ZStack {
                    LinearGradient(colors: [Color(argb: 0xFFF7334F), Color(argb: 0xFFFA6094), Color(argb: 0xFFEE213D)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                    FlowingLines(color: .white, period: 6).opacity(0.5)
                }
            )
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
        .padding(.horizontal, Theme.gutter)
    }
}
