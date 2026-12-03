import SwiftUI

enum Theme {
    /// The Android app's AccentRed (#FA2D48).
    static let accent = Color(red: 250 / 255, green: 45 / 255, blue: 72 / 255)
    static let placeholder = Color(white: 0.5, opacity: 0.18)
    static let gutter: CGFloat = 16
}

func formatTime(_ seconds: Double) -> String {
    guard seconds.isFinite, seconds >= 0 else { return "0:00" }
    let total = Int(seconds)
    let h = total / 3600, m = (total % 3600) / 60, s = total % 60
    return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
}

extension Color {
    /// 0xAARRGGBB, as YouTube encodes its mood colours.
    init(argb: UInt32) {
        self.init(
            red: Double((argb >> 16) & 0xFF) / 255,
            green: Double((argb >> 8) & 0xFF) / 255,
            blue: Double(argb & 0xFF) / 255
        )
    }
}
