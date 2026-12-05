import Foundation

/// A card pinned to the head of the Library (Spotify's "Épingler"), kept on
/// the phone: a playlist, an album, an artist or a podcast.
struct PinnedItem: Codable, Hashable {
    var title: String
    var subtitle: String
    var thumbnailURL: URL?
    var browseId: String?
    var videoId: String?

    init(_ item: ShelfItem) {
        title = item.title
        subtitle = item.subtitle
        thumbnailURL = item.thumbnailURL
        browseId = item.browseId
        videoId = item.videoId
    }

    var key: String { browseId ?? videoId ?? title }

    var shelfItem: ShelfItem {
        ShelfItem(title: title, subtitle: subtitle, thumbnailURL: thumbnailURL, videoId: videoId, browseId: browseId)
    }
}

@MainActor
final class LibraryPins: ObservableObject {
    static let shared = LibraryPins()
    static let maxPins = 12
    private static let storageKey = "library.pins"

    /// The most recently pinned first.
    @Published private(set) var items: [PinnedItem] = []

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.storageKey),
           let saved = try? JSONDecoder().decode([PinnedItem].self, from: data) {
            items = saved
        }
    }

    static func key(of item: ShelfItem) -> String { item.browseId ?? item.videoId ?? item.title }

    func isPinned(_ item: ShelfItem) -> Bool {
        let key = Self.key(of: item)
        return items.contains { $0.key == key }
    }

    func toggle(_ item: ShelfItem) {
        let key = Self.key(of: item)
        if let index = items.firstIndex(where: { $0.key == key }) {
            items.remove(at: index)
            Navigator.shared.show("Désépinglé")
        } else {
            items.insert(PinnedItem(item), at: 0)
            if items.count > Self.maxPins { items.removeLast(items.count - Self.maxPins) }
            Navigator.shared.show("Épinglé en haut de la bibliothèque")
        }
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(items) {
            UserDefaults.standard.set(data, forKey: Self.storageKey)
        }
    }
}
