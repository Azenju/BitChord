import SwiftUI

@main
struct BitChordApp: App {
    @StateObject private var player = PlayerModel.shared
    @StateObject private var library = LibraryStore.shared
    @StateObject private var account = AccountStore.shared

    init() {
        // Artwork is fetched again and again while scrolling; keep it around.
        URLCache.shared = URLCache(memoryCapacity: 64 << 20, diskCapacity: 512 << 20)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(player)
                .environmentObject(library)
                .environmentObject(account)
                .tint(Theme.accent)
        }
    }
}
