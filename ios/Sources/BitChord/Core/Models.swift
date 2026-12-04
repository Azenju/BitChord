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
    /// Every linked artist in the byline, each opening their own page.
    var artists: [ArtistRef]? = nil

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

extension Array where Element == HomeShelf {
    /// These shelves without their music videos, and without any shelf that leaves empty.
    func withoutVideos() -> [HomeShelf] {
        compactMap { shelf in
            if shelf.layout == .video { return nil }
            var copy = shelf
            copy.items = shelf.items.filter { !$0.isVideo }
            return copy.items.isEmpty ? nil : copy
        }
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
    /// What YouTube offers to round an owned playlist out, never folded into `songs`.
    var suggested: [Song] = []
    /// The token for the playlist's next hundred rows.
    var continuation: String? = nil
    /// An artist's "1,2 M abonnés" and "3,4 M auditeurs mensuels", as YouTube words them.
    var subscriberCountText: String? = nil
    var monthlyListeners: String? = nil
}

/// One page of a playlist's own rows and of its suggestions (PlaylistShelfPage).
struct PlaylistShelfPage {
    var songs: [Song]
    var suggested: [Song]
    var continuation: String?
}

struct MoodItem: Identifiable, Hashable {
    let id = UUID()
    var title: String
    var browseId: String
    var params: String?
    var color: UInt32?
    /// The first real cover from the playlists the category opens, filled in after the grid shows.
    var thumbnailURL: URL? = nil

    var key: String { "\(browseId)|\(params ?? "")" }
}

struct MoodSection: Identifiable {
    let id = UUID()
    var title: String
    var items: [MoodItem]
}

/// A page of the Home feed and the token for the next one, nil once exhausted (HomeFeed).
struct HomeFeed {
    var shelves: [HomeShelf]
    var continuation: String?
}

extension Array where Element == HomeShelf {
    /// These shelves without the ones that mostly repeat a shelf already shown
    /// (or one kept earlier in this list): 60% of the smaller one's pages in
    /// common (withoutRepeatsOf in Models.kt).
    func withoutRepeats(of existing: [HomeShelf]) -> [HomeShelf] {
        func keys(_ shelf: HomeShelf) -> Set<String> { Set(shelf.items.compactMap(\.browseId)) }
        var shown = existing
        return filter { shelf in
            let own = keys(shelf)
            let repeated = !own.isEmpty && shown.contains { other in
                let shared = keys(other).intersection(own).count
                return shared > 0 && Double(shared) >= 0.6 * Double(Swift.min(shelf.items.count, other.items.count))
            }
            if !repeated { shown.append(shelf) }
            return !repeated
        }
    }
}

/// Where a tap on a card or mood leads.
struct BrowseRoute: Hashable {
    var browseId: String
    var params: String? = nil
    var title: String
}

/// YouTube Music's search tabs, in the Android app's order (SearchFilter in Models.kt).
enum SearchFilter: String, CaseIterable, Identifiable {
    /// The mixed page: songs, artists, albums and playlists.
    case all, songs, videos, albums, artists, playlists, library
    /// Plain YouTube, not YouTube Music: uploads its catalogue does not list.
    /// Not in the Android app; asked for on iOS.
    case youtube

    var id: String { rawValue }

    var label: String {
        switch self {
        case .all: "Tout"
        case .songs: "Titres"
        case .videos: "Vidéos"
        case .albums: "Albums"
        case .artists: "Artistes"
        case .playlists: "Playlists"
        case .library: "Bibliothèque"
        case .youtube: "YouTube"
        }
    }

    /// The filter YouTube Music's own search tabs send (same values as the Android app).
    var params: String? {
        switch self {
        case .all: nil
        case .songs: "EgWKAQIIAWoKEAkQChAFEAMQBA=="
        case .videos: "EgWKAQIQAWoKEAkQChAFEAMQBA=="
        case .albums: "EgWKAQIYAWoKEAkQChAFEAMQBA=="
        case .artists: "EgWKAQIgAWoKEAkQChAFEAMQBA=="
        case .playlists: "EgWKAQIoAWoKEAkQChAFEAMQBA=="
        case .library: "agIYBA=="
        // YouTube's own "Type: Video" filter, so channels, playlists and Shorts stay out.
        case .youtube: "EgIQAQ=="
        }
    }

    /// The account's own library can only be searched signed in.
    var requiresAuth: Bool { self == .library }
}

/// What a search row opens (BrowseType).
enum BrowseType: String, Codable, Hashable {
    case album, artist, playlist, other

    init(pageType: String) {
        if pageType.contains("ALBUM") { self = .album }
        else if pageType.contains("ARTIST") { self = .artist }
        else if pageType.contains("PLAYLIST") { self = .playlist }
        else { self = .other }
    }
}

/// A search row that opens a page (BrowseItem).
struct BrowseItem: Hashable {
    var browseId: String
    var title: String
    var subtitle: String
    var thumbnailURL: URL?
    var type: BrowseType
}

/// One search row (SearchResult): the promoted song, a song, or a page.
enum SearchResult: Hashable {
    case topTrack(Song)
    case track(Song)
    case browse(BrowseItem)

    /// What two rows are the same by ("v:" a video, "b:" a page).
    var key: String {
        switch self {
        case .topTrack(let song), .track(let song): "v:\(song.videoId)"
        case .browse(let item): "b:\(item.browseId)"
        }
    }

    var song: Song? {
        switch self {
        case .topTrack(let song), .track(let song): song
        case .browse: nil
        }
    }
}

/// One page of search rows and the token for the next, if YouTube offers one.
struct SearchPage {
    var rows: [SearchResult]
    var continuation: String?
}
