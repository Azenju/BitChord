import SwiftUI

struct ExploreView: View {
    @State private var shelves: [HomeShelf] = []
    @State private var moods: [MoodSection] = []
    @State private var isLoading = false
    @State private var error: String?

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 30) {
                ForEach(shelves) { ShelfSection(shelf: $0) }
                ForEach(moods) { section in
                    VStack(alignment: .leading, spacing: 12) {
                        Text(section.title).font(.title2.bold()).padding(.horizontal, Theme.gutter)
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                            ForEach(section.items) { mood in
                                NavigationLink(value: BrowseRoute(browseId: mood.browseId, params: mood.params, title: mood.title)) {
                                    MoodTile(mood: mood)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, Theme.gutter)
                    }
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

private struct MoodTile: View {
    let mood: MoodItem

    var body: some View {
        let tint = mood.color.map { Color(argb: $0) } ?? Theme.accent
        HStack(spacing: 0) {
            Rectangle().fill(tint).frame(width: 6)
            Text(mood.title)
                .font(.subheadline.weight(.semibold))
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .padding(.horizontal, 12)
            Spacer(minLength: 0)
        }
        .frame(height: 56)
        .background(tint.opacity(0.18))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}
