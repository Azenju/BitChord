import Foundation

/// The settings Android keeps in AppSettings that only change what a screen
/// draws: each a UserDefaults key, read with @AppStorage where it is shown.
enum AppPrefs {
    // Content preferences
    static let hideRecents = "content.hideRecents"
    static let hideHomeVideos = "content.hideHomeVideos"
    static let hideTopPicks = "content.hideTopPicks"
    static let hideHomeMoods = "content.hideHomeMoods"
    static let squareVideoThumbnails = "content.squareVideoThumbnails"

    // Playback
    static let loudnessNormalization = "player.loudnessNormalization"
    static let loudnessOffOnSpeaker = "player.loudnessOffOnSpeaker"
    static let wifiQuality = "audio.qualityWifi"
    static let cellularQuality = "audio.qualityCellular"
    /// "Fondu enchaîné" (crossfadeSeconds): 0 to 12 s, off at 0, as on Android.
    static let crossfade = "player.crossfadeSeconds"
    static var crossfadeSeconds: Int { min(max(UserDefaults.standard.integer(forKey: crossfade), 0), 12) }

    // Appearance
    static let showTotalDuration = "player.showTotalDuration"

    /// "Version musicale seule" (preferMusicOnly).
    static let preferMusicOnlyKey = "content.preferMusicOnly"
    static var preferMusicOnly: Bool { UserDefaults.standard.bool(forKey: preferMusicOnlyKey) }

    // Miscellaneous
    static let hideVolumeBar = "player.hideVolumeBar"
    static let theme = "appearance.theme"
    static let font = "appearance.font"
    static let reduceAnimation = "appearance.reduceAnimation"
    /// Follow the iPhone's text size (Dynamic Type); off, the design's sizes.
    static let systemTextSize = "appearance.systemTextSize"
    static let reduceDynamicBlur = "appearance.reduceDynamicBlur"
    /// iOS 26's own glass; off, the frosted material of earlier versions.
    static let liquidGlass = "appearance.liquidGlass"
    /// iOS 26's own tab bar (lens, bottom accessory) rather than BitChord's
    /// floating one: on unless turned off. It needs the binary to declare the
    /// iOS 26 SDK (Package.swift's linker setting); without it iOS draws the
    /// old-style bar with no accessory.
    static let nativeTabBar = "appearance.nativeTabBar"
    /// A card opening its page grows into it (iOS 18's zoom); on unless turned off.
    static let zoomTransition = "appearance.zoomTransition"
    static let glassPerformance = "appearance.glassPerformance"
    static let progressiveBlur = "appearance.progressiveBlur"
    static let fullBleedDetailArtwork = "detail.fullBleedArtwork"
    static let signaturesEnabled = "appearance.signatures"
    static let signaturesURL = "appearance.signaturesURL"
    static let fullBleedArtwork = "player.fullBleedArtwork"
    static let playerTheme = "player.theme"
    static let showListenTogetherButton = "player.showListenTogetherButton"
    static let hideStatusBarInPlayer = "player.hideStatusBar"
    /// "Bouton Meilleur passage": on by default, as on Android.
    static let showBestPart = "player.showBestPart"
    static let hideSongStatus = "player.hideSongStatus"
    static let showNerdStats = "player.showNerdStats"

    /// Loudness normalisation is on until turned off, as on Android.
    static var loudnessOn: Bool {
        UserDefaults.standard.object(forKey: loudnessNormalization) as? Bool ?? true
    }

    /// Off on the phone's own speaker until turned off, as on Android.
    static var loudnessOffOnSpeakerOn: Bool {
        UserDefaults.standard.object(forKey: loudnessOffOnSpeaker) as? Bool ?? true
    }

    /// The ceiling for this connection (AudioQuality.maxKbps).
    static func quality(metered: Bool) -> AudioQuality {
        let raw = UserDefaults.standard.string(forKey: metered ? cellularQuality : wifiQuality)
        return raw.flatMap(AudioQuality.init(rawValue:)) ?? .medium
    }
}

/// Android's streaming ceilings, as far as a free account reaches on iOS:
/// Low keeps to the ~48 kbps AAC rung, Medium takes the best AAC there is.
/// High and Lossless come from the addons, which have their own page.
enum AudioQuality: String, CaseIterable, Identifiable {
    case low, medium

    var id: String { rawValue }
    var label: String { self == .low ? "Faible" : "Moyenne" }
    var detail: String { self == .low ? "~48 kbps · plus petit téléchargement" : "Meilleure disponible · AAC ~128 kbps" }
    var hourly: String { self == .low ? "22 Mo/h" : "58 Mo/h" }
    var maxKbps: Int { self == .low ? 64 : .max }
}

/// Music videos drawn square rather than 16:9 everywhere (VideoThumbnails).
enum VideoThumbnails {
    static var square: Bool { UserDefaults.standard.bool(forKey: AppPrefs.squareVideoThumbnails) }

    /// The width of a video's thumbnail `height` tall.
    static func width(_ isVideo: Bool, height: CGFloat) -> CGFloat {
        isVideo && !square ? height * 16 / 9 : height
    }
}
