import SwiftUI

struct ExploreView: View {
    @State private var shelves: [HomeShelf] = []
    @State private var moods: [MoodSection] = []
    @State private var isLoading = false
    @State private var error: String?

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(shelves) { ShelfSection(shelf: $0) }
                ForEach(moods) { section in
                    VStack(alignment: .leading, spacing: 0) {
                        SectionHeader(title: section.title)
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                            ForEach(section.items) { mood in
                                NavigationLink(value: BrowseRoute(browseId: mood.browseId, params: mood.params, title: mood.title)) {
                                    GenreTile(mood: mood)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, Theme.gutter)
                    }
                    .padding(.bottom, 26)
                }
            }
            .padding(.vertical, 8)
        }
        .overlay { LoadingOverlay(isLoading: isLoading, error: error, isEmpty: shelves.isEmpty && moods.isEmpty) { Task { await load() } } }
        .navigationTitle("Explorer")
        .refreshable { await load() }
        .task { if shelves.isEmpty { await load() } }
        .browseDestinations()
        .miniPlayerInset()
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        async let explore = InnerTube.shared.explore()
        async let genres = InnerTube.shared.moods()
        do {
            shelves = try await explore
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
        moods = (try? await genres) ?? moods
    }
}

/// A genre or mood card (MoodGenreCard): its colour, its name, a few lines moving.
private struct GenreTile: View {
    let mood: MoodItem

    var body: some View {
        let tint = mood.color.map { Color(argb: $0) } ?? Theme.accent
        ZStack(alignment: .bottomLeading) {
            LinearGradient(colors: [tint, tint.opacity(0.75)], startPoint: .topLeading, endPoint: .bottomTrailing)
            Text(mood.title)
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(.white)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .padding(12)
        }
        .frame(height: 92)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}
