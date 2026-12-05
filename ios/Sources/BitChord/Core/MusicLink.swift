import Foundation

/// What a YouTube or YouTube Music link points at (LinkRequest in MusicLink.kt).
enum LinkRequest: Equatable {
    /// A song, by video id: `watch?v=`, a `youtu.be` short link, a Short.
    case track(String)
    /// An album, playlist or artist page, by browse id.
    case page(String)
    /// A shared search.
    case search(String)
}

/// Links to the catalogue (MusicLink.parse): forgiving about the host, since
/// music.youtube.com, www, m and youtu.be all use the same ids. Here they are
/// read out of the search field, where a pasted link opens what it names.
enum MusicLink {
    static func parse(_ text: String) -> LinkRequest? {
        guard let raw = firstURL(text), let components = URLComponents(string: raw),
              var host = components.host?.lowercased() else { return nil }
        if host.hasPrefix("www.") { host.removeFirst(4) }
        let segments = components.path.split(separator: "/").map(String.init)
        func query(_ name: String) -> String? {
            components.queryItems?.first { $0.name == name }?.value?.trimmingCharacters(in: .whitespaces)
        }
        if host == "youtu.be" { return segments.first.flatMap(track) }
        guard ["youtube.com", "music.youtube.com", "m.youtube.com"].contains(host) else { return nil }
        let list = query("list") ?? ""
        switch segments.first {
        // The video wins over the list it was opened from.
        case "watch": return query("v").flatMap(track) ?? playlist(list)
        case "playlist": return playlist(list)
        case "shorts", "embed", "v", "live": return segments.count > 1 ? track(segments[1]) : nil
        case "channel", "browse": return segments.count > 1 && !segments[1].isEmpty ? .page(segments[1]) : nil
        case "search": return query("q").flatMap { $0.isEmpty ? nil : .search($0) }
        default: return playlist(list)
        }
    }

    private static func track(_ id: String) -> LinkRequest? {
        let id = id.trimmingCharacters(in: .whitespaces)
        return id.isEmpty ? nil : .track(id)
    }

    /// A playlist id as the browse id its page is fetched under (an album's OLAK… included).
    private static func playlist(_ id: String) -> LinkRequest? {
        id.isEmpty ? nil : .page(id.hasPrefix("VL") ? id : "VL" + id)
    }

    /// The first http(s) link in pasted text: share sheets wrap it in words.
    private static func firstURL(_ text: String) -> String? {
        guard let range = text.range(of: #"https?://\S+"#, options: .regularExpression) else {
            // A bare "youtu.be/…" or "youtube.com/…" typed without the scheme.
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            let lower = trimmed.lowercased()
            let bare = ["youtu.be/", "youtube.com/", "www.youtube.com/", "music.youtube.com/", "m.youtube.com/"]
            return bare.contains(where: lower.hasPrefix) && !trimmed.contains(" ") ? "https://" + trimmed : nil
        }
        return String(text[range])
    }
}
