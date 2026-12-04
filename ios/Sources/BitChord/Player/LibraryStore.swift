import Foundation

/// A playlist kept on this phone only (LocalPlaylistStore): a Spotify import
/// made without a YouTube Music account, or one YouTube refused to create.
struct SavedPlaylist: Codable, Identifiable, Equatable {
    var id: String
    var title: String
    var songs: [Song]
}

/// The on-device library: liked songs, listening history, playlists kept here.
@MainActor
final class LibraryStore: ObservableObject {
    static let shared = LibraryStore()

    @Published private(set) var liked: [Song] = []
    @Published private(set) var history: [Song] = []
    @Published private(set) var playlists: [SavedPlaylist] = []

    private init() {
        liked = Self.load("library.liked")
        history = Self.load("library.history")
        if let data = UserDefaults.standard.data(forKey: "library.playlists"),
           let saved = try? JSONDecoder().decode([SavedPlaylist].self, from: data) {
            playlists = saved
        }
    }

    @discardableResult
    func savePlaylist(title: String, songs: [Song]) -> SavedPlaylist {
        let playlist = SavedPlaylist(id: UUID().uuidString, title: title, songs: songs)
        playlists.insert(playlist, at: 0)
        savePlaylists()
        return playlist
    }

    func deletePlaylist(_ id: String) {
        playlists.removeAll { $0.id == id }
        savePlaylists()
    }

    private func savePlaylists() {
        if let data = try? JSONEncoder().encode(playlists) { UserDefaults.standard.set(data, forKey: "library.playlists") }
    }

    func isLiked(_ song: Song) -> Bool {
        liked.contains { $0.videoId == song.videoId }
    }

    func toggleLike(_ song: Song) {
        let nowLiked = !isLiked(song)
        if nowLiked {
            liked.insert(song, at: 0)
            TasteProfile.shared.learn(.liked, song: song)
        } else {
            liked.removeAll { $0.videoId == song.videoId }
        }
        Self.save(liked, "library.liked")
        // Signed in, the star is YouTube Music's like too (Android rates the track).
        if InnerTube.shared.session != nil, !LocalLibrary.isLocal(song.videoId) {
            Task {
                do {
                    try await InnerTube.shared.rate(videoId: song.videoId, nowLiked ? .like : .indifferent)
                } catch {
                    Navigator.shared.show("YouTube Music : \(error.localizedDescription)")
                }
            }
        }
    }

    func recordPlay(_ song: Song) {
        history.removeAll { $0.videoId == song.videoId }
        history.insert(song, at: 0)
        if history.count > 300 { history.removeLast(history.count - 300) }
        Self.save(history, "library.history")
    }

    func clearHistory() {
        history = []
        Self.save(history, "library.history")
    }

    private static func load(_ key: String) -> [Song] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let songs = try? JSONDecoder().decode([Song].self, from: data) else { return [] }
        return songs
    }

    private static func save(_ songs: [Song], _ key: String) {
        if let data = try? JSONEncoder().encode(songs) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}
