import Foundation

/// Something tapped in search: a track, album, artist or playlist, kept with
/// its art so the recents draw at once and a tap goes straight back to it
/// (SearchHistoryEntity.kt).
struct SearchHistoryEntry: Codable, Hashable, Identifiable {
    enum EntityType: String, Codable {
        case track = "TRACK", album = "ALBUM", artist = "ARTIST", playlist = "PLAYLIST"
        /// A page that opens rather than plays, such as a podcast show.
        case other = "OTHER"
    }

    /// The video id of a track, the browse id of a page; "q:<term>" for a bare query.
    var id: String
    var title: String
    var subtitle: String
    var artworkURL: URL?
    var entityType: EntityType
    var timestamp: Double = Date().timeIntervalSince1970

    init(id: String, title: String, subtitle: String, artworkURL: URL?, entityType: EntityType) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.artworkURL = artworkURL
        self.entityType = entityType
    }

    init(song: Song) {
        self.init(id: song.videoId, title: song.title, subtitle: song.artist,
                  artworkURL: song.thumbnailURL, entityType: .track)
    }

    init(item: BrowseItem) {
        let type: EntityType = switch item.type {
        case .album: .album
        case .artist: .artist
        case .playlist: .playlist
        case .other: .other
        }
        self.init(id: item.browseId, title: item.title, subtitle: item.subtitle,
                  artworkURL: item.thumbnailURL, entityType: type)
    }

    /// The raw query an entry stands for, when it is one.
    var query: String? { id.hasPrefix("q:") ? String(id.dropFirst(2)) : nil }

    /// The track this entry plays, or nil when it isn't one (toSong).
    var song: Song? {
        guard entityType == .track, query == nil else { return nil }
        return Song(videoId: id, title: title, artist: subtitle, thumbnailURL: artworkURL)
    }

    /// A show filed as a track by an older build (withCorrectedType).
    var corrected: SearchHistoryEntry {
        guard entityType == .track, id.hasPrefix("MPSPP") else { return self }
        var copy = self
        copy.entityType = .other
        return copy
    }
}

/// The recents list's rules (SearchHistory.kt): newest first, one entry per
/// id whatever its case, twenty at most.
enum SearchHistoryList {
    static let maxEntries = 20

    static func recording(_ entry: SearchHistoryEntry, in list: [SearchHistoryEntry]) -> [SearchHistoryEntry] {
        Array(([entry] + removing(entry.id, from: list)).prefix(maxEntries))
    }

    static func removing(_ id: String, from list: [SearchHistoryEntry]) -> [SearchHistoryEntry] {
        list.filter { $0.id.caseInsensitiveCompare(id) != .orderedSame }
    }

    static func decode(_ data: Data?) -> [SearchHistoryEntry] {
        guard let data, let list = try? JSONDecoder().decode([SearchHistoryEntry].self, from: data) else { return [] }
        return list.map(\.corrected)
    }

    static func encode(_ list: [SearchHistoryEntry]) -> Data? {
        try? JSONEncoder().encode(list)
    }
}
