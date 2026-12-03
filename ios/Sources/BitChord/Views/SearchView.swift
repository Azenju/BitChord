import SwiftUI

struct SearchView: View {
    @EnvironmentObject private var player: PlayerModel
    @State private var query = ""
    @State private var submitted = ""
    @State private var filter: SearchFilter = .songs
    @State private var songs: [Song] = []
    @State private var items: [ShelfItem] = []
    @State private var suggestions: [String] = []
    @State private var isLoading = false
    @State private var error: String?

    var body: some View {
        List {
            if submitted.isEmpty || query != submitted {
                ForEach(suggestions, id: \.self) { suggestion in
                    Button {
                        query = suggestion
                        submit()
                    } label: {
                        Label(suggestion, systemImage: "magnifyingglass").foregroundStyle(.primary)
                    }
                }
            } else {
                Picker("Type", selection: $filter) {
                    ForEach(SearchFilter.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                .listRowSeparator(.hidden)

                if filter == .songs {
                    ForEach(Array(songs.enumerated()), id: \.offset) { _, song in
                        SongRow(song: song)
                            .onTapGesture { player.startRadio(from: song) }
                    }
                } else {
                    ForEach(items) { item in
                        ShelfItemButton(item: item) { ItemRow(item: item) }
                    }
                }
            }
        }
        .listStyle(.plain)
        .overlay {
            if !submitted.isEmpty, query == submitted {
                LoadingOverlay(isLoading: isLoading, error: error, isEmpty: songs.isEmpty && items.isEmpty) { submit() }
            }
        }
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Artistes, titres, albums…")
        .onSubmit(of: .search) { submit() }
        .onChange(of: filter) { submit() }
        .task(id: query) { await loadSuggestions() }
        .navigationTitle("Recherche")
        .browseDestinations()
        .miniPlayerInset()
    }

    private func submit() {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        submitted = query
        let filter = self.filter
        Task {
            isLoading = true
            defer { isLoading = false }
            do {
                if filter == .songs {
                    songs = try await InnerTube.shared.searchSongs(text)
                } else {
                    items = try await InnerTube.shared.searchItems(text, filter: filter)
                }
                error = nil
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private func loadSuggestions() async {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty, text != submitted else {
            if text.isEmpty { suggestions = [] }
            return
        }
        try? await Task.sleep(for: .milliseconds(250))
        guard !Task.isCancelled else { return }
        suggestions = (try? await InnerTube.shared.suggestions(text)) ?? []
    }
}
