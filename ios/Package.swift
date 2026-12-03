// swift-tools-version: 6.0
import PackageDescription

// BitChord for iOS — a SwiftUI rewrite of the Android app.
// Built with xtool (Linux, WSL or macOS): `xtool dev` from this directory.
let package = Package(
    name: "BitChord",
    platforms: [
        .iOS(.v17),
        .macOS(.v14),
    ],
    products: [
        // xtool packages the single library product as the app.
        .library(name: "BitChord", targets: ["BitChord"]),
    ],
    targets: [
        .target(
            name: "BitChord",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
