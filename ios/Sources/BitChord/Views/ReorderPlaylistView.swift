import SwiftUI

/// Rearranges one of the account's playlists (ReorderPlaylistPage): every entry
/// with a handle to drag it by, on the playlist page's own colours, and nothing
/// sent until Save. Held here and saved as one edit, rather than a move at a
/// time while dragging, because a drag passes through a dozen positions on the
/// way to the one it was meant for.
struct ReorderPlaylistView: View {
    let route: BrowseRoute
    let title: String
    let palette: ArtPalette
    /// The new running order, once YouTube has it.
    let onSaved: ([Song]) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var original: [Song] = []
    @State private var order: [Song] = []
    @State private var loading = true
    @State private var failure: String?
    @State private var saving = false

    private var changed: Bool { order.map(\.reorderKey) != original.map(\.reorderKey) }

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle()
                .fill(Color.white.opacity(0.12))
                .frame(height: 0.5)
            content
        }
        .foregroundStyle(.white)
        .background(palette.base.ignoresSafeArea())
        .environment(\.colorScheme, .dark)
        .interactiveDismissDisabled(changed || saving)
        .task { await load() }
    }

    private var header: some View {
        HStack(spacing: 4) {
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 17, weight: .semibold))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Retour")
            VStack(alignment: .leading, spacing: 1) {
                Text("Réorganiser les titres")
                    .font(Typo.titleLarge)
                Text(title)
                    .font(Typo.bodyMedium)
                    .foregroundStyle(.white.opacity(0.65))
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            // The page's filled pill, white with dark text, as its Play is.
            let enabled = changed && !saving
            Button { save() } label: {
                ZStack {
                    if saving {
                        ProgressView().tint(.white)
                    } else {
                        Text("Enregistrer")
                    }
                }
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(enabled ? Color.black : Color.white.opacity(0.6))
                .padding(.horizontal, 18)
                .frame(height: 38)
                .background(enabled ? Color.white : Color.white.opacity(0.16), in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(!enabled)
        }
        .padding(.leading, 8)
        .padding(.trailing, 22)
        .padding(.vertical, 8)
    }

    @ViewBuilder private var content: some View {
        if loading {
            ProgressView()
                .tint(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 200)
            Spacer(minLength: 0)
        } else if let failure {
            Text(failure)
                .font(Typo.bodyMedium)
                .foregroundStyle(.white.opacity(0.65))
                .padding(.horizontal, 22)
                .padding(.vertical, 24)
                .frame(maxWidth: .infinity, alignment: .leading)
            Spacer(minLength: 0)
        } else {
            List {
                ForEach(order, id: \.reorderKey) { song in
                    row(song)
                        .listRowBackground(Color.clear)
                        .listRowSeparatorTint(Color.white.opacity(0.1))
                }
                .onMove { from, to in order.move(fromOffsets: from, toOffset: to) }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .environment(\.editMode, .constant(.active))
            .disabled(saving)
        }
    }

    private func row(_ song: Song) -> some View {
        HStack(spacing: 12) {
            Artwork(url: song.thumbnailURL, cornerRadius: 5)
                .frame(width: 48, height: 48)
            VStack(alignment: .leading, spacing: 2) {
                Text(song.title)
                    .font(Typo.bodyLarge)
                    .lineLimit(1)
                Text(song.artist)
                    .font(Typo.bodyMedium)
                    .foregroundStyle(.white.opacity(0.65))
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 2)
    }

    private func load() async {
        guard loading else { return }
        do {
            let entries = try await InnerTube.shared.playlistEntries(route)
            original = entries
            order = entries
        } catch {
            failure = error.localizedDescription
        }
        loading = false
    }

    private func save() {
        guard changed, !saving else { return }
        saving = true
        let id = route.browseId
        let current = original.compactMap(\.setVideoId)
        let target = order.compactMap(\.setVideoId)
        let result = order
        Task { @MainActor in
            do {
                try await InnerTube.shared.reorderPlaylist(id, current: current, target: target)
                Navigator.shared.show("Ordre de la playlist enregistré")
                onSaved(result)
                dismiss()
            } catch {
                saving = false
                Navigator.shared.show("Impossible d'enregistrer le nouvel ordre")
            }
        }
    }
}

private extension Song {
    /// A playlist can hold one track twice; its entries are told apart by set-video-id.
    var reorderKey: String { setVideoId ?? videoId }
}
