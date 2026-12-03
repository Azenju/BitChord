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

    /// One `musicResponsiveListItemRenderer` row as a playable song.
    static func song(from renderer: JSON, fallbackArtist: String? = nil, fallbackThumbnail: URL? = nil) -> Song? {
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
        let linkedArtists = subtitleRuns.filter { run in
            guard let id = run.browseId else { return false }
            return id.hasPrefix("UC") || id.hasPrefix("FEmusic_library_privately_owned_artist")
        }.compactMap { $0.s("text") }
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
            artistId: artistId,
            albumId: albumRun?.browseId,
            setVideoId: renderer.o("playlistItemData")?.s("playlistSetVideoId"),
            explicit: JSONWalk.collect(renderer, "musicInlineBadgeRenderer")
                .contains { $0.o("icon")?.s("iconType") == "MUSIC_EXPLICIT_BADGE" } ? true : nil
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
        let lists = JSONWalk.collectAny(root, ["musicShelfRenderer", "musicPlaylistShelfRenderer"])
        var seen = Set<String>()
        let pageSongs: [Song] = lists.flatMap { (entry: (String, JSON)) -> [Song] in
            Parser.songs(entry.1, fallbackArtist: strapline, fallbackThumbnail: thumbnail)
        }.filter { seen.insert($0.videoId).inserted }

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
                          playlistId: playlistId, isEditable: editable, subscribed: subscribed)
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
    static func watchQueue(_ root: JSON, preferAudio: Bool = false) -> [Song] {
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
            } else {
                rows += halves
            }
        }
        var seen = Set<String>()
        return rows.compactMap(panelSong).filter { seen.insert($0.videoId).inserted }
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
                .contains { $0.o("icon")?.s("iconType") == "MUSIC_EXPLICIT_BADGE" } ? true : nil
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
