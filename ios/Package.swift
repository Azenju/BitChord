// swift-tools-version: 6.0
import Foundation
import PackageDescription

// BitChord for iOS — a SwiftUI rewrite of the Android app.
// Built with xtool (Linux, WSL or macOS): `xtool dev` from this directory.

/// The app's binary names the SDK it was built against, and iOS 26 draws an
/// app in Liquid Glass (glass navigation buttons, the system tab bar with its
/// lens and accessory) only when that SDK is iOS 26 or later; otherwise it
/// keeps the app in its pre-26 compatibility look. Built with xtool the SDK
/// came through as older, so it is declared here: still iOS 17 at the least,
/// built against iOS 26.
///
/// If the build breaks on it: `BITCHORD_LEGACY_LINK=1 xtool dev` leaves it out.
let declaresIOS26: [LinkerSetting] = ProcessInfo.processInfo.environment["BITCHORD_LEGACY_LINK"] == "1" ? [] : [
    .unsafeFlags(["-Xlinker", "-platform_version", "-Xlinker", "ios", "-Xlinker", "17.0", "-Xlinker", "26.0"],
                 .when(platforms: [.iOS])),
]

let package = Package(
    name: "BitChord",
    platforms: [
        .iOS(.v17),
        .macOS(.v14),
    ],
    products: [
        // xtool packages the library named in xtool.yml as the app.
        .library(name: "BitChord", targets: ["BitChord"]),
        // The "En cours de lecture" widget, an app extension (xtool.yml).
        .library(name: "BitChordWidget", targets: ["BitChordWidget"]),
    ],
    targets: [
        .target(
            name: "BitChord",
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: declaresIOS26
        ),
        .target(
            name: "BitChordWidget",
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: declaresIOS26
        ),
    ]
)
