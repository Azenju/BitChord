import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// What Apple Music's artist page shows at the top (AppleArtistArt.kt): a
/// hero photograph, usually the artist's title logo drawn over it as a
/// transparent image, and for some artists a looping video in place of the
/// photograph. `background` and `accent` are Apple's own colours for the
/// picture on screen, as 0xRRGGBB, so the page is tinted without decoding it.
struct AppleArtistArt: Hashable {
    var heroURL: URL
    var logoURL: URL?
    /// The logo's width over its height, to size it before it decodes.
    var logoAspect: Double
    /// An HLS playlist.
    var videoURL: URL?
    var background: UInt32
    var accent: UInt32
    /// The colour Apple fills the artist's Play button with; absent for some artists.
    var keyColor: UInt32?
}

/// Finds an artist's Apple Music header from nothing but their name
/// (AppleArtistArtRepository): the iTunes search turns the name into an
/// Apple artist, proved by a shared title with the YouTube page, and that
/// artist's music.apple.com page carries its header in the JSON it embeds.
/// That JSON is not a published API, so any surprise is simply no art.
/// Answers, a genuine "none" included, are kept per YouTube browse id.
enum AppleArtistArtRepository {
    private static let cacheSize = 64
    private static let heroWidth = 1200
    private static let logoWidth = 1000

    private struct Store {
        var entries: [String: AppleArtistArt?] = [:]
        var order: [String] = []
    }

    private static let store = Locked(Store())

    /// What is already known for the page, without a request: nil for a page
    /// never looked up and for one known to have nothing alike.
    static func cached(_ browseId: String) -> AppleArtistArt? {
        store.withLock { $0.entries[browseId] ?? nil }
    }

    /// The header for the YouTube artist `browseId`, billed as `artistName`, or
    /// nil when Apple has none that provably is this artist. `catalogue` gives
    /// the page's own titles and is only asked on a miss. Never throws.
    static func artFor(browseId: String, artistName: String, catalogue: () async -> [String]) async -> AppleArtistArt? {
        let key = AppleCatalogue.matchKey(artistName)
        guard !key.isEmpty else { return nil }
        if let known = store.withLock({ $0.entries[browseId] }) { return known }
        let titles = AppleCatalogue.keys(await catalogue())
        guard !titles.isEmpty else { return nil }
        // Nil here is a network hiccup, not an answer: only a settled result is kept.
        guard let settled = await lookup(artistName, key: key, titles: titles) else { return nil }
        store.withLock { store in
            store.entries[browseId] = settled
            store.order.removeAll { $0 == browseId }
            store.order.append(browseId)
            while store.order.count > cacheSize { store.entries[store.order.removeFirst()] = nil }
        }
        return settled
    }

    /// `.some(nil)` for a settled "none", nil for a failure.
    private static func lookup(_ artistName: String, key: String, titles: Set<String>) async -> AppleArtistArt?? {
        guard let url = URL(string: "https://itunes.apple.com/search?term=\(LyricsHTTP.encode(artistName))&entity=musicArtist&limit=5"),
              let body = try? await AppleArtistPhotos.get(url),
              let root = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
        else { return nil }
        var page: String?
        for result in root["results"] as? [[String: Any]] ?? [] {
            guard AppleCatalogue.matchKey(result["artistName"] as? String ?? "") == key,
                  let id = (result["artistId"] as? NSNumber)?.int64Value, id > 0 else { continue }
            // Every same-named candidate is checked: the one Apple ranks first is often the wrong one of two.
            guard await AppleCatalogue.sharesTitles(id, titles) else { continue }
            let link = (result["artistLinkUrl"] as? String)?.components(separatedBy: "?").first ?? ""
            page = link.isEmpty ? "https://music.apple.com/us/artist/\(id)" : link
            break
        }
        guard let page else { return .some(nil) }
        guard let pageURL = URL(string: page),
              let data = try? await AppleArtistPhotos.get(pageURL),
              let html = String(data: data, encoding: .utf8) else { return nil }
        return .some(parse(html))
    }

    /// The header out of the page's hydration JSON.
    static func parse(_ html: String) -> AppleArtistArt? {
        guard let marker = html.range(of: #"id="serialized-server-data""#),
              let start = html[marker.upperBound...].firstIndex(of: ">"),
              let close = html.range(of: "</script>", range: html.index(after: start)..<html.endIndex),
              let root = try? JSONSerialization.jsonObject(with: Data(html[html.index(after: start)..<close.lowerBound].utf8),
                                                           options: [.fragmentsAllowed]),
              let header = findHeader(root) else { return nil }

        // Absent for most artists: the key is there and null.
        let logo = (header["artistLogo"] as? [String: Any])?["dictionary"] as? [String: Any]
        guard let hero = (header["artwork"] as? [String: Any] ?? header["colorBackdropArtwork"] as? [String: Any])?["dictionary"] as? [String: Any],
              let heroW = int(hero["width"]), heroW > 0,
              let heroH = int(hero["height"]), heroH > 0,
              let heroURL = fill(hero["url"] as? String, heroWidth, heroWidth * heroH / heroW, "jpg").flatMap({ URL(string: $0) })
        else { return nil }

        let logoW = int(logo?["width"]) ?? 0, logoH = int(logo?["height"]) ?? 0
        let logoURL = logo != nil && logoW > 0 && logoH > 0
            ? fill(logo?["url"] as? String, logoWidth, logoWidth * logoH / logoW, "png").flatMap({ URL(string: $0) })
            : nil
        let clip = ((header["videoArtwork"] as? [String: Any])?["dictionary"] as? [String: Any])?["motionArtistSquare1x1"] as? [String: Any]
        let video = (clip?["video"] as? String).flatMap { $0.hasPrefix("http") ? URL(string: $0) : nil }
        // The clip is a different picture from the still, with its own colours.
        let colours = video != nil ? (clip?["previewFrame"] as? [String: Any] ?? hero) : hero
        guard let background = rgb(colours["bgColor"]) ?? rgb(hero["bgColor"]) else { return nil }
        return AppleArtistArt(
            heroURL: heroURL,
            logoURL: logoURL,
            logoAspect: logoURL != nil ? Double(logoW) / Double(logoH) : 1,
            videoURL: video,
            background: background,
            accent: rgb(colours["textColor1"]) ?? background,
            keyColor: rgb(header["keyColor"])
        )
    }

    /// The first object anywhere in `node` with an `artistLogo` key.
    private static func findHeader(_ node: Any) -> [String: Any]? {
        if let object = node as? [String: Any] {
            if object.keys.contains("artistLogo") { return object }
            for value in object.values { if let hit = findHeader(value) { return hit } }
        } else if let array = node as? [Any] {
            for value in array { if let hit = findHeader(value) { return hit } }
        }
        return nil
    }

    private static func int(_ value: Any?) -> Int? { (value as? NSNumber)?.intValue }

    /// Apple's colours are six hex digits with no prefix.
    static func rgb(_ value: Any?) -> UInt32? {
        guard let text = value as? String, text.count == 6 else { return nil }
        return UInt32(text, radix: 16)
    }

    static func fill(_ template: String?, _ width: Int, _ height: Int, _ format: String) -> String? {
        guard let template, !template.trimmingCharacters(in: .whitespaces).isEmpty, template.contains("{w}") else { return nil }
        return template.replacingOccurrences(of: "{w}", with: String(width))
            .replacingOccurrences(of: "{h}", with: String(height))
            .replacingOccurrences(of: "{c}", with: "bb")
            .replacingOccurrences(of: "{f}", with: format)
    }
}

extension AppleCatalogue {
    /// An artist page's own songs and releases, as the evidence Apple's artist is checked against.
    static func titlesOf(_ page: BrowsePage) -> [String] {
        page.songs.map(\.title)
            + page.shelves.flatMap(\.items).filter { $0.browseId?.hasPrefix("MPRE") == true }.map(\.title)
    }
}
