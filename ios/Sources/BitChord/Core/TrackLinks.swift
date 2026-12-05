import Foundation

/// Where the playing track's album and artist lead (the player's title and
/// artist lines). A track picked from a search, a shelf or a link can come
/// without its album or its artist's channel; YouTube Music's watch queue for
/// it carries both, and a search finds the album when even that does not.
enum TrackLinks {
    /// `song` with what its own row in a watch queue says about its album and
    /// artists, or failing that the row of its other cut (song or video).
    static func merge(_ song: Song, from rows: [Song]) -> Song {
        var out = song
        if let own = rows.first(where: { $0.videoId == song.videoId }) {
            if out.albumId == nil, let id = own.albumId {
                out.albumId = id
                out.album = out.album ?? own.album
            }
            if let id = own.artistId { out.artistId = id }
            if let refs = own.artists, refs.contains(where: { $0.browseId != nil }) { out.artists = refs }
        }
        if out.albumId == nil,
           let twin = rows.first(where: { $0.videoId != song.videoId && $0.albumId != nil && QueueBuilder.isSameRecording($0, song) }) {
            out.albumId = twin.albumId
            out.album = out.album ?? twin.album
            if out.artistId == nil { out.artistId = twin.artistId }
        }
        return out
    }

    /// The album and the artist's channel for `song`, looked for if missing.
    static func resolve(_ song: Song) async -> Song {
        guard song.albumId == nil || song.artistId == nil else { return song }
        var out = song
        if let rows = try? await InnerTube.shared.radio(videoId: song.videoId) {
            out = merge(song, from: rows)
        }
        if out.albumId == nil, let id = await albumFromSearch(out) {
            out.albumId = id.0
            out.album = out.album ?? id.1
        }
        return out
    }

    /// The album a search finds for the same recording.
    static func albumFromSearch(_ song: Song) async -> (String, String?)? {
        let query = "\(song.title) \(song.artist)".trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty, let hits = try? await InnerTube.shared.searchSongs(query) else { return nil }
        guard let hit = hits.first(where: { $0.albumId != nil && QueueBuilder.isSameRecording($0, song) }),
              let id = hit.albumId else { return nil }
        return (id, hit.album)
    }

    /// The album called `title` (by `artist`, when known): the search hit with
    /// that very name, else the first album found.
    static func albumNamed(_ title: String, artist: String?) async -> String? {
        let wanted = normalizedArtistName(title)
        let query = [title, artist ?? ""].joined(separator: " ").trimmingCharacters(in: .whitespaces)
        guard !wanted.isEmpty, let page = try? await InnerTube.shared.searchPage(query, filter: .albums) else { return nil }
        let albums = page.rows.compactMap { row -> BrowseItem? in
            guard case .browse(let item) = row, item.browseId.hasPrefix("MPRE") else { return nil }
            return item
        }
        return (albums.first { normalizedArtistName($0.title) == wanted } ?? albums.first)?.browseId
    }

    /// The channel of the artist called `name`: the search hit with that very
    /// name, else the first artist found.
    static func artistChannel(named name: String) async -> String? {
        let wanted = normalizedArtistName(name)
        guard !wanted.isEmpty, let page = try? await InnerTube.shared.searchPage(name, filter: .artists) else { return nil }
        let artists = page.rows.compactMap { row -> BrowseItem? in
            guard case .browse(let item) = row, item.browseId.hasPrefix("UC") else { return nil }
            return item
        }
        return (artists.first { normalizedArtistName($0.title) == wanted } ?? artists.first)?.browseId
    }
}
