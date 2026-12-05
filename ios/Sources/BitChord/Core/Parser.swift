import Foundation

/// Reads YouTube Music's renderers into the app's models. Ported from the
/// Android app's `InnertubeParser.kt`, keeping only what the iOS screens use so far.
enum Parser {
    // MARK: Small helpers

    private static let durationPattern = #"^\d{1,2}(:\d{2}){1,2}$"#
    private static let typeWords: Set<String> = [
        "song", "video", "episode", "album", "single", "ep", "playlist", "artist",
        "titre", "chanson", "vidéo", "épisode", "artiste",
    ]
    private static let tallyWords = ["views", "plays", "vues", "lectures", "écoutes"]

    static func isDuration(_ text: String) -> Bool {
        text.range(of: durationPattern, options: .regularExpression) != nil
    }

    private static func isTally(_ text: String) -> Bool {
        let lower = text.lowercased()
        return tallyWords.contains { lower.contains($0) }
    }

    /// The largest thumbnail, asked of Google's image server at a useful size.
    static func bestThumbnail(_ thumbnails: [JSON], size: Int = 544) -> URL? {
        guard var url = thumbnails.last?.s("url") else { return nil }
        if url.hasPrefix("//") { url = "https:" + url }
        if url.contains("googleusercontent.com") || url.contains("ggpht.com"),
           let range = url.range(of: #"=w\d+-h\d+"#, options: .regularExpression) {
            url.replaceSubrange(range, with: "=w\(size)-h\(size)")
        }
        return URL(string: url)
    }

    private static func thumbnails(of renderer: JSON) -> [JSON] {
        renderer.o("thumbnail")?.o("musicThumbnailRenderer")?.o("thumbnail")?.a("thumbnails")
            ?? renderer.o("thumbnailRenderer")?.o("musicThumbnailRenderer")?.o("thumbnail")?.a("thumbnails")
            ?? []
    }

    private static func flexColumns(_ renderer: JSON) -> [JSON] {
        renderer.a("flexColumns").map { $0.o("musicResponsiveListItemFlexColumnRenderer")?.o("text") ?? [:] }
    }

    // MARK: Songs

    /// The linked runs of a byline as credits; nil when there are none.
    private static func artistRefs(_ runs: [JSON]) -> [ArtistRef]? {
        let refs = runs.compactMap { run in run.s("text").map { ArtistRef(name: $0, browseId: run.browseId) } }
        return refs.isEmpty ? nil : refs
    }

    /// One `musicResponsiveListItemRenderer` row as a playable song.
    static func song(
        from renderer: JSON,
        fallbackArtist: String? = nil,
        fallbackArtistId: String? = nil,
        fallbackThumbnail: URL? = nil
    ) -> Song? {
        let videoId = renderer.o("playlistItemData")?.s("videoId")
            ?? renderer.o("overlay")?.o("musicItemThumbnailOverlayRenderer")?.o("content")?
            .o("musicPlayButtonRenderer")?.o("playNavigationEndpoint")?.o("watchEndpoint")?.s("videoId")
        guard let videoId else { return nil }

        let columns = flexColumns(renderer)
        guard let title = columns.first?.runsText, !title.isEmpty else { return nil }

        let subtitleRuns = columns.count > 1 ? columns[1].a("runs") : []
        let parts = subtitleRuns.compactMap { $0.s("text") }.joined()
            .components(separatedBy: " • ")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }

        let allRuns = columns.flatMap { $0.a("runs") }
        let linkedRuns = subtitleRuns.filter { run in
            guard let id = run.browseId else { return false }
            return id.hasPrefix("UC") || id.hasPrefix("FEmusic_library_privately_owned_artist")
        }
        let linkedArtists = linkedRuns.compactMap { $0.s("text") }
        let albumRun = allRuns.first { $0.browseId?.hasPrefix("MPRE") == true }
        let album = albumRun?.s("text")
        let artistId = subtitleRuns.first { $0.browseId?.hasPrefix("UC") == true }?.browseId

        let fixedDuration = renderer.a("fixedColumns").lazy
            .compactMap { $0.o("musicResponsiveListItemFixedColumnRenderer")?.o("text")?.runsText }
            .first(where: isDuration)
        let duration = parts.last(where: isDuration) ?? fixedDuration

        let rowType = parts.first { typeWords.contains($0.lowercased()) }?.lowercased()
        let plainArtist = parts.first {
            !isDuration($0) && !typeWords.contains($0.lowercased()) && !isTally($0)
        }
        let artist = linkedArtists.isEmpty
            ? (plainArtist ?? fallbackArtist ?? "Artiste inconnu")
            : linkedArtists.joined(separator: ", ")

        let thumbs = thumbnails(of: renderer)
        let isWide: Bool = {
            guard let last = thumbs.last, let w = last.int("width"), let h = last.int("height"), h > 0 else { return false }
            return w != h
        }()

        return Song(
            videoId: videoId,
            title: title,
            artist: artist,
            album: album,
            thumbnailURL: bestThumbnail(thumbs) ?? fallbackThumbnail,
            durationText: duration,
            isVideo: rowType == "video" || rowType == "vidéo" || isWide,
            artistId: artistId ?? (linkedArtists.isEmpty && plainArtist == nil ? fallbackArtistId : nil),
            albumId: albumRun?.browseId,
            setVideoId: renderer.o("playlistItemData")?.s("playlistSetVideoId"),
            explicit: JSONWalk.collect(renderer, "musicInlineBadgeRenderer")
                .contains { $0.o("icon")?.s("iconType") == "MUSIC_EXPLICIT_BADGE" } ? true : nil,
            artists: artistRefs(linkedRuns)
        )
    }

    /// Every song row in a response (search results, album and playlist pages).
    static func songs(_ root: Any, fallbackArtist: String? = nil, fallbackThumbnail: URL? = nil) -> [Song] {
        var seen = Set<String>()
        return JSONWalk.collect(root, "musicResponsiveListItemRenderer")
            .compactMap { song(from: $0, fallbackArtist: fallbackArtist, fallbackThumbnail: fallbackThumbnail) }
            .filter { seen.insert($0.videoId).inserted }
    }

    // MARK: Cards

    static func twoRowItem(_ renderer: JSON?) -> ShelfItem? {
        guard let renderer else { return nil }
        let title = renderer.o("title")?.runsText ?? ""
        guard !title.isEmpty else { return nil }
        let endpoint = renderer.o("navigationEndpoint")
        let browseId = endpoint?.o("browseEndpoint")?.s("browseId")
        let videoId = endpoint?.o("watchEndpoint")?.s("videoId")
            ?? (browseId?.hasPrefix("MPED") == true ? String(browseId!.dropFirst(4)) : nil)
        let resolvedBrowseId = browseId?.hasPrefix("MPED") == true ? nil : browseId
        guard videoId != nil || resolvedBrowseId != nil else { return nil }
        let thumbs = thumbnails(of: renderer)
        // A playable card with widescreen art is a music-video upload.
        let wide = thumbs.first.map { ($0.int("width") ?? 0) != ($0.int("height") ?? 0) } ?? false
        let isVideo = resolvedBrowseId == nil && videoId != nil
            && (wide || (renderer.s("aspectRatio") ?? "").contains("16_9"))
        return ShelfItem(
            title: title,
            subtitle: renderer.o("subtitle")?.runsText ?? "",
            thumbnailURL: bestThumbnail(thumbs),
            videoId: videoId,
            browseId: resolvedBrowseId,
            isVideo: isVideo
        )
    }

    /// A list row that opens a page (artist, album, playlist search results).
    static func browseItem(_ renderer: JSON?) -> ShelfItem? {
        guard let renderer, let browseId = renderer.browseId else { return nil }
        let columns = flexColumns(renderer)
        guard let title = columns.first?.runsText, !title.isEmpty else { return nil }
        return ShelfItem(
            title: title,
            subtitle: columns.count > 1 ? columns[1].runsText : "",
            thumbnailURL: bestThumbnail(thumbnails(of: renderer)),
            videoId: nil,
            browseId: browseId
        )
    }

    static func browseItems(_ root: Any) -> [ShelfItem] {
        JSONWalk.collect(root, "musicResponsiveListItemRenderer").compactMap(browseItem)
    }

    // MARK: Search (parseSearchPage in InnertubeParser.kt)

    /// A playlist or album billed as a video compilation: its rows would all be dropped.
    private static let videoWord = #"(?i)\bvideos?\b"#

    private static func mentionsVideos(_ text: String) -> Bool {
        text.range(of: videoWord, options: .regularExpression) != nil
    }

    private static func pageType(_ endpoint: JSON?) -> String {
        endpoint?.o("browseEndpointContextSupportedConfigs")?.o("browseEndpointContextMusicConfig")?.s("pageType") ?? ""
    }

    /// One page of search results. The All tab's promoted card comes first,
    /// then the rows in order; a row is read as a page before a song, since an
    /// album row also carries a "play album" id. Music videos are kept only on
    /// the Videos tab, and are the only thing kept there.
    static func searchPage(_ root: JSON, includeVideos: Bool = false) -> SearchPage {
        var cards: [JSON] = []
        var rows: [(renderer: JSON, artist: String?, artistId: String?)] = []
        // Android walks the tree twice and matches card rows by identity; one
        // walk that carries the card's credit down is the same thing.
        func walk(_ node: Any, credit: (String, String?)?) {
            if let dict = node as? JSON {
                if let row = dict["musicResponsiveListItemRenderer"] as? JSON {
                    rows.append((row, credit?.0, credit?.1))
                }
                for (key, value) in dict {
                    if key == "musicCardShelfRenderer", let card = value as? JSON {
                        cards.append(card)
                        walk(card, credit: includeVideos ? nil : cardShelfCredit(card))
                    } else {
                        walk(value, credit: credit)
                    }
                }
            } else if let array = node as? [Any] {
                for element in array { walk(element, credit: credit) }
            }
        }
        walk(root, credit: nil)

        var seen = Set<String>()
        var out: [SearchResult] = []
        if !includeVideos {
            for card in cards {
                if let song = cardShelfSong(card) {
                    if !song.isVideo, seen.insert("v:\(song.videoId)").inserted { out.append(.topTrack(song)) }
                } else if let item = cardShelfBrowse(card) {
                    if seen.insert("b:\(item.browseId)").inserted { out.append(.browse(item)) }
                }
            }
        }
        for row in rows {
            if let item = searchBrowseItem(row.renderer) {
                if seen.insert("b:\(item.browseId)").inserted { out.append(.browse(item)) }
            } else if let song = Parser.song(from: row.renderer, fallbackArtist: row.artist, fallbackArtistId: row.artistId),
                      song.isVideo == includeVideos,
                      seen.insert("v:\(song.videoId)").inserted {
                out.append(.track(song))
            }
        }
        return SearchPage(rows: out, continuation: continuationToken(root))
    }

    /// The videos of a plain YouTube search (WEB client), in page order:
    /// the classic `videoRenderer` and the newer `lockupViewModel`. Every row
    /// is a video; a channel's " - Topic" suffix is dropped from the credit.
    static func youtubeSearch(_ root: JSON) -> SearchPage {
        var seen = Set<String>()
        var out: [SearchResult] = []
        func add(_ song: Song?) {
            guard let song, seen.insert("v:\(song.videoId)").inserted else { return }
            out.append(.track(song))
        }
        func walk(_ node: Any) {
            if let dict = node as? JSON {
                if let video = dict["videoRenderer"] as? JSON { add(webVideo(video)); return }
                if let lockup = dict["lockupViewModel"] as? JSON { add(webLockup(lockup)); return }
                // Shorts and "people also watched" carousels are not what was searched.
                for (key, value) in dict where key != "reelShelfRenderer" && key != "shelfRenderer" { walk(value) }
            } else if let array = node as? [Any] {
                for element in array { walk(element) }
            }
        }
        walk(root)
        return SearchPage(rows: out, continuation: continuationToken(root))
    }

    static func webChannelName(_ name: String) -> String {
        name.hasSuffix(" - Topic") ? String(name.dropLast(8)) : name
    }

    private static func webThumbnail(_ thumbnails: [JSON], _ videoId: String) -> URL? {
        let best = thumbnails.max { ($0.int("width") ?? 0) < ($1.int("width") ?? 0) }?.s("url")
        return URL(string: best.map { $0.components(separatedBy: "?").first ?? $0 } ?? "https://i.ytimg.com/vi/\(videoId)/hqdefault.jpg")
    }

    static func webVideo(_ video: JSON) -> Song? {
        guard let id = video.s("videoId"), !id.isEmpty,
              let title = video.o("title")?.runsText, !title.isEmpty else { return nil }
        // A live stream has no length and nothing to loop or queue after.
        guard let length = video.o("lengthText")?.runsText, !length.isEmpty else { return nil }
        let owner = video.o("ownerText") ?? video.o("longBylineText") ?? video.o("shortBylineText")
        let channel = owner?.a("runs").first
        return Song(
            videoId: id,
            title: title,
            artist: webChannelName(channel?.s("text") ?? "YouTube"),
            thumbnailURL: webThumbnail(video.o("thumbnail")?.a("thumbnails") ?? [], id),
            durationText: length,
            isVideo: true,
            artistId: channel?.o("navigationEndpoint")?.o("browseEndpoint")?.s("browseId")
        )
    }

    static func webLockup(_ lockup: JSON) -> Song? {
        guard lockup.s("contentType") == "LOCKUP_CONTENT_TYPE_VIDEO",
              let id = lockup.s("contentId"), !id.isEmpty else { return nil }
        let metadata = lockup.o("metadata")?.o("lockupMetadataViewModel")
        guard let title = metadata?.o("title")?.s("content"), !title.isEmpty else { return nil }
        let parts = metadata?.o("metadata")?.o("contentMetadataViewModel")?.a("metadataRows")
            .flatMap { $0.a("metadataParts") } ?? []
        let channel = parts.first?.o("text")?.s("content")
        let image = lockup.o("contentImage")?.o("thumbnailViewModel")
        let badges = deep(image ?? [:], "thumbnailBadgeViewModel").compactMap { $0.s("text") }
        guard let length = badges.first(where: { $0.contains(":") }) else { return nil }
        return Song(
            videoId: id,
            title: title,
            artist: webChannelName(channel ?? "YouTube"),
            thumbnailURL: webThumbnail(image?.o("image")?.a("sources") ?? [], id),
            durationText: length,
            isVideo: true
        )
    }

    /// A result row that opens a page (parseBrowseItem).
    static func searchBrowseItem(_ renderer: JSON) -> BrowseItem? {
        guard let endpoint = renderer.o("navigationEndpoint")?.o("browseEndpoint"),
              let browseId = endpoint.s("browseId") else { return nil }
        let columns = flexColumns(renderer)
        guard let title = columns.first?.runsText, !title.isEmpty else { return nil }
        let subtitle = columns.count > 1 ? columns[1].runsText : ""
        if mentionsVideos(title) || mentionsVideos(subtitle) { return nil }
        return BrowseItem(
            browseId: browseId,
            title: title,
            subtitle: subtitle,
            thumbnailURL: bestThumbnail(thumbnails(of: renderer)),
            type: BrowseType(pageType: pageType(endpoint))
        )
    }

    /// The promoted song at the top of the All tab: its id and credits sit on
    /// the card itself (parseCardShelfSong).
    static func cardShelfSong(_ card: JSON) -> Song? {
        guard let videoId = card.o("onTap")?.o("watchEndpoint")?.s("videoId") else { return nil }
        let title = card.o("title")?.runsText ?? ""
        guard !title.isEmpty else { return nil }
        let runs = card.o("subtitle")?.a("runs") ?? []
        let parts = runs.compactMap { $0.s("text") }.joined()
            .components(separatedBy: " • ")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let duration = parts.last.flatMap { isDuration($0) ? $0 : nil }
        let rowType = parts.first { typeWords.contains($0.lowercased()) }?.lowercased()
        let linked = runs.filter { $0.browseId?.hasPrefix("UC") == true }
        let plainArtist = parts.first { !isDuration($0) && !typeWords.contains($0.lowercased()) && !isTally($0) }
        let albumRun = runs.first { $0.browseId?.hasPrefix("MPRE") == true }
        let thumbs = thumbnails(of: card)
        let notSquare: Bool = {
            guard let last = thumbs.last, let w = last.int("width"), let h = last.int("height"), h > 0 else { return false }
            return w != h
        }()
        let badges = (card["subtitleBadges"] as? [Any]) ?? []
        return Song(
            videoId: videoId,
            title: title,
            artist: linked.isEmpty
                ? (plainArtist ?? "Artiste inconnu")
                : linked.compactMap { $0.s("text") }.joined(separator: ", "),
            album: albumRun?.s("text"),
            thumbnailURL: bestThumbnail(thumbs),
            durationText: duration,
            isVideo: rowType == "video" || rowType == "vidéo" || notSquare,
            artistId: linked.first?.browseId,
            albumId: albumRun?.browseId,
            explicit: JSONWalk.collect(badges, "musicInlineBadgeRenderer")
                .contains { $0.o("icon")?.s("iconType") == "MUSIC_EXPLICIT_BADGE" } ? true : nil,
            artists: artistRefs(linked)
        )
    }

    /// Who the rows inside an artist's promoted card are by: they say only
    /// "Song • 3:16" and the name is on the card (cardShelfCredit). A song
    /// card's rows are related uploads by other people, so they get nothing.
    static func cardShelfCredit(_ card: JSON) -> (String, String?)? {
        guard let endpoint = card.o("onTap")?.o("browseEndpoint"),
              pageType(endpoint).contains("ARTIST") else { return nil }
        let name = card.o("title")?.runsText ?? ""
        guard !name.isEmpty else { return nil }
        return (name, endpoint.s("browseId"))
    }

    /// An artist, album or playlist in the promoted card (parseCardShelfBrowse).
    static func cardShelfBrowse(_ card: JSON) -> BrowseItem? {
        guard let endpoint = card.o("onTap")?.o("browseEndpoint"),
              let browseId = endpoint.s("browseId") else { return nil }
        let type = pageType(endpoint)
        // An upload YouTube never matched to the catalogue: the real track is in the rows.
        if type.contains("NON_MUSIC_AUDIO_TRACK") { return nil }
        let title = card.o("title")?.runsText ?? ""
        guard !title.isEmpty else { return nil }
        let subtitle = card.o("subtitle")?.runsText ?? ""
        if mentionsVideos(title) || mentionsVideos(subtitle) { return nil }
        return BrowseItem(
            browseId: browseId,
            title: title,
            subtitle: subtitle,
            thumbnailURL: bestThumbnail(thumbnails(of: card)),
            type: BrowseType(pageType: type)
        )
    }

    /// The next page's token: the first continuationItemRenderer's command
    /// (direct or inside a commandExecutorCommand), else the older
    /// nextContinuationData.
    static func continuationToken(_ root: JSON) -> String? {
        let endpoint = deep(root, "continuationItemRenderer").first?.o("continuationEndpoint")
        let command = endpoint?.o("continuationCommand")
            ?? endpoint?.o("commandExecutorCommand")?.a("commands").lazy.compactMap { $0.o("continuationCommand") }.first
        if let token = command?.s("token") { return token }
        return deep(root, "nextContinuationData").first?.s("continuation")
    }

    /// What YouTube would complete a half-typed query to: the search the
    /// suggestion runs, else its text, without repeats (parseSearchSuggestions).
    static func searchSuggestions(_ root: JSON) -> [String] {
        var seen = Set<String>()
        return deep(root, "searchSuggestionRenderer").compactMap { renderer -> String? in
            let query = renderer.o("navigationEndpoint")?.o("searchEndpoint")?.s("query")
                ?? renderer.o("suggestion")?.runsText ?? ""
            return query.trimmingCharacters(in: .whitespaces).isEmpty ? nil : query
        }.filter { seen.insert($0).inserted }
    }

    /// Every object under `name`, descending into matches too (collectRenderers).
    static func deep(_ root: Any, _ name: String) -> [JSON] {
        var out: [JSON] = []
        func walk(_ node: Any) {
            if let dict = node as? JSON {
                if let hit = dict[name] as? JSON { out.append(hit) }
                for value in dict.values { walk(value) }
            } else if let array = node as? [Any] {
                for element in array { walk(element) }
            }
        }
        walk(root)
        return out
    }

    // MARK: Shelves

    private static func carousel(_ carousel: JSON) -> HomeShelf? {
        let header = carousel.o("header")?.o("musicCarouselShelfBasicHeaderRenderer")
        let title = header?.o("title")?.runsText ?? ""
        let strapline = header?.o("strapline")?.runsText
        let contents = carousel.a("contents")
        let items: [ShelfItem] = contents.compactMap { item in
            if let card = twoRowItem(item.o("musicTwoRowItemRenderer")) { return card }
            guard let row = item.o("musicResponsiveListItemRenderer") else { return nil }
            if let track = Parser.song(from: row) {
                return ShelfItem(title: track.title, subtitle: track.artist, thumbnailURL: track.thumbnailURL,
                                 videoId: track.videoId, browseId: nil, isVideo: track.isVideo)
            }
            return browseItem(row)
        }
        guard !items.isEmpty else { return nil }
        let isList = contents.first?.o("musicResponsiveListItemRenderer") != nil
        return HomeShelf(title: title.isEmpty ? "Pour vous" : title, strapline: strapline, items: items, isList: isList)
    }

    private static func plainShelf(_ shelf: JSON) -> HomeShelf? {
        let items: [ShelfItem] = shelf.a("contents").compactMap {
            guard let row = $0.o("musicResponsiveListItemRenderer") else { return nil }
            if let track = Parser.song(from: row) {
                return ShelfItem(title: track.title, subtitle: track.artist, thumbnailURL: track.thumbnailURL,
                                 videoId: track.videoId, browseId: nil, isVideo: track.isVideo)
            }
            return browseItem(row)
        }
        guard !items.isEmpty else { return nil }
        let title = shelf.o("title")?.runsText ?? ""
        return HomeShelf(title: title.isEmpty ? "Pour vous" : title, strapline: nil, items: items, isList: true)
    }

    private static func gridShelf(_ grid: JSON) -> HomeShelf? {
        let items = grid.a("items").compactMap { twoRowItem($0.o("musicTwoRowItemRenderer")) }
        guard !items.isEmpty else { return nil }
        let title = grid.o("header")?.o("gridHeaderRenderer")?.o("title")?.runsText ?? ""
        return HomeShelf(title: title, strapline: nil, items: items, isList: false)
    }

    static func homeShelves(_ root: JSON) -> [HomeShelf] {
        JSONWalk.collectAny(root, ["musicCarouselShelfRenderer", "musicShelfRenderer", "gridRenderer"])
            .compactMap { (entry: (String, JSON)) -> HomeShelf? in
                let (name, renderer) = entry
                switch name {
                case "musicCarouselShelfRenderer": return carousel(renderer)
                case "musicShelfRenderer": return plainShelf(renderer)
                default: return gridShelf(renderer)
                }
            }
    }

    // MARK: Pages

    private static let headerNames = [
        "musicResponsiveHeaderRenderer", "musicDetailHeaderRenderer",
        "musicImmersiveHeaderRenderer", "musicVisualHeaderRenderer",
    ]

    static func page(_ root: JSON, fallbackTitle: String) -> BrowsePage {
        var title = fallbackTitle
        var subtitle = ""
        var strapline: String?
        var thumbnail: URL?
        var credit: String?
        var meta = ""
        var about: String?
        for name in headerNames {
            guard let header = JSONWalk.collect(root, name).first else { continue }
            let headerTitle = header.o("title")?.runsText ?? ""
            guard !headerTitle.isEmpty else { continue }
            title = headerTitle
            strapline = header.o("straplineTextOne")?.runsText
            let pieces = [strapline, header.o("subtitle")?.runsText, header.o("secondSubtitle")?.runsText]
                .compactMap { $0 }.filter { !$0.isEmpty }
            subtitle = pieces.joined(separator: " • ")
            credit = strapline.flatMap { $0.isEmpty ? nil : $0 }
            meta = [header.o("subtitle")?.runsText, header.o("secondSubtitle")?.runsText]
                .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " • ")
            about = JSONWalk.collect(header, "musicDescriptionShelfRenderer").first?.o("description")?.runsText
                ?? header.o("description")?.runsText
            if about?.isEmpty == true { about = nil }
            let thumbs = JSONWalk.collect(header, "musicThumbnailRenderer").first?.o("thumbnail")?.a("thumbnails")
                ?? header.o("thumbnail")?.o("croppedSquareThumbnailRenderer")?.o("thumbnail")?.a("thumbnails")
                ?? []
            thumbnail = bestThumbnail(thumbs, size: 800)
            break
        }

        // Songs come from the page's track lists, not from inside its carousels.
        // A playlist's own list is read apart from its Suggestions shelf.
        let playlist = playlistShelf(root, fallbackArtist: strapline, fallbackThumbnail: thumbnail)
        var seen = Set<String>()
        let pageSongs: [Song]
        if let playlist {
            pageSongs = playlist.songs
        } else {
            let lists = JSONWalk.collectAny(root, ["musicShelfRenderer", "musicPlaylistShelfRenderer"])
            pageSongs = lists.flatMap { (entry: (String, JSON)) -> [Song] in
                Parser.songs(entry.1, fallbackArtist: strapline, fallbackThumbnail: thumbnail)
            }.filter { seen.insert($0.videoId).inserted }
        }

        let shelves = JSONWalk.collectAny(root, ["musicCarouselShelfRenderer", "gridRenderer"])
            .compactMap { (entry: (String, JSON)) -> HomeShelf? in
                entry.0 == "gridRenderer" ? gridShelf(entry.1) : carousel(entry.1)
            }

        // The playlist id: a playlist page's own, or the album's audio playlist.
        var playlistId: String?
        if let watch = JSONWalk.collect(root, "watchPlaylistEndpoint").first?.s("playlistId") {
            playlistId = watch
        } else if let play = JSONWalk.collect(root, "watchEndpoint").first(where: { $0.s("playlistId") != nil })?.s("playlistId") {
            playlistId = play
        }
        let subscribe = JSONWalk.collect(root, "subscribeButtonRenderer").first
        let subscribed = subscribe.flatMap { $0["subscribed"] as? Bool }
        let editable = !JSONWalk.collect(root, "musicEditablePlaylistDetailHeaderRenderer").isEmpty

        return BrowsePage(title: title, subtitle: subtitle, thumbnailURL: thumbnail, songs: pageSongs, shelves: shelves,
                          credit: credit, meta: meta, about: about,
                          playlistId: playlistId, isEditable: editable, subscribed: subscribed,
                          suggested: playlist?.suggested ?? [], continuation: playlist?.continuation,
                          subscriberCountText: subscriberCount(root), monthlyListeners: monthlyListeners(root))
    }

    private static func firstRun(_ text: JSON?) -> String? {
        guard let text else { return nil }
        let value = text.a("runs").first?.s("text") ?? text.s("simpleText")
        return value?.isEmpty == false ? value : nil
    }

    /// "1.2M subscribers", off the artist's header (subscriberCount).
    static func subscriberCount(_ root: JSON) -> String? {
        guard let immersive = JSONWalk.collect(root, "musicImmersiveHeaderRenderer").first else { return nil }
        let button2 = immersive.o("subscriptionButton2")?.o("subscribeButtonRenderer")
        let button1 = immersive.o("subscriptionButton")?.o("subscribeButtonRenderer")
        return firstRun(button2?.o("subscriberCountWithSubscribeText"))
            ?? firstRun(button1?.o("longSubscriberCountText"))
            ?? firstRun(button1?.o("shortSubscriberCountText"))
    }

    /// "3.4M monthly listeners", off the same header.
    static func monthlyListeners(_ root: JSON) -> String? {
        firstRun(JSONWalk.collect(root, "musicImmersiveHeaderRenderer").first?.o("monthlyListenerCount"))
    }

    /// A playlist page's own track list, scoped rather than walked, and the
    /// "Suggestions" shelf YouTube adds under an owned one (parsePlaylistShelf).
    /// The scope is the page's secondary column, or a continuation's contents:
    /// a later page arrives either as `musicPlaylistShelfContinuation` or as an
    /// appended action, and the suggestions as a plain shelf beside it. Nil off
    /// a page with nothing playlist-shaped (an album), so callers walk instead.
    static func playlistShelf(_ root: JSON, fallbackArtist: String? = nil, fallbackThumbnail: URL? = nil) -> PlaylistShelfPage? {
        let appended = root.a("onResponseReceivedActions").lazy.compactMap { $0.o("appendContinuationItemsAction") }.first
        let contents = root.o("continuationContents")
        guard let scope = contents ?? appended
                ?? root.o("contents")?.o("twoColumnBrowseResultsRenderer")?.o("secondaryContents") else { return nil }
        let playlistScope = scope.o("musicPlaylistShelfContinuation")
            ?? (contents == nil ? appended : nil)
            ?? JSONWalk.collect(scope, "musicPlaylistShelfRenderer").first
        let suggestionShelves = JSONWalk.collect(scope, "musicShelfRenderer")
            .filter { $0.o("title")?.runsText == "Suggestions" }
        if playlistScope == nil && suggestionShelves.isEmpty { return nil }
        let songs = playlistScope.map { Parser.songs($0, fallbackArtist: fallbackArtist, fallbackThumbnail: fallbackThumbnail) } ?? []
        let known = Set(songs.map(\.videoId))
        var seen = Set<String>()
        let suggested = suggestionShelves
            .flatMap { Parser.songs($0, fallbackArtist: fallbackArtist, fallbackThumbnail: fallbackThumbnail) }
            .filter { !known.contains($0.videoId) && seen.insert($0.videoId).inserted }
        // The Suggestions shelf's own token reloads it rather than paging it:
        // only the playlist's continuation means more real rows.
        let token = playlistScope.flatMap { continuationToken($0) }
        return PlaylistShelfPage(songs: songs, suggested: suggested, continuation: token)
    }

    // MARK: Moods & genres

    static func moods(_ root: JSON) -> [MoodSection] {
        JSONWalk.collect(root, "gridRenderer").compactMap { grid in
            let title = grid.o("header")?.o("gridHeaderRenderer")?.o("title")?.runsText ?? ""
            let items: [MoodItem] = grid.a("items").compactMap { item in
                guard let button = item.o("musicNavigationButtonRenderer") else { return nil }
                let endpoint = button.o("clickCommand")?.o("browseEndpoint")
                    ?? button.o("navigationEndpoint")?.o("browseEndpoint")
                guard let browseId = endpoint?.s("browseId") else { return nil }
                let stripe = (button.o("solid")?["leftStripeColor"] as? NSNumber)?.uint32Value
                return MoodItem(
                    title: button.o("buttonText")?.runsText ?? "",
                    browseId: browseId,
                    params: endpoint?.s("params"),
                    color: stripe
                )
            }
            return items.isEmpty ? nil : MoodSection(title: title, items: items)
        }
    }

    // MARK: Watch queue (radio)

    /// Tracks of a watch queue (parseWatchQueue). With `preferAudio`, a row
    /// YouTube pairs with its other version (an official video and its song)
    /// comes back as the song, so it plays as audio straight away.
    static func watchQueue(_ root: JSON, preferAudio: Bool = false, preferVideo: Bool = false) -> [Song] {
        // Rows in queue order: a plain row, or a pair (a row and its other
        // version under "counterpart"), whose halves are read primary first
        // since a dictionary keeps no order of its own.
        var rows: [JSON] = []
        for (name, renderer) in JSONWalk.collectAny(root, ["playlistPanelVideoRenderer", "playlistPanelVideoWrapperRenderer"]) {
            guard name == "playlistPanelVideoWrapperRenderer" else { rows.append(renderer); continue }
            let primary = renderer.o("primaryRenderer")?.o("playlistPanelVideoRenderer")
            let others = renderer.a("counterpart").compactMap { $0.o("counterpartRenderer")?.o("playlistPanelVideoRenderer") }
            let halves = (primary.map { [$0] } ?? []) + others
            if preferAudio {
                // The pair stands in the queue as one row: its audio half where there is one.
                if let audio = halves.first(where: { musicVideoType($0) == "MUSIC_VIDEO_TYPE_ATV" }) {
                    rows.append(audio)
                } else {
                    rows += halves
                }
            } else if preferVideo {
                // Its video half, for a station of music videos.
                if let video = halves.first(where: { musicVideoType($0) != "MUSIC_VIDEO_TYPE_ATV" }) {
                    rows.append(video)
                } else {
                    rows += halves
                }
            } else {
                rows += halves
            }
        }
        var seen = Set<String>()
        return rows.compactMap(panelSong).filter { seen.insert($0.videoId).inserted }
    }

    /// The other version YouTube Music pairs with `videoId` in its watch
    /// queue (parseVersionPair): the song of a music video, or the video of
    /// a song, and how their timelines line up. A row whose type is left
    /// out still counts; only one that says it is the wrong kind is refused.
    static func versionPair(_ root: JSON, videoId: String, wantAudio: Bool) -> VersionPair? {
        func fits(_ renderer: JSON) -> Bool {
            musicVideoType(renderer).map { ($0 == "MUSIC_VIDEO_TYPE_ATV") == wantAudio } ?? true
        }
        func renderer(_ counterpart: JSON) -> JSON? {
            counterpart.o("counterpartRenderer")?.o("playlistPanelVideoRenderer")
        }
        for wrapper in JSONWalk.collect(root, "playlistPanelVideoWrapperRenderer") {
            guard let primary = wrapper.o("primaryRenderer")?.o("playlistPanelVideoRenderer") else { continue }
            let counterparts = wrapper.a("counterpart")
            if primary.s("videoId") == videoId {
                guard let match = counterparts.first(where: { renderer($0).map(fits) == true }),
                      let row = renderer(match), var song = panelSong(row) else { continue }
                song.isVideo = !wantAudio
                return VersionPair(song: song, timeMap: VersionTimeMap.of(match))
            }
            guard let mine = counterparts.first(where: { renderer($0)?.s("videoId") == videoId }),
                  fits(primary), var song = panelSong(primary) else { continue }
            song.isVideo = !wantAudio
            return VersionPair(song: song, timeMap: VersionTimeMap.of(mine)?.inverted())
        }
        return nil
    }

    private static func musicVideoType(_ renderer: JSON) -> String? {
        renderer.o("navigationEndpoint")?.o("watchEndpoint")?.o("watchEndpointMusicSupportedConfigs")?
            .o("watchEndpointMusicConfig")?.s("musicVideoType")
    }

    /// One row of a watch queue (panelSong).
    private static func panelSong(_ renderer: JSON) -> Song? {
        guard let videoId = renderer.s("videoId"),
              let title = renderer.o("title")?.runsText, !title.isEmpty else { return nil }
        let byline = renderer.o("longBylineText")?.a("runs") ?? []
        let linked = byline.filter { $0.browseId?.hasPrefix("UC") == true }.compactMap { $0.s("text") }
        let texts = byline.compactMap { $0.s("text") }
        let plain = texts.prefix { !$0.contains("•") }.joined().trimmingCharacters(in: .whitespaces)
        let albumRun = byline.first { $0.browseId?.hasPrefix("MPRE") == true }
        // A catalogue track is credited "Artist • Album • Year"; its music
        // video "Artist • 417M views • 2.4M likes".
        let type = musicVideoType(renderer)
        let isVideo = type.map { $0 != "MUSIC_VIDEO_TYPE_ATV" }
            ?? texts.contains { $0.localizedCaseInsensitiveContains("views") || $0.localizedCaseInsensitiveContains("vues") }
        return Song(
            videoId: videoId,
            title: title,
            artist: linked.isEmpty ? (plain.isEmpty ? "Artiste inconnu" : plain) : linked.joined(separator: ", "),
            album: albumRun?.s("text"),
            thumbnailURL: bestThumbnail(renderer.o("thumbnail")?.a("thumbnails") ?? []),
            durationText: renderer.o("lengthText")?.runsText,
            isVideo: isVideo,
            artistId: byline.first { $0.browseId?.hasPrefix("UC") == true }?.browseId,
            albumId: albumRun?.browseId,
            explicit: JSONWalk.collect(renderer, "musicInlineBadgeRenderer")
                .contains { $0.o("icon")?.s("iconType") == "MUSIC_EXPLICIT_BADGE" } ? true : nil,
            artists: artistRefs(byline.filter { $0.browseId?.hasPrefix("UC") == true })
        )
    }

    /// Every card on a page of two-row items, wherever it sits (parseTwoRowItemsDeep).
    static func twoRowItemsDeep(_ root: JSON) -> [ShelfItem] {
        JSONWalk.collect(root, "musicTwoRowItemRenderer").compactMap(twoRowItem)
    }

    // MARK: Artist landing (parseArtistPage)

    static func artistLanding(_ root: JSON) -> ArtistLanding {
        let sections = root.o("contents")?.o("singleColumnBrowseResultsRenderer")?.a("tabs").first?
            .o("tabRenderer")?.o("content")?.o("sectionListRenderer")?.a("contents") ?? []
        let header = root.o("header")
        let immersive = header?.o("musicImmersiveHeaderRenderer")
        let visual = header?.o("musicVisualHeaderRenderer")
        let name = (immersive ?? visual)?.o("title")?.runsText
        var songs: [Song] = []
        var shelves: [HomeShelf] = []
        for section in sections {
            if let shelf = section.o("musicShelfRenderer") {
                songs += shelf.a("contents").compactMap {
                    $0.o("musicResponsiveListItemRenderer").flatMap { song(from: $0, fallbackArtist: name) }
                }
            }
            if let carousel = section.o("musicCarouselShelfRenderer") {
                let title = carousel.o("header")?.o("musicCarouselShelfBasicHeaderRenderer")?.o("title")?.runsText ?? ""
                let items = carousel.a("contents").compactMap { twoRowItem($0.o("musicTwoRowItemRenderer")) }
                    .filter { $0.browseId != nil || $0.isVideo }
                if !title.trimmingCharacters(in: .whitespaces).isEmpty && !items.isEmpty {
                    shelves.append(HomeShelf(title: title, strapline: nil, items: items, isList: false))
                }
            }
        }
        let thumbs = (immersive?.o("thumbnail") ?? visual?.o("foregroundThumbnail") ?? visual?.o("thumbnail"))?
            .o("musicThumbnailRenderer")?.o("thumbnail")?.a("thumbnails")
            ?? header.flatMap { JSONWalk.collect($0, "musicThumbnailRenderer").first }?.o("thumbnail")?.a("thumbnails")
            ?? []
        let button2 = immersive?.o("subscriptionButton2")?.o("subscribeButtonRenderer")
        let button1 = immersive?.o("subscriptionButton")?.o("subscribeButtonRenderer")
        func firstRun(_ text: JSON?) -> String? {
            guard let text else { return nil }
            let value = text.a("runs").first?.s("text") ?? text.s("simpleText")
            return value?.isEmpty == false ? value : nil
        }
        func watchTarget(_ button: String) -> WatchTarget? {
            guard let endpoint = immersive?.o(button)?.o("buttonRenderer")?.o("navigationEndpoint")?.o("watchEndpoint"),
                  let playlistId = endpoint.s("playlistId") else { return nil }
            // The params arrive percent-encoded; `next` wants them as base64.
            return WatchTarget(playlistId: playlistId, videoId: endpoint.s("videoId"),
                               params: endpoint.s("params").map { $0.removingPercentEncoding ?? $0 })
        }
        return ArtistLanding(
            name: name?.isEmpty == false ? name : nil,
            songs: songs,
            sections: shelves,
            thumbnailURL: bestThumbnail(thumbs, size: 800),
            subscriberCountText: firstRun(button2?.o("subscriberCountWithSubscribeText"))
                ?? firstRun(button1?.o("longSubscriberCountText"))
                ?? firstRun(button1?.o("shortSubscriberCountText")),
            monthlyListenerCount: firstRun(immersive?.o("monthlyListenerCount")),
            radio: watchTarget("startRadioButton"),
            shuffle: watchTarget("playButton")
        )
    }
}
