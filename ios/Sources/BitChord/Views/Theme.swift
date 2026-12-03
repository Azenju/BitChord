import SwiftUI
import UIKit

/// BitChord's theme, as ui/theme/Theme.kt sets it: black and white with
/// Apple's greys, the primary colour white in the dark (black in the light),
/// and Apple Music's red kept only for the few places that want it.
enum Theme {
    // MaterialTheme.colorScheme, dark / light.
    static let primary = Color(dark: 0xFFFFFF, light: 0x000000)
    static let onPrimary = Color(dark: 0x000000, light: 0xFFFFFF)
    static let background = Color(dark: 0x000000, light: 0xFFFFFF)
    static let onBackground = Color(dark: 0xFFFFFF, light: 0x000000)
    static let surface = Color(dark: 0x0D0D0F, light: 0xF7F7F9)
    static let surfaceVariant = Color(dark: 0x1C1C1E, light: 0xF2F2F7)
    static let onSurfaceVariant = Color(dark: 0x8E8E93, light: 0x6E6E73)
    static let outline = Color(dark: 0x2C2C2E, light: 0xE5E5EA)
    /// AccentRed (#FA2D48).
    static let accentRed = Color(hex: 0xFA2D48)
    /// The app's accent is its primary colour, as on Android.
    static let accent = primary
    static let placeholder = surfaceVariant

    // Common.kt measures.
    static let gutter: CGFloat = 16
    static let rowDividerInset: CGFloat = 16 + 68
    static let trackNumberWidth: CGFloat = 24
    static let numberedRowDividerInset: CGFloat = 16 + 24 + 16
    static let shelfCardWidth: CGFloat = 150
    static let floatingBarMaxWidth: CGFloat = 440
    static let libraryGridSpacing: CGFloat = 12

    /// A Recents / Quick picks column: 88% of the width, 400 at most.
    static func trackColumnWidth(_ available: CGFloat) -> CGFloat { min(available * 0.88, 400) }

    /// Library grids: 140 minimum per card, 2 to 5 columns.
    static func libraryGrid(_ available: CGFloat) -> (columns: Int, cardWidth: CGFloat) {
        let raw = Int((available + libraryGridSpacing) / (140 + libraryGridSpacing))
        let columns = min(max(raw, 2), 5)
        return (columns, (available - libraryGridSpacing * CGFloat(columns - 1)) / CGFloat(columns))
    }
}

/// The type scale (BitChordTypography). The Android app draws each weight a
/// cut lighter than it names to match Apple Music; the iPhone's own SF Pro
/// is used here at those drawn weights.
enum Typo {
    static let displayLarge = Font.system(size: 34, weight: .bold)
    static let headlineLarge = Font.system(size: 30, weight: .bold)
    static let headlineMedium = Font.system(size: 22, weight: .semibold)
    static let titleLarge = Font.system(size: 20, weight: .semibold)
    static let titleMedium = Font.system(size: 16, weight: .medium)
    /// Material's default titleSmall (14, W500), drawn a cut lighter.
    static let titleSmall = Font.system(size: 14, weight: .regular)
    static let bodyLarge = Font.system(size: 16, weight: .regular)
    static let bodyMedium = Font.system(size: 14, weight: .regular)
    /// Material's default labelLarge (14, W500), drawn a cut lighter.
    static let labelLarge = Font.system(size: 14, weight: .regular)
    static let labelMedium = Font.system(size: 12, weight: .medium)
    static let labelSmall = Font.system(size: 11, weight: .medium)

    /// A FontWeight as the Android app names it, drawn one cut lighter.
    static func weight(_ w: Int) -> Font.Weight {
        switch w {
        case 800...: return .bold
        case 700..<800: return .semibold
        case 600..<700: return .medium
        default: return .regular
        }
    }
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

    /// 0xRRGGBB.
    init(hex: UInt32, opacity: Double = 1) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: opacity
        )
    }

    /// One colour in the dark, another in the light.
    init(dark: UInt32, light: UInt32) {
        self.init(UIColor { traits in
            let hex = traits.userInterfaceStyle == .light ? light : dark
            return UIColor(
                red: CGFloat((hex >> 16) & 0xFF) / 255,
                green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255,
                alpha: 1
            )
        })
    }

    /// Hue (0...360), saturation and lightness, as Android's ColorUtils.
    var hsl: (h: Double, s: Double, l: Double) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(self).getRed(&r, green: &g, blue: &b, alpha: &a)
        let maxC = max(r, g, b), minC = min(r, g, b)
        let l = (maxC + minC) / 2
        guard maxC != minC else { return (0, 0, Double(l)) }
        let d = maxC - minC
        let s = l > 0.5 ? d / (2 - maxC - minC) : d / (maxC + minC)
        var h: CGFloat
        if maxC == r { h = (g - b) / d + (g < b ? 6 : 0) } else if maxC == g { h = (b - r) / d + 2 } else { h = (r - g) / d + 4 }
        h *= 60
        return (Double(h), Double(s), Double(l))
    }

    init(h: Double, s: Double, l: Double) {
        let c = (1 - abs(2 * l - 1)) * s
        let x = c * (1 - abs((h / 60).truncatingRemainder(dividingBy: 2) - 1))
        let m = l - c / 2
        let (r, g, b): (Double, Double, Double)
        switch h {
        case ..<60: (r, g, b) = (c, x, 0)
        case ..<120: (r, g, b) = (x, c, 0)
        case ..<180: (r, g, b) = (0, c, x)
        case ..<240: (r, g, b) = (0, x, c)
        case ..<300: (r, g, b) = (x, 0, c)
        default: (r, g, b) = (c, 0, x)
        }
        self.init(red: r + m, green: g + m, blue: b + m)
    }
}

extension View {
    /// The hairline round artwork (thumbnailBorder in SongText.kt): 1pt at 15%.
    func thumbnailBorder(cornerRadius: CGFloat) -> some View {
        overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.15), lineWidth: 1)
        )
    }
}
