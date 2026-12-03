import SwiftUI

struct HomeView: View {
    @State private var shelves: [HomeShelf] = []
    @State private var isLoading = false
    @State private var error: String?
    @State private var showSettings = false
    @EnvironmentObject private var account: AccountStore

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 30) {
                ForEach(shelves) { ShelfSection(shelf: $0) }
            }
            .padding(.vertical, 8)
        }
        .overlay { LoadingOverlay(isLoading: isLoading, error: error, isEmpty: shelves.isEmpty) { Task { await load() } } }
        .navigationTitle("Accueil")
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
