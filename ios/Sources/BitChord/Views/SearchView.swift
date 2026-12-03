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

    @AppStorage("search.recent") private var recentStore = ""

    private var recent: [String] {
        recentStore.split(separator: "\n").map(String.init)
    }

    private var showingResults: Bool { !submitted.isEmpty && query == submitted }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if showingResults {
                    filterChips.padding(.vertical, 10)
                    if filter == .songs {
                        ForEach(Array(songs.enumerated()), id: \.offset) { _, song in
                            SongRow(song: song)
                                .padding(.horizontal, Theme.gutter)
                                .padding(.vertical, 4)
                                .contentShape(Rectangle())
                                .onTapGesture { player.startRadio(from: song, source: "Recherche") }
                                .contextMenu { SongMenuItems(song: song) }
                        }
                    } else {
                        ForEach(items) { item in
                            ShelfItemButton(item: item) { ItemRow(item: item).padding(.horizontal, Theme.gutter) }
                        }
                    }
                } else if !query.isEmpty {
                    ForEach(suggestions, id: \.self) { suggestion in
                        Button {
                            query = suggestion
                            submit()
                        } label: {
                            HStack(spacing: 14) {
                                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                                Text(suggestion).font(.system(size: 17)).lineLimit(1)
                                Spacer(minLength: 0)
                                Image(systemName: "arrow.up.left").font(.system(size: 13)).foregroundStyle(.tertiary)
                            }
                            .padding(.horizontal, Theme.gutter)
                            .frame(minHeight: 48)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        Divider().padding(.leading, Theme.gutter + 30)
                    }
                } else {
                    if !recent.isEmpty {
                        HStack {
                            Text("Recherches récentes").font(.system(size: 20, weight: .bold))
                            Spacer()
                            Button("Effacer") { recentStore = "" }
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(Theme.accent)
                        }
                        .padding(.horizontal, Theme.gutter)
                        .padding(.vertical, 10)
                        ForEach(recent, id: \.self) { term in
                            Button {
                                query = term
                                submit()
                            } label: {
                                HStack(spacing: 14) {
                                    Image(systemName: "clock.arrow.circlepath").foregroundStyle(.secondary)
                                    Text(term).font(.system(size: 17)).lineLimit(1)
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, Theme.gutter)
                                .frame(minHeight: 46)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                        Color.clear.frame(height: 16)
                    }
                    SectionHeader(title: "Trouve ton humeur")
                    MoodGrid()
                }
            }
            .padding(.bottom, 16)
        }
        .scrollDismissesKeyboard(.immediately)
        .overlay {
            if showingResults {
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

    /// The result kinds, as glass chips (SearchScreen.kt's filter row).
    private var filterChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(SearchFilter.allCases) { kind in
                    Button { filter = kind } label: {
                        Text(kind.label)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(filter == kind ? Color(uiColor: .systemBackground) : .primary)
                            .padding(.horizontal, 16)
                            .frame(height: 36)
                            .background { if filter == kind { Capsule().fill(.primary) } }
                    }
                    .buttonStyle(.plain)
                    .modifier(ChipGlass(selected: filter == kind))
                }
            }
            .padding(.horizontal, Theme.gutter)
        }
    }

    private struct ChipGlass: ViewModifier {
        let selected: Bool
        @ViewBuilder func body(content: Content) -> some View {
            if selected { content } else { content.glassCapsule(interactive: true) }
        }
    }

    private func remember(_ term: String) {
        var terms = recent.filter { $0.caseInsensitiveCompare(term) != .orderedSame }
        terms.insert(term, at: 0)
        recentStore = terms.prefix(12).joined(separator: "\n")
    }

    private func submit() {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        submitted = query
        remember(text)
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

/// Every mood as a two-column grid of tiles.
struct MoodGrid: View {
    @EnvironmentObject private var player: PlayerModel
    @State private var loading: String?

    var body: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 18) {
            ForEach(Mood.core + Mood.activities) { mood in
                Button { start(mood) } label: {
                    GeometryReader { geo in
                        MoodTile(mood: mood, loading: loading == mood.id, size: geo.size.width)
                    }
                    .aspectRatio(0.78, contentMode: .fit)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, Theme.gutter)
    }

    private func start(_ mood: Mood) {
        loading = mood.id
        Task {
            do { try await StationLauncher.mood(mood, player: player) } catch {
                player.errorMessage = "Impossible de lancer « \(mood.title) » : \(error.localizedDescription)"
            }
            loading = nil
        }
    }
}
