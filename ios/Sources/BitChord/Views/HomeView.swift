import SwiftUI

struct HomeView: View {
    @State private var shelves: [HomeShelf] = []
    @State private var isLoading = false
    @State private var error: String?
    @State private var showSettings = false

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
                Button { showSettings = true } label: { Image(systemName: "person.crop.circle") }
            }
        }
        .sheet(isPresented: $showSettings) { SettingsView() }
        .refreshable { await load() }
        .task { if shelves.isEmpty { await load() } }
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
