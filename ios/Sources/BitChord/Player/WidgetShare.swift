import UIKit
import WidgetKit

/// What the "En cours de lecture" widget shows. The same struct is in the
/// widget (Sources/BitChordWidget): keep the two alike.
struct WidgetNowPlaying: Codable, Equatable {
    var videoId: String
    var title: String
    var artist: String
    var isPlaying: Bool
    var hasArtwork: Bool
}

/// Hands the track playing to the widget, through the App Group both are
/// signed with. xtool renames the bundle id and the group alike (prefixing
/// them for the Apple ID that signs), so the group is found from the bundle
/// id the app actually has: "group." + it.
@MainActor
enum WidgetShare {
    static let kind = "BitChordNowPlaying"
    static let stateFile = "widget-now-playing.json"
    static let artworkFile = "widget-artwork.jpg"

    private static var last: WidgetNowPlaying?

    static var container: URL? {
        guard let id = Bundle.main.bundleIdentifier else { return nil }
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group." + id)
    }

    /// Called whenever the lock screen's info is; writes only on a change
    /// (another track, playing or paused, the cover arriving).
    static func update(song: Song?, isPlaying: Bool, artwork: UIImage?) {
        guard let dir = container else { return }
        let state = dir.appendingPathComponent(stateFile)
        let cover = dir.appendingPathComponent(artworkFile)
        guard let song else {
            guard last != nil else { return }
            last = nil
            try? FileManager.default.removeItem(at: state)
            try? FileManager.default.removeItem(at: cover)
            WidgetCenter.shared.reloadTimelines(ofKind: kind)
            return
        }
        let entry = WidgetNowPlaying(videoId: song.videoId, title: song.title, artist: song.artist,
                                     isPlaying: isPlaying, hasArtwork: artwork != nil)
        guard entry != last else { return }
        if let artwork, last?.videoId != song.videoId || last?.hasArtwork != true {
            if let data = downsized(artwork).jpegData(compressionQuality: 0.85) {
                try? data.write(to: cover, options: .atomic)
            }
        } else if artwork == nil {
            try? FileManager.default.removeItem(at: cover)
        }
        if let data = try? JSONEncoder().encode(entry) { try? data.write(to: state, options: .atomic) }
        last = entry
        WidgetCenter.shared.reloadTimelines(ofKind: kind)
    }

    /// Widgets have little memory: 400 pixels a side is plenty.
    private static func downsized(_ image: UIImage) -> UIImage {
        let side: CGFloat = 400
        let size = image.size
        guard size.width > side || size.height > side, size.width > 0, size.height > 0 else { return image }
        let scale = side / max(size.width, size.height)
        let target = CGSize(width: size.width * scale, height: size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
    }
}
