import Foundation

struct Song: Identifiable, Hashable, Codable {
    var videoId: String
    var title: String
    var artist: String
    var album: String? = nil
    var thumbnailURL: URL? = nil
    var durationText: String? = nil
    var isVideo: Bool = false
    /// The first credited artist's channel, for "Go to artist".
    var artistId: String? = nil
    /// The album's browse id, for "Go to album".
    var albumId: String? = nil
    /// The row's id inside a playlist, needed to remove it from that playlist.
    var setVideoId: String? = nil
    /// Marked explicit by YouTube Music (optional so older saves still decode).
    var explicit: Bool? = nil

    var id: String { videoId }
    var isExplicit: Bool { explicit == true }

    /// "3:45" or "1:02:03" as seconds.
    var durationSeconds: Double? {
        guard let durationText else { return nil }
        let parts = durationText.split(separator: ":").compactMap { Double($0) }
        guard !parts.isEmpty, parts.count == durationText.split(separator: ":").count else { return nil }
        return parts.reduce(0) { $0 * 60 + $1 }
    }
}

/// A card or row on a shelf: something to play (videoId) or to open (browseId).
struct ShelfItem: Identifiable, Hashable {
    let id = UUID()
    var title: String
    var subtitle: String
    var thumbnailURL: URL?
    var videoId: String?
    var browseId: String?
    /// A music-video upload: drawn 16:9.
    var isVideo = false

    var isArtist: Bool { browseId?.hasPrefix("UC") == true }

    var song: Song? {
        videoId.map { Song(videoId: $0, title: title, artist: subtitle, thumbnailURL: thumbnailURL) }
    }
}

struct HomeShelf: Identifiable {
    let id = UUID()
    var title: String
    var strapline: String?
    var items: [ShelfItem]
    /// Rows (Quick picks, charts) rather than square cards.
    var isList: Bool

    enum Layout { case cards, list, video }

    /// The web player's rule (shelfLayoutFor in Models.kt).
    var layout: Layout {
        guard let first = items.first else { return .cards }
        if isList && first.videoId != nil { return .list }
        if title.trimmingCharacters(in: .whitespaces).caseInsensitiveCompare("Listen again") == .orderedSame { return .list }
        if items.filter(\.isVideo).count * 2 > items.count { return .video }
        return .cards
    }
}

/// An album, playlist, artist or mood page.
struct BrowsePage {
    var title: String
    var subtitle: String
    var thumbnailURL: URL?
    var songs: [Song]
    var shelves: [HomeShelf]
    /// Who made it (an album's artist, a playlist's author), when the header says.
    var credit: String? = nil
    /// "Album • 2024", "12 titres • 45 minutes".
    var meta: String = ""
    /// The header's description, for an About section.
    var about: String? = nil
    /// The playlist behind the page (VL… without the prefix, or an album's OLAK…).
    var playlistId: String? = nil
    /// The account owns this playlist: its rows can be removed, it can be renamed.
    var isEditable = false
    /// An artist page: whether the account is subscribed (nil when unknown).
    var subscribed: Bool? = nil
}

struct MoodItem: Identifiable, Hashable {
    let id = UUID()
    var title: String
    var browseId: String
    var params: String?
    var color: UInt32?
}

struct MoodSection: Identifiable {
    let id = UUID()
    var title: String
    var items: [MoodItem]
}

/// Where a tap on a card or mood leads.
struct BrowseRoute: Hashable {
    var browseId: String
    var params: String? = nil
    var title: String
}

enum SearchFilter: String, CaseIterable, Identifiable {
    case songs, albums, artists, playlists

    var id: String { rawValue }

    var label: String {
        switch self {
        case .songs: "Titres"
        case .albums: "Albums"
        case .artists: "Artistes"
        case .playlists: "Playlists"
        }
    }

    /// The filter YouTube Music's own search tabs send (same values as the Android app).
    var params: String {
        switch self {
        case .songs: "EgWKAQIIAWoKEAkQChAFEAMQBA=="
        case .albums: "EgWKAQIYAWoKEAkQChAFEAMQBA=="
        case .artists: "EgWKAQIgAWoKEAkQChAFEAMQBA=="
        case .playlists: "EgWKAQIoAWoKEAkQChAFEAMQBA=="
        }
    }
}
