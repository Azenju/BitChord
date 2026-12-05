import SwiftUI

/// App-wide requests a menu can't carry out where it stands: open a page in the
/// current tab, pick a playlist for a song, show a short notice
/// (QueueActionNotice.kt).
@MainActor
final class Navigator: ObservableObject {
    static let shared = Navigator()

    struct PlaylistTarget: Identifiable {
        let id = UUID()
        let songs: [Song]
        /// Asked from the player, which presents the picker itself.
        let fromPlayer: Bool
    }

    struct SongInfoTarget: Identifiable {
        let id = UUID()
        let song: Song
        let fromPlayer: Bool
        /// "Pourquoi ce titre ?" rather than the track's information.
        var why = false
    }

    @Published var request: BrowseRoute?
    @Published var playlistTarget: PlaylistTarget?
    @Published var songInfo: SongInfoTarget?
    /// A party invite opened from a link, for Listen Together to confirm.
    @Published var partyInvite: PartyInvite?
    @Published private(set) var notice: String?
    private var noticeTask: Task<Void, Never>?

    func open(_ route: BrowseRoute) { request = route }

    /// The track's album, looked for first if the track came without it.
    func openAlbum(of song: Song) {
        if let id = song.albumId { return open(BrowseRoute(browseId: id, title: song.album ?? song.title)) }
        Task {
            if let found = await TrackLinks.albumFromSearch(song) {
                open(BrowseRoute(browseId: found.0, title: found.1 ?? song.album ?? song.title))
            } else {
                show("Album introuvable pour ce titre")
            }
        }
    }

    /// An album known only by its name (Replay's charts), found by a search.
    func openAlbum(named title: String, artist: String?, id: String?) {
        if let id { return open(BrowseRoute(browseId: id, title: title)) }
        Task {
            if let found = await TrackLinks.albumNamed(title, artist: artist) {
                open(BrowseRoute(browseId: found, title: title))
            } else {
                show("Album introuvable")
            }
        }
    }

    /// An artist's page, by its channel, or found by name when there is none.
    func openArtist(_ name: String, id: String?) {
        if let id { return open(BrowseRoute(browseId: id, title: name)) }
        Task {
            if let found = await TrackLinks.artistChannel(named: name) {
                open(BrowseRoute(browseId: found, title: name))
            } else {
                show("Page de l'artiste introuvable")
            }
        }
    }

    func show(_ text: String) {
        noticeTask?.cancel()
        withAnimation(.spring(duration: 0.35)) { notice = text }
        noticeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.2))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.3)) { self?.notice = nil }
        }
    }

    /// Runs an account action and reports how it went.
    func perform(_ success: String, _ action: @escaping () async throws -> Void) {
        Task {
            do {
                try await action()
                show(success)
            } catch {
                show(error.localizedDescription)
            }
        }
    }
}

private struct InPlayerKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// Inside the full player, whose sheet hides everything presented behind it.
    var inPlayer: Bool {
        get { self[InPlayerKey.self] }
        set { self[InPlayerKey.self] = newValue }
    }
}

/// The notice capsule, floating near the top.
struct NoticeOverlay: View {
    @ObservedObject private var navigator = Navigator.shared

    var body: some View {
        VStack {
            if let notice = navigator.notice {
                Text(notice)
                    .font(.system(size: 15, weight: .semibold))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 11)
                    .glassCapsule()
                    .padding(.top, 8)
                    .padding(.horizontal, 24)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
            Spacer()
        }
        .allowsHitTesting(false)
    }
}

/// "Add to a playlist" (PlaylistPickerSheet.kt): a new playlist, then the account's own.
struct PlaylistPickerSheet: View {
    let target: Navigator.PlaylistTarget
    @Environment(\.dismiss) private var dismiss
    @State private var playlists: [ShelfItem] = []
    @State private var loading = true
    @State private var error: String?
    @State private var naming = false
    @State private var newName = ""

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button {
                        newName = target.songs.count == 1 ? target.songs[0].title : ""
                        naming = true
                    } label: {
                        Label("Nouvelle playlist", systemImage: "plus")
                            .foregroundStyle(Theme.accent)
                    }
                }
                Section {
                    ForEach(playlists) { item in
                        Button { add(to: item) } label: {
                            HStack(spacing: 12) {
                                Artwork(url: item.thumbnailURL, cornerRadius: 8).frame(width: 48, height: 48)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(item.title).lineLimit(1)
                                    Text(item.subtitle).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                } footer: {
                    if let error { Text(error) }
                }
            }
            .overlay { if loading { ProgressView() } }
            .navigationTitle("Ajouter à une playlist")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annuler") { dismiss() } }
            }
            .alert("Nouvelle playlist", isPresented: $naming) {
                TextField("Nom", text: $newName)
                Button("Créer") { create() }
                Button("Annuler", role: .cancel) {}
            } message: {
                Text("Elle sera privée, sur ton compte YouTube Music.")
            }
            .task { await load() }
        }
        .presentationDetents([.medium, .large])
    }

    private var ids: [String] { target.songs.map(\.videoId) }

    /// A track or two filed by hand says something; a whole album copied over does not.
    private func learnPlaylisted() {
        guard target.songs.count <= 3 else { return }
        for song in target.songs { TasteProfile.shared.learn(.playlisted, song: song) }
    }

    private func load() async {
        defer { loading = false }
        do {
            playlists = try await InnerTube.shared.ownPlaylists()
        } catch {
            self.error = "Connecte-toi à YouTube Music pour utiliser tes playlists. (\(error.localizedDescription))"
        }
    }

    private func add(to item: ShelfItem) {
        guard let id = item.browseId else { return }
        let songs = ids
        learnPlaylisted()
        dismiss()
        Navigator.shared.perform("Ajouté à « \(item.title) »") {
            try await InnerTube.shared.addToPlaylist(id, videoIds: songs)
        }
    }

    private func create() {
        let name = newName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        let songs = ids
        learnPlaylisted()
        dismiss()
        Navigator.shared.perform("Playlist « \(name) » créée") {
            _ = try await InnerTube.shared.createPlaylist(title: name, videoIds: songs)
        }
    }
}
