import SwiftUI
import UIKit

// The Replay year story's motion (ReplayYearMotion.kt): every animation on a
// card is a function of the card's one clock, so holding the card freezes the
// whole scene, and each animation writes down the haptic it lands with.

/// What a card's moments are felt as.
enum YearHaptic: Int, Comparable {
    case tick = 1, tap, slam

    static func < (a: YearHaptic, b: YearHaptic) -> Bool { a.rawValue < b.rawValue }

    @MainActor func play() {
        switch self {
        case .tick: UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: 0.55)
        case .tap: UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        case .slam: UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
        }
    }
}

/// One card's haptics: what to strike, and when, in ms into the card. Filled
/// in by the animations as the card is drawn; two at one moment are one beat,
/// the stronger.
final class HapticBeats {
    private var at: [Int: YearHaptic] = [:]

    func add(_ ms: Int, _ haptic: YearHaptic) {
        if let had = at[ms], had >= haptic { return }
        at[ms] = haptic
    }

    /// The strongest beat after `after` up to and including `until`.
    func strongest(after: Double, until: Double) -> YearHaptic? {
        guard until > after else { return nil }
        let from = Int(after.rounded(.down)) + 1
        let to = Int(until.rounded(.down))
        guard to >= from else { return nil }
        return at.filter { $0.key >= from && $0.key <= to }.values.max()
    }
}

/// The time on the card being shown, in ms since it arrived.
struct SlideClock {
    var elapsed: Double
    var reduceMotion: Bool
    var beats: HapticBeats? = nil

    /// A card that has finished: everything landed, nothing felt.
    static func settled(reduceMotion: Bool = false) -> SlideClock {
        SlideClock(elapsed: 1_000_000, reduceMotion: reduceMotion)
    }

    func beat(_ ms: Int, _ haptic: YearHaptic) {
        beats?.add(ms, haptic)
    }
}

// MARK: Curves

func yearWindow(_ t: Double, _ start: Int, _ duration: Int) -> Double {
    min(max((t - Double(start)) / Double(max(duration, 1)), 0), 1)
}

func easeOutCubic(_ x: Double) -> Double { 1 - pow(1 - x, 3) }

func easeInOutCubic(_ x: Double) -> Double {
    x < 0.5 ? 4 * x * x * x : 1 - pow(-2 * x + 2, 3) / 2
}

/// Past the end and back: the overshoot the entrances land with.
func easeOutBack(_ x: Double, overshoot: Double = 1.70158) -> Double {
    let c3 = overshoot + 1
    let y = x - 1
    return 1 + c3 * y * y * y + overshoot * y * y
}

// MARK: Entrances

extension View {
    /// Arrives at `start`: rises, slides, grows and turns into place with a
    /// small overshoot. With motion reduced it only fades.
    func enter(_ clock: SlideClock, _ start: Int, duration: Int = 560, fromY: CGFloat = 36, fromX: CGFloat = 0,
               fromScale: CGFloat = 1, fromRotation: Double = 0, haptic: YearHaptic? = .tick) -> some View {
        if let haptic { clock.beat(start + duration * 45 / 100, haptic) }
        let p = yearWindow(clock.elapsed, start, duration)
        let e = clock.reduceMotion ? 1 : easeOutBack(p)
        let scale = fromScale + (1 - fromScale) * CGFloat(e)
        return self
            .scaleEffect(scale)
            .rotationEffect(.degrees(fromRotation * (1 - e)))
            .offset(x: fromX * CGFloat(1 - e), y: fromY * CGFloat(1 - e))
            .opacity(easeOutCubic(min(p * 1.6, 1)))
    }

    /// The big reveal: drops in from far too big, lands hard, and shakes as it hits.
    func slam(_ clock: SlideClock, _ start: Int, duration: Int = 480, from: CGFloat = 2.6) -> some View {
        clock.beat(start + duration * 6 / 10, .slam)
        let t = clock.elapsed
        let p = yearWindow(t, start, duration)
        let scale = clock.reduceMotion ? 1 : from + (1 - from) * CGFloat(easeOutBack(p, overshoot: 1.2))
        let after = t - Double(start + duration)
        var dx: CGFloat = 0
        var turn: Double = 0
        if !clock.reduceMotion && after >= 0 && after <= 420 {
            let decay = exp(-after / 90)
            dx = CGFloat(sin(after / 14) * 14 * decay)
            turn = sin(after / 19) * 2.2 * decay
        }
        return self
            .scaleEffect(scale)
            .rotationEffect(.degrees(turn))
            .offset(x: dx)
            .opacity(easeOutCubic(min(p * 2.2, 1)))
    }

    /// The whole card jolts as a slam lands under it.
    func shake(_ clock: SlideClock, at: Int) -> some View {
        let after = clock.elapsed - Double(at)
        var dx: CGFloat = 0
        var dy: CGFloat = 0
        if !clock.reduceMotion && after >= 0 && after <= 420 {
            let decay = exp(-after / 110)
            dx = CGFloat(sin(after / 11) * 7 * decay)
            dy = CGFloat(cos(after / 13) * 5 * decay)
        }
        return offset(x: dx, y: dy)
    }

    /// A slow swell once `start` has passed, so nothing is ever quite still.
    func breathe(_ clock: SlideClock, _ start: Int, amount: Double = 0.025, period: Double = 2_600) -> some View {
        let after = clock.elapsed - Double(start)
        var scale: CGFloat = 1
        if !clock.reduceMotion && after > 0 {
            let ramp = min(after / 600, 1)
            scale = CGFloat(1 + amount * ramp * sin(2 * .pi * after / period))
        }
        return scaleEffect(scale)
    }
}

// MARK: Words

/// A sentence arriving a word at a time, each word rising and turning into
/// place a beat after the one before (KineticText). The emphasised runs are
/// heavy, the rest light.
struct KineticText: View {
    struct Run {
        var text: String
        var bold: Bool
    }

    let runs: [Run]
    let start: Int
    let size: CGFloat
    var lineHeight: CGFloat? = nil
    var tracking: CGFloat = -0.5
    var stagger = 55
    var color: Color = .white
    let clock: SlideClock

    var body: some View {
        let words = runs.flatMap { run in
            run.text.split(separator: " ").map { (String($0), run.bold) }
        }
        WordFlow(spacing: size * 0.26, lineSpacing: max((lineHeight ?? size * 1.13) - size * 1.2, 0)) {
            ForEach(Array(words.enumerated()), id: \.offset) { index, word in
                Text(word.0)
                    .font(.system(size: size, weight: word.1 ? .black : .medium))
                    .tracking(tracking)
                    .foregroundStyle(word.1 ? color : color.opacity(0.82))
                    .fixedSize()
                    .enter(clock, start + index * stagger, fromY: 30, fromRotation: index % 2 == 0 ? 7 : -5)
            }
        }
    }
}

/// A number running up to `target`, fast at first and settling onto it (CountUp).
struct CountUp: View {
    let target: Int64
    let start: Int
    let duration: Int
    let size: CGFloat
    var color: Color = .white
    let clock: SlideClock

    private static let ticks = 14

    var body: some View {
        for k in 1..<Self.ticks {
            let p = 1 - cbrt(1 - Double(k) / Double(Self.ticks))
            clock.beat(start + Int(Double(duration) * p), .tick)
        }
        clock.beat(start + duration, .tap)
        let p = clock.reduceMotion ? 1 : easeOutCubic(yearWindow(clock.elapsed, start, duration))
        return Text(ReplayFormat.grouped(Int64(Double(target) * p)))
            .font(.system(size: size, weight: .black))
            .tracking(-3)
            .foregroundStyle(color)
            .lineLimit(1)
            .minimumScaleFactor(0.5)
    }
}

// MARK: Decoration

/// A burst of confetti from the middle of its box at `at` (Burst).
struct Burst: View {
    let at: Int
    let colors: [Color]
    var count = 56
    var seed: UInt64 = 7
    let clock: SlideClock

    private static let seconds = 1.6

    var body: some View {
        if !clock.reduceMotion {
            let parts = Self.parts(count: count, seed: seed)
            Canvas { context, size in
                let t = CGFloat((clock.elapsed - Double(at)) / 1000)
                guard t >= 0, t <= CGFloat(Self.seconds), !colors.isEmpty else { return }
                let fade = Double(1 - pow(t / CGFloat(Self.seconds), 2))
                let reach: CGFloat = min(size.width, size.height) / 2
                let gravity: CGFloat = reach * 0.9
                let drag: CGFloat = 1 - exp(-t * 3.2)
                for part in parts {
                    let speed: CGFloat = part.speed * reach * 1.7
                    let x: CGFloat = size.width / 2 + cos(part.angle) * speed * drag / 3.2
                    let y: CGFloat = size.height / 2 + sin(part.angle) * speed * drag / 3.2 + gravity * t * t * 0.5
                    let color = colors[min(Int(part.pick * CGFloat(colors.count)), colors.count - 1)].opacity(fade)
                    if part.pick > 0.5 {
                        var fleck = context
                        fleck.translateBy(x: x, y: y)
                        fleck.rotate(by: .degrees(Double(part.spin + t * 540)))
                        fleck.fill(Path(CGRect(x: -part.side / 2, y: -part.side / 4, width: part.side, height: part.side / 2)),
                                   with: .color(color))
                    } else {
                        let r: CGFloat = part.side / 2.6
                        context.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)), with: .color(color))
                    }
                }
            }
            .allowsHitTesting(false)
        }
    }

    private struct Part {
        var angle: CGFloat
        var speed: CGFloat
        var spin: CGFloat
        var side: CGFloat
        var pick: CGFloat
    }

    private static func parts(count: Int, seed: UInt64) -> [Part] {
        var state = seed &* 6364136223846793005 &+ 1442695040888963407
        func next() -> CGFloat {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return CGFloat(Double(state >> 11) / Double(UInt64(1) << 53))
        }
        return (0..<count).map { _ in
            Part(angle: next() * 2 * .pi, speed: 0.45 + next() * 0.75, spin: next() * 360,
                 side: 4 + next() * 7, pick: next())
        }
    }
}

/// Slow rings turning behind a card's subject, in the card's colour (OrbitRings).
struct OrbitRings: View {
    let start: Int
    let color: Color
    let clock: SlideClock

    var body: some View {
        Canvas { context, size in
            let t = clock.elapsed
            let grow = easeOutCubic(yearWindow(t, start, 900))
            guard grow > 0 else { return }
            let turn = clock.reduceMotion ? 0 : t / 40
            let base = min(size.width, size.height) / 2
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            for i in 0..<3 {
                let radius = base * (0.62 + CGFloat(i) * 0.17) * CGFloat(grow)
                let rotation = turn * (i % 2 == 0 ? 1 : -0.7) + Double(i) * 40
                var arc = Path()
                arc.addArc(center: center, radius: radius, startAngle: .degrees(rotation),
                           endAngle: .degrees(rotation + 250 - Double(i) * 50), clockwise: false)
                context.stroke(arc, with: .color(color.opacity(0.55 - Double(i) * 0.14)),
                               lineWidth: 2.5 - CGFloat(i) * 0.5)
            }
        }
        .allowsHitTesting(false)
    }
}
