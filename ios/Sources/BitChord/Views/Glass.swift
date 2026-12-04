import SwiftUI
import UIKit

// The Android app draws iOS 26's Liquid Glass by hand (LiquidGlass.kt,
// GlassNavBar.kt, the player's glass discs). Here it is the real thing on
// iOS 26, and a material with the same rim on earlier versions.

extension View {
    /// Liquid Glass in `shape`; a thin material with a light rim before iOS 26.
    func glass<S: Shape>(_ shape: S, tint: Color? = nil, interactive: Bool = false) -> some View {
        modifier(GlassSurface(shape: shape, tint: tint, interactive: interactive))
    }

    /// Glass in a capsule.
    func glassCapsule(tint: Color? = nil, interactive: Bool = false) -> some View {
        glass(Capsule(), tint: tint, interactive: interactive)
    }
}

/// The glass itself, following the appearance settings as they change.
private struct GlassSurface<S: Shape>: ViewModifier {
    let shape: S
    let tint: Color?
    let interactive: Bool
    @AppStorage(AppPrefs.reduceDynamicBlur) private var reduceDynamicBlur = false
    @AppStorage(AppPrefs.liquidGlass) private var liquidGlass = true
    @AppStorage(AppPrefs.glassPerformance) private var glassPerformance = false

    @ViewBuilder func body(content: Content) -> some View {
        if reduceDynamicBlur {
            // "Réduire le flou dynamique": a solid fill in place of frosted glass.
            content
                .background {
                    shape.fill(Theme.surfaceVariant)
                    if let tint { shape.fill(tint.opacity(0.35)) }
                }
                .overlay(shape.stroke(Theme.outline, lineWidth: 1))
        } else if #available(iOS 26.0, *) {
            if liquidGlass {
                // "Meilleures performances du verre": the glass no longer reacts to touch.
                content.glassEffect(interactive && !glassPerformance ? Glass.regular.tint(tint).interactive() : Glass.regular.tint(tint),
                                    in: shape)
            } else {
                frosted(content)
            }
        } else {
            frosted(content)
        }
    }

    /// The frosted material with a light rim: glass before iOS 26, or with "Verre liquide" off.
    private func frosted(_ content: Content) -> some View {
        content
            .background {
                shape.fill(.ultraThinMaterial)
                if let tint { shape.fill(tint.opacity(0.35)) }
            }
            .overlay(shape.stroke(LinearGradient(
                colors: [.white.opacity(0.42), .white.opacity(0.12)],
                startPoint: .top, endPoint: .bottom
            ), lineWidth: 1))
    }
}

/// A glyph in a glass disc: the player's star and ⋯, the pages' shuffle.
struct GlassCircleButton: View {
    let systemImage: String
    var size: CGFloat = 34
    var glyph: CGFloat = 16
    var active = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: glyph, weight: .semibold))
                .frame(width: size, height: size)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glass(Circle(), tint: active ? .white.opacity(0.3) : nil, interactive: true)
    }
}

/// Play / Shuffle on album and playlist pages: white when `filled`, glass otherwise.
struct ActionPill: View {
    let title: String
    let systemImage: String
    var filled = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.system(size: 16, weight: .semibold))
                .labelStyle(PillLabelStyle())
                .foregroundStyle(filled ? Color.black : Color.primary)
                .frame(maxWidth: .infinity)
                .frame(height: 50)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .background { if filled { Capsule().fill(.white) } }
        .modifier(GlassIf(enabled: !filled))
    }

    private struct PillLabelStyle: LabelStyle {
        func makeBody(configuration: Configuration) -> some View {
            HStack(spacing: 8) {
                configuration.icon.font(.system(size: 15, weight: .bold))
                configuration.title
            }
        }
    }

    private struct GlassIf: ViewModifier {
        let enabled: Bool
        @ViewBuilder func body(content: Content) -> some View {
            if enabled { content.glassCapsule(interactive: true) } else { content }
        }
    }
}

/// Section heading shared by Home, Explore and Library (SectionHeader in HomeScreen.kt).
// MARK: Wordmark

/// BitChord's three-wave mark (ic_logo.xml, viewport 730 × 484).
struct BitChordMark: Shape {
    static let aspect: CGFloat = 730 / 484
    private static let pathData = "M6.73729,316.937C20.201,294.159 49.6986,286.649 72.4033,300.174H72.4277C237.603,398.282 510.121,407.302 667.823,359.439C693.147,351.759 719.927,366.055 727.602,391.378C735.276,416.715 720.992,443.477 695.649,451.176C514.618,506.132 213.674,495.514 23.5058,382.622C0.678772,369.103 -6.78757,339.685 6.73729,316.937ZM77.8135,154.865C89.38,136.046 113.982,130.11 132.77,141.676C270.528,226.369 480.519,250.891 643.46,201.43C664.592,195.047 686.911,206.957 693.324,228.052C699.689,249.184 687.774,271.46 666.679,277.886C480.555,334.36 249.169,307.004 90.9707,209.79C72.1827,198.224 66.247,173.628 77.8135,154.865ZM140.542,15.3012C149.722,0.246392 169.428,-4.52761 184.482,4.71335C304.811,78.2128 456.29,94.8593 634.684,54.101C651.874,50.1843 669.01,60.9551 672.927,78.1518C676.862,95.3486 666.134,112.484 648.9,116.401C453.677,161.021 286.219,141.799 151.129,59.2417C136.074,50.0006 131.301,30.3561 140.542,15.3012Z"
    private static let unit: Path = SVGPath.parse(pathData)

    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width / 730, rect.height / 484)
        let dx = rect.minX + (rect.width - 730 * scale) / 2
        let dy = rect.minY + (rect.height - 484 * scale) / 2
        return Self.unit.applying(CGAffineTransform(a: scale, b: 0, c: 0, d: scale, tx: dx, ty: dy))
    }
}

/// The mark and the name, as at the top of Android's home.
struct Wordmark: View {
    var height: CGFloat = 30

    var body: some View {
        HStack(spacing: height * 0.32) {
            BitChordMark()
                .frame(width: height * BitChordMark.aspect, height: height)
            Text("BitChord")
                .font(.system(size: height * 1.05, weight: .bold))
                .tracking(-0.5)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("BitChord")
    }
}

/// Absolute SVG path data: M, L, H, V, C, Z (what the app's vectors use).
enum SVGPath {
    static func parse(_ data: String) -> Path {
        var path = Path()
        var tokens: [String] = []
        var number = ""
        func flush() { if !number.isEmpty { tokens.append(number); number = "" } }
        for char in data {
            if char.isLetter {
                flush(); tokens.append(String(char))
            } else if char == "," || char == " " || char == "\n" {
                flush()
            } else if char == "-", !number.isEmpty, !number.hasSuffix("e") {
                flush(); number = "-"
            } else {
                number.append(char)
            }
        }
        flush()

        var index = 0
        var command = "M"
        var current = CGPoint.zero
        func next() -> CGFloat {
            defer { index += 1 }
            return index < tokens.count ? CGFloat(Double(tokens[index]) ?? 0) : 0
        }
        while index < tokens.count {
            if let first = tokens[index].first, first.isLetter {
                command = tokens[index]
                index += 1
                if command == "Z" || command == "z" { path.closeSubpath(); continue }
            }
            switch command {
            case "M":
                current = CGPoint(x: next(), y: next()); path.move(to: current); command = "L"
            case "L":
                current = CGPoint(x: next(), y: next()); path.addLine(to: current)
            case "H":
                current = CGPoint(x: next(), y: current.y); path.addLine(to: current)
            case "V":
                current = CGPoint(x: current.x, y: next()); path.addLine(to: current)
            case "C":
                let c1 = CGPoint(x: next(), y: next()), c2 = CGPoint(x: next(), y: next())
                current = CGPoint(x: next(), y: next())
                path.addCurve(to: current, control1: c1, control2: c2)
            default:
                index += 1
            }
        }
        return path
    }
}

// MARK: Artwork colours

/// The colours a page and the player take from the artwork (ArtworkPalette.kt):
/// a dark base to fade the picture into, and a lighter tone for text accents.
struct ArtPalette: Equatable {
    var base: Color
    var accent: Color

    static let fallback = ArtPalette(base: Color(white: 0.11), accent: Color(white: 0.75))

    private static let cache = NSCache<NSURL, UIImage>()

    static func image(for url: URL?) async -> UIImage? {
        guard let url else { return nil }
        if let hit = cache.object(forKey: url as NSURL) { return hit }
        guard let result = try? await URLSession.shared.data(from: url), let image = UIImage(data: result.0) else { return nil }
        cache.setObject(image, forKey: url as NSURL)
        return image
    }

    static func load(_ url: URL?) async -> ArtPalette {
        guard let image = await image(for: url) else { return .fallback }
        return from(image)
    }

    /// Apple's own colours for an artist's picture (keyColors), held to the
    /// same dark page and bright tint as a palette read off the image.
    static func from(background: UInt32, accent: UInt32) -> ArtPalette {
        func hsb(_ rgb: UInt32) -> (CGFloat, CGFloat, CGFloat) {
            let color = UIColor(red: CGFloat((rgb >> 16) & 0xFF) / 255, green: CGFloat((rgb >> 8) & 0xFF) / 255,
                                blue: CGFloat(rgb & 0xFF) / 255, alpha: 1)
            var hue: CGFloat = 0, sat: CGFloat = 0, bri: CGFloat = 0, alpha: CGFloat = 0
            color.getHue(&hue, saturation: &sat, brightness: &bri, alpha: &alpha)
            return (hue, sat, bri)
        }
        let (hue, sat, bri) = hsb(background)
        let (tintHue, tintSat, tintBri) = hsb(accent)
        let base = UIColor(hue: hue, saturation: min(sat * 1.1, 0.85), brightness: min(max(bri * 0.55, 0.16), 0.38), alpha: 1)
        let tint = UIColor(hue: tintHue, saturation: min(tintSat, 0.55), brightness: max(tintBri, 0.85), alpha: 1)
        return ArtPalette(base: Color(base), accent: Color(tint))
    }

    /// Averages a 16 × 16 copy, leaning on saturated pixels so a grey border
    /// doesn't win over the picture's actual colour.
    static func from(_ image: UIImage) -> ArtPalette {
        guard let cg = image.cgImage else { return .fallback }
        let side = 16
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        guard let context = CGContext(
            data: &pixels, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return .fallback }
        context.interpolationQuality = .medium
        context.draw(cg, in: CGRect(x: 0, y: 0, width: side, height: side))
        var r = 0.0, g = 0.0, b = 0.0, total = 0.0
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let pr = Double(pixels[i]) / 255, pg = Double(pixels[i + 1]) / 255, pb = Double(pixels[i + 2]) / 255
            let saturation = max(pr, pg, pb) - min(pr, pg, pb)
            let weight = 0.15 + saturation * saturation * 4
            r += pr * weight; g += pg * weight; b += pb * weight; total += weight
        }
        guard total > 0 else { return .fallback }
        let color = UIColor(red: r / total, green: g / total, blue: b / total, alpha: 1)
        var hue: CGFloat = 0, sat: CGFloat = 0, bri: CGFloat = 0, alpha: CGFloat = 0
        color.getHue(&hue, saturation: &sat, brightness: &bri, alpha: &alpha)
        let base = UIColor(hue: hue, saturation: min(sat * 1.1, 0.85), brightness: min(max(bri * 0.55, 0.16), 0.38), alpha: 1)
        let accent = UIColor(hue: hue, saturation: min(sat, 0.55), brightness: max(bri, 0.85), alpha: 1)
        return ArtPalette(base: Color(base), accent: Color(accent))
    }
}
