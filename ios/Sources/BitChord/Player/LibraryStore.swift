import Foundation

/// The on-device library: liked songs and listening history.
/// (The YouTube Music account library comes with sign-in, later.)
@MainActor
final class LibraryStore: ObservableObject {
    static let shared = LibraryStore()

    @Published private(set) var liked: [Song] = []
    @Published private(set) var history: [Song] = []

    private init() {
        liked = Self.load("library.liked")
        history = Self.load("library.history")
    }

    func isLiked(_ song: Song) -> Bool {
        liked.contains { $0.videoId == song.videoId }
    }

    func toggleLike(_ song: Song) {
        let nowLiked = !isLiked(song)
        if nowLiked {
            liked.insert(song, at: 0)
        } else {
            liked.removeAll { $0.videoId == song.videoId }
        }
        Self.save(liked, "library.liked")
        // Signed in, the star is YouTube Music's like too (Android rates the track).
        if InnerTube.shared.session != nil {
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
