import SwiftUI

/// The four mesh colours (MeshGradient.kt).
struct MeshPalette: Equatable {
    var colors: [Color]

    static let fallback = MeshPalette(colors: [
        Color(hex: 0x3A1C71), Color(hex: 0xD76D77), Color(hex: 0x2B5876), Color(hex: 0xFFAF7B),
    ])

    /// BitChord's own colours, for the welcome pages and Home's sign-in card.
    static let welcome: [MeshPalette] = [
        MeshPalette(colors: [Color(hex: 0xFA2D48), Color(hex: 0x7B2FF7), Color(hex: 0xFF7A45), Color(hex: 0x2E1A8A)]),
        MeshPalette(colors: [Color(hex: 0xFF4E8A), Color(hex: 0xFF9A3C), Color(hex: 0xE0245E), Color(hex: 0x6A1B9A)]),
        MeshPalette(colors: [Color(hex: 0x1E88E5), Color(hex: 0x00BFA5), Color(hex: 0x5E35B1), Color(hex: 0x0D47A1)]),
        MeshPalette(colors: [Color(hex: 0x00C853), Color(hex: 0x00B8D4), Color(hex: 0x7C4DFF), Color(hex: 0x1A237E)]),
        MeshPalette(colors: [Color(hex: 0xD500F9), Color(hex: 0xFF4081), Color(hex: 0x651FFF), Color(hex: 0x4A148C)]),
        MeshPalette(colors: [Color(hex: 0xFFB300), Color(hex: 0xFF5252), Color(hex: 0xF06292), Color(hex: 0x6D2E46)]),
    ]

    /// Saturation up a third, lightness held between 0.28 and 0.58.
    var tunedSlots: [Color] {
        Array((colors.isEmpty ? MeshPalette.fallback.colors : colors) + MeshPalette.fallback.colors)
            .prefix(4)
            .map { color in
                let hsl = color.hsl
                return Color(h: hsl.h, s: min(hsl.s * 1.35, 1), l: min(max(hsl.l, 0.28), 0.58))
            }
    }

    /// The base under the blobs: the first colour at 12% lightness.
    var base: Color {
        let hsl = (tunedSlots.first ?? .black).hsl
        return Color(h: hsl.h, s: hsl.s, l: 0.12)
    }
}

/// Four soft colour blobs blurred into a mesh, the Apple Music backdrop
/// (MeshGradientBackground). `continuous` keeps them orbiting.
struct MeshGradientBackground: View {
    var palette: MeshPalette
    var continuous = false
    var paused = false
    var driftMillis: Double = 8_000
    var blurRadius: CGFloat = 64
    var colorFade: Double = 1.4
    /// "Mode haute performance": every frame the screen draws, not 30 a second.
    @AppStorage(PerformanceMode.enabledKey) private var highPerformance = false

    private var frameInterval: Double? { highPerformance ? nil : 1.0 / 30 }

    private static let anchors: [CGPoint] = [
        CGPoint(x: 0.20, y: 0.25), CGPoint(x: 0.80, y: 0.20), CGPoint(x: 0.75, y: 0.80), CGPoint(x: 0.25, y: 0.75),
    ]
    private static let speeds: [Double] = [1, -0.7, 0.85, -1.15]

    var body: some View {
        TimelineView(.animation(minimumInterval: frameInterval, paused: !continuous || paused)) { context in
            let drift = continuous
                ? context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: driftMillis * 4 / 1000)
                    / (driftMillis * 4 / 1000) * 2 * .pi
                : 0
            let slots = palette.tunedSlots
            Canvas { context, size in
                for (index, color) in slots.enumerated() {
                    let anchor = Self.anchors[index]
                    let center = CGPoint(
                        x: (anchor.x + 0.16 * cos(drift * Self.speeds[index] + Double(index) * 1.7)) * size.width,
                        y: (anchor.y + 0.16 * sin(drift * Self.speeds[index] * 0.9 + Double(index) * 2.3)) * size.height
                    )
                    let radius = max(size.width, size.height) * 0.62
                    let stops = (0...8).map { i -> Gradient.Stop in
                        let t = Double(i) / 8
                        let smoother = t * t * t * (t * (t * 6 - 15) + 10)
                        return .init(color: color.opacity(0.85 * (1 - smoother)), location: t)
                    }
                    context.fill(
                        Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)),
                        with: .radialGradient(Gradient(stops: stops), center: center, startRadius: 0, endRadius: radius)
                    )
                }
                context.fill(Path(CGRect(origin: .zero, size: size)),
                             with: .linearGradient(Gradient(colors: [.black.opacity(0.10), .black.opacity(0.38)]),
                                                   startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
            }
            .background(palette.base)
            .blur(radius: blurRadius)
            .scaleEffect(1.3)
        }
        .clipped()
        .animation(.easeInOut(duration: colorFade), value: palette)
    }
}

/// Steps through the palettes, one every 3.6 s (cyclingMeshPalette).
struct CyclingMesh: View {
    var palettes: [MeshPalette] = MeshPalette.welcome
    var running = true
    var blurRadius: CGFloat = 36
    var driftMillis: Double = 6_000
    @State private var step = 0

    var body: some View {
        MeshGradientBackground(
            palette: palettes[step % palettes.count],
            continuous: true,
            paused: !running,
            driftMillis: driftMillis,
            blurRadius: blurRadius,
            colorFade: 3.6
        )
        .task(id: running) {
            guard running else { return }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 3_600_000_000)
                if Task.isCancelled { break }
                step += 1
            }
        }
    }
}
