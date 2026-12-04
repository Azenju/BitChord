import SwiftUI

@main
struct BitChordApp: App {
    @StateObject private var player = PlayerModel.shared
    @StateObject private var library = LibraryStore.shared
    @StateObject private var account = AccountStore.shared
    /// "Thème": Système, Clair or Sombre (ThemeMode, Sombre by default as on Android).
    @AppStorage(AppPrefs.theme) private var theme = "dark"
    /// "Police": the type is rebuilt when it changes.
    @AppStorage(AppPrefs.font) private var font = "default"
    /// The font the pages were built in: rebuilt once the settings close, not
    /// while they are open, so choosing it doesn't throw them away.
    @State private var builtFont = UserDefaults.standard.string(forKey: AppPrefs.font) ?? "default"

    private var scheme: ColorScheme? {
        switch theme {
        case "light": return .light
        case "system": return nil
        default: return .dark
        }
    }

    init() {
        // Artwork is fetched again and again while scrolling; keep it around.
        URLCache.shared = URLCache(memoryCapacity: 64 << 20, diskCapacity: 512 << 20)
        ArtistFacts.shared.lookupsEnabled = true
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .id(builtFont)
                .onReceive(NotificationCenter.default.publisher(for: Typo.settingsClosed)) { _ in
                    if builtFont != font { builtFont = font }
                }
                .environmentObject(player)
                .environmentObject(library)
                .environmentObject(account)
                .tint(Theme.accent)
                .preferredColorScheme(scheme)
                .onAppear { PerformanceMode.shared.apply() }
        }
    }
}
