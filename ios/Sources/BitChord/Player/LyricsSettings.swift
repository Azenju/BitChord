import Foundation
import SwiftUI

/// The lyrics settings (Android's Settings › Lyrics): which sources are
/// asked and in what order, how the panel draws, and translation.
@MainActor
final class LyricsSettings: ObservableObject {
    static let shared = LyricsSettings()
    /// Posted when the sources changed, so the playing song is asked again.
    static let sourcesChanged = Notification.Name("LyricsSettings.sourcesChanged")

    private let defaults = UserDefaults.standard

    @Published var order: [LyricsSource] { didSet { save() } }
    @Published var disabled: Set<LyricsSource> { didSet { save() } }
    /// Keep looking past a line-synced answer for a word-synced one.
    @Published var preferWordSync: Bool { didSet { save() } }
    /// Blur the lines away from the one being sung.
    @Published var blurInactive: Bool { didSet { save() } }
    /// The sung line under the title in the player.
    @Published var showPreview: Bool { didSet { save() } }
    /// Show a translation under each line.
    @Published var autoTranslate: Bool { didSet { save() } }
    /// The language translations are made into.
    @Published var translationLanguage: String { didSet { save() } }
    /// Shifts every synced line against the playhead (lyricsOffsetMs): positive shows them later.
    @Published var offsetMs: Int { didSet { save() } }

    static let offsetRange = -5_000...5_000
    static let offsetStep = 100

    var enabled: Set<LyricsSource> { Set(LyricsSource.allCases).subtracting(disabled) }

    private init() {
        let savedOrder = (defaults.stringArray(forKey: "lyrics.order") ?? []).compactMap(LyricsSource.init(rawValue:))
        order = LyricsSource.ordered(savedOrder)
        disabled = Set((defaults.stringArray(forKey: "lyrics.disabled") ?? []).compactMap(LyricsSource.init(rawValue:)))
        preferWordSync = defaults.object(forKey: "lyrics.preferWordSync") as? Bool ?? true
        blurInactive = defaults.object(forKey: "lyrics.blur") as? Bool ?? true
        showPreview = defaults.object(forKey: "lyrics.preview") as? Bool ?? true
        autoTranslate = defaults.object(forKey: "lyrics.autoTranslate") as? Bool ?? false
        let phone = Locale.preferredLanguages.first.map { String($0.prefix(2)) } ?? "fr"
        translationLanguage = defaults.string(forKey: "lyrics.translationLanguage") ?? phone
        offsetMs = Self.clampedOffset(defaults.integer(forKey: "lyrics.offsetMs"))
    }

    static func clampedOffset(_ ms: Int) -> Int {
        min(max(ms, offsetRange.lowerBound), offsetRange.upperBound)
    }

    /// Read again after a backup was restored under it.
    func reload() {
        let savedOrder = (defaults.stringArray(forKey: "lyrics.order") ?? []).compactMap(LyricsSource.init(rawValue:))
        order = LyricsSource.ordered(savedOrder)
        disabled = Set((defaults.stringArray(forKey: "lyrics.disabled") ?? []).compactMap(LyricsSource.init(rawValue:)))
        preferWordSync = defaults.object(forKey: "lyrics.preferWordSync") as? Bool ?? true
        blurInactive = defaults.object(forKey: "lyrics.blur") as? Bool ?? true
        showPreview = defaults.object(forKey: "lyrics.preview") as? Bool ?? true
        autoTranslate = defaults.object(forKey: "lyrics.autoTranslate") as? Bool ?? false
        translationLanguage = defaults.string(forKey: "lyrics.translationLanguage") ?? translationLanguage
        offsetMs = Self.clampedOffset(defaults.integer(forKey: "lyrics.offsetMs"))
    }

    private func save() {
        defaults.set(order.map(\.rawValue), forKey: "lyrics.order")
        defaults.set(disabled.map(\.rawValue), forKey: "lyrics.disabled")
        defaults.set(preferWordSync, forKey: "lyrics.preferWordSync")
        defaults.set(blurInactive, forKey: "lyrics.blur")
        defaults.set(showPreview, forKey: "lyrics.preview")
        defaults.set(autoTranslate, forKey: "lyrics.autoTranslate")
        defaults.set(translationLanguage, forKey: "lyrics.translationLanguage")
        defaults.set(offsetMs, forKey: "lyrics.offsetMs")
    }

    func toggle(_ source: LyricsSource) {
        if disabled.contains(source) { disabled.remove(source) } else { disabled.insert(source) }
    }

    /// Languages offered for translation: the phone's own first.
    static let languages: [(code: String, name: String)] = {
        let codes = ["fr", "en", "es", "de", "it", "pt", "nl", "pl", "ru", "uk", "tr", "ar", "hi", "ja", "ko",
                     "zh-CN", "zh-TW", "id", "vi", "th", "sv", "da", "no", "fi", "el", "he", "ro", "cs", "hu"]
        let locale = Locale(identifier: "fr_FR")
        return codes.map { code in
            (code, locale.localizedString(forIdentifier: code)?.capitalized ?? code)
        }
    }()
}
