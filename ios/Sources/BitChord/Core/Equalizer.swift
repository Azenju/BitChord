import Foundation

/// The equaliser's sections (EqualizerCurve.kt): seven manual bands, the
/// ends shelves and the rest bells, then three tone sections the Dynamic tab
/// drives (a low shelf, a mid bell and a high shelf).
enum EqFilterKind { case bell, lowShelf, highShelf }

struct EqFilterSlot {
    let kind: EqFilterKind
    let frequencyHz: Float
}

enum EqLayout {
    static let manualBandsHz: [Float] = [60, 150, 400, 1_000, 2_500, 6_000, 14_000]
    static let manualQ: Float = 1.0
    static let manualCount = 7
    static let toneLow = 7
    static let toneMid = 8
    static let toneHigh = 9
    static let slotCount = 10
    static let manualRangeDb: Float = 12
    static let toneSteps = 5
    static let toneDbPerStep: Float = 1.2

    static let slots: [EqFilterSlot] = manualBandsHz.enumerated().map { index, hz in
        EqFilterSlot(kind: index == 0 ? .lowShelf : index == manualBandsHz.count - 1 ? .highShelf : .bell, frequencyHz: hz)
    } + [EqFilterSlot(kind: .lowShelf, frequencyHz: 250), EqFilterSlot(kind: .bell, frequencyHz: 1_000),
         EqFilterSlot(kind: .highShelf, frequencyHz: 4_000)]

    /// "60", "1k", "14k": a band's label under its slider.
    static func label(_ hz: Float) -> String {
        hz >= 1_000 ? (hz.truncatingRemainder(dividingBy: 1_000) == 0 ? "\(Int(hz / 1_000))k" : String(format: "%.1fk", hz / 1_000)) : "\(Int(hz))"
    }
}

/// A target curve: a gain and a Q per section, and the make-up taking back
/// half of the loudest boost.
struct EqCurve: Equatable {
    var gainsDb: [Float]
    var qs: [Float]
    var preampDb: Float

    static let flat = EqCurve.of(Array(repeating: 0, count: EqLayout.slotCount), Array(repeating: 0.707, count: EqLayout.slotCount))

    static func of(_ gains: [Float], _ qs: [Float]) -> EqCurve {
        EqCurve(gainsDb: gains, qs: qs, preampDb: preamp(gains, qs))
    }

    /// The Manual tab's seven bands.
    static func manual(_ bandsDb: [Float]) -> EqCurve {
        var gains = Array(repeating: Float(0), count: EqLayout.slotCount)
        var qs = Array(repeating: Float(0.707), count: EqLayout.slotCount)
        for band in 0..<EqLayout.manualCount {
            let value = band < bandsDb.count ? bandsDb[band] : 0
            gains[band] = min(max(value, -EqLayout.manualRangeDb), EqLayout.manualRangeDb)
            qs[band] = EqLayout.manualQ
        }
        return of(gains, qs)
    }

    /// The Dynamic tab's pad: tilt left (warmer) to right (brighter), contour
    /// down (mids scooped) to up (mids forward); broad or focused.
    static func tone(x: Int, y: Int, focused: Bool) -> EqCurve {
        var gains = Array(repeating: Float(0), count: EqLayout.slotCount)
        var qs = Array(repeating: Float(0.707), count: EqLayout.slotCount)
        let steps = EqLayout.toneSteps
        let tilt = Float(min(max(x, -steps), steps)) * EqLayout.toneDbPerStep
        let contour = Float(min(max(y, -steps), steps)) * EqLayout.toneDbPerStep
        gains[EqLayout.toneLow] = -tilt
        gains[EqLayout.toneHigh] = tilt
        gains[EqLayout.toneMid] = contour
        let shelfQ: Float = focused ? 0.9 : 0.5
        let bellQ: Float = focused ? 2.2 : 0.7
        qs[EqLayout.toneLow] = shelfQ
        qs[EqLayout.toneHigh] = shelfQ
        qs[EqLayout.toneMid] = bellQ
        return of(gains, qs)
    }

    private static let responsePoints = 96
    private static let makeupFraction: Float = 0.5

    static func responseFrequency(_ point: Int, points: Int = responsePoints) -> Float {
        Float(20 * pow(1_000, Double(point) / Double(points - 1)))
    }

    private static func preamp(_ gains: [Float], _ qs: [Float]) -> Float {
        var peak: Float = 0
        for point in 0..<responsePoints {
            let hz = responseFrequency(point)
            var sum: Float = 0
            for slot in 0..<EqLayout.slotCount { sum += sectionGainDb(EqLayout.slots[slot], gains[slot], qs[slot], hz) }
            peak = max(peak, sum)
        }
        return -peak * makeupFraction
    }

    /// The whole curve's gain at `hz`, for drawing it.
    func responseDb(at hz: Float) -> Float {
        (0..<EqLayout.slotCount).reduce(Float(0)) { $0 + Self.sectionGainDb(EqLayout.slots[$1], gainsDb[$1], qs[$1], hz) }
    }

    static func sectionGainDb(_ slot: EqFilterSlot, _ gainDb: Float, _ q: Float, _ hz: Float) -> Float {
        guard abs(gainDb) >= 0.01 else { return 0 }
        let a = pow(10, Double(gainDb) / 40)
        let a2 = a * a
        let x = Double(hz / slot.frequencyHz)
        let x2 = x * x
        let qq = Double(q * q)
        let magnitude: Double
        switch slot.kind {
        case .bell:
            let flat = (1 - x2) * (1 - x2)
            magnitude = sqrt((flat + x2 * a2 / qq) / (flat + x2 / (a2 * qq)))
        case .lowShelf:
            let common = x2 * a / qq
            magnitude = a * sqrt(((a - x2) * (a - x2) + common) / ((1 - a * x2) * (1 - a * x2) + common))
        case .highShelf:
            let common = x2 * a / qq
            magnitude = a * sqrt(((1 - a * x2) * (1 - a * x2) + common) / ((a - x2) * (a - x2) + common))
        }
        return Float(20 * log10(magnitude))
    }
}

/// The Manual tab's starting points (EqualizerPreset.kt).
enum EqPreset: String, CaseIterable, Identifiable {
    case flat, acoustic, bassBoost, bassCut, vocal, trebleBoost, trebleCut, loudness, spokenWord,
         electronic, rock, hipHop, jazz, classical, smallSpeakers, lateNight, custom
    var id: String { rawValue }

    var bands: [Float] {
        switch self {
        case .flat: return [0, 0, 0, 0, 0, 0, 0]
        case .acoustic: return [3, 1.5, 0, 1.5, 2.5, 2, 1]
        case .bassBoost: return [6, 4, 1.5, 0, 0, 0, 0]
        case .bassCut: return [-6, -4, -1.5, 0, 0, 0, 0]
        case .vocal: return [-3, -1.5, 1, 3.5, 3, 1, -1]
        case .trebleBoost: return [0, 0, 0, 0, 1.5, 3.5, 5]
        case .trebleCut: return [0, 0, 0, 0, -1.5, -3.5, -5]
        case .loudness: return [6, 3.5, 0, -1.5, -1, 2, 5]
        case .spokenWord: return [-5, -2.5, 1.5, 4, 3.5, 1.5, -2]
        case .electronic: return [5, 3, -1, 0, 1, 3, 4]
        case .rock: return [4, 2.5, -1, -1.5, 1, 3, 3.5]
        case .hipHop: return [6, 4, 0.5, -1, 0.5, 2, 2.5]
        case .jazz: return [3, 1.5, 0, 1, 1.5, 2, 2.5]
        case .classical: return [3, 2, 0, 0, 1, 2.5, 3]
        case .smallSpeakers: return [5, 4, 2, 0.5, 0, -1, -2]
        case .lateNight: return [3, 1, 0, 1.5, 1, -1, -3]
        case .custom: return []
        }
    }

    var label: String {
        switch self {
        case .flat: return "Plat"
        case .acoustic: return "Acoustique"
        case .bassBoost: return "Amplification des basses"
        case .bassCut: return "Atténuation des basses"
        case .vocal: return "Voix"
        case .trebleBoost: return "Amplification des aigus"
        case .trebleCut: return "Atténuation des aigus"
        case .loudness: return "Loudness"
        case .spokenWord: return "Parole"
        case .electronic: return "Électronique"
        case .rock: return "Rock"
        case .hipHop: return "Hip-hop"
        case .jazz: return "Jazz"
        case .classical: return "Classique"
        case .smallSpeakers: return "Petits haut-parleurs"
        case .lateNight: return "Écoute nocturne"
        case .custom: return "Personnalisé"
        }
    }

    /// The preset these bands are, or custom.
    static func matching(_ bands: [Float]) -> EqPreset {
        allCases.first { preset in
            preset != .custom && preset.bands.count == bands.count
                && zip(preset.bands, bands).allSatisfy { abs($0 - $1) < 0.05 }
        } ?? .custom
    }
}

/// What the listener set (AppSettings' equaliser keys), saved as one value.
struct EqSettings: Codable, Equatable {
    enum Mode: String, Codable { case dynamic, manual }

    var enabled = false
    var mode: Mode = .dynamic
    var toneX = 0
    var toneY = 0
    var focused = false
    var bands: [Float] = EqPreset.flat.bands
    /// -1 (left only) … 1 (right only).
    var balance: Float = 0

    var curve: EqCurve {
        guard enabled else { return .flat }
        return mode == .manual ? .manual(bands) : .tone(x: toneX, y: toneY, focused: focused)
    }

    var effectiveBalance: Float { enabled ? min(max(balance, -1), 1) : 0 }
}

/// The ten sections run as trapezoidal state-variable filters
/// (EqualizerProcessor.kt), chasing the target in 64-frame steps so a change
/// glides instead of clicking, then a peak limiter keeps boosts off full scale.
final class EqualizerDSP {
    private(set) var target = EqCurve.flat
    private(set) var targetBalance: Float = 0
    private var channelCount = 0
    private var sampleRate: Float = 0
    private var gainDb = Array(repeating: Float(0), count: EqLayout.slotCount)
    private var q = Array(repeating: Float(0.707), count: EqLayout.slotCount)
    private var preampDb: Float = 0
    private var balance: Float = 0
    private var a1 = Array(repeating: Float(0), count: EqLayout.slotCount)
    private var a2 = Array(repeating: Float(0), count: EqLayout.slotCount)
    private var a3 = Array(repeating: Float(0), count: EqLayout.slotCount)
    private var mixInput = Array(repeating: Float(0), count: EqLayout.slotCount)
    private var mixBand = Array(repeating: Float(0), count: EqLayout.slotCount)
    private var mixLow = Array(repeating: Float(0), count: EqLayout.slotCount)
    private var active: [Int] = []
    private var running = Array(repeating: false, count: EqLayout.slotCount)
    private var state: [Float] = []
    private var channelGain: [Float] = []
    private var limiterRelease: Float = 1
    private var reduction: Float = 1
    private let lock = NSLock()

    static let glideFrames = 64
    static let glideRate: Float = 0.08
    static let settledDb: Float = 0.01
    static let settledBalance: Float = 0.0005
    static let ceiling: Float = 0.985

    init() {}

    /// Aims the equaliser; read at the next block.
    func setTarget(_ curve: EqCurve, balance: Float) {
        lock.lock()
        target = curve
        targetBalance = min(max(balance, -1), 1)
        lock.unlock()
    }

    func configure(sampleRate: Double, channels: Int) {
        self.sampleRate = Float(sampleRate)
        channelCount = channels
        state = Array(repeating: 0, count: channels * EqLayout.slotCount * 2)
        channelGain = Array(repeating: 1, count: channels)
        running = Array(repeating: false, count: EqLayout.slotCount)
        limiterRelease = sampleRate > 0 ? Float(1 - exp(-1 / (0.1 * sampleRate))) : 1
        reduction = 1
        lock.lock()
        gainDb = target.gainsDb
        q = target.qs
        preampDb = target.preampDb
        balance = targetBalance
        lock.unlock()
    }

    /// Whether this block would leave the audio as it is.
    var isIdle: Bool {
        lock.lock()
        defer { lock.unlock() }
        return isFlat(target, targetBalance) && isSettled(target, targetBalance)
    }

    /// Float channels, in place: one pointer per channel, `stride` floats
    /// between a channel's frames (1 when non-interleaved, the channel count
    /// when interleaved).
    func process(_ channels: [UnsafeMutablePointer<Float>], stride: Int = 1, frames: Int) {
        guard frames > 0, channelCount > 0, sampleRate > 0, channels.count >= channelCount else { return }
        lock.lock()
        let curve = target
        let wantBalance = targetBalance
        lock.unlock()
        if isFlat(curve, wantBalance) && isSettled(curve, wantBalance) {
            reduction = 1
            return
        }
        var offset = 0
        while offset < frames {
            let block = min(frames - offset, Self.glideFrames)
            glide(towards: curve, balance: wantBalance)
            prepareSections()
            prepareChannelGains()
            for frame in offset..<(offset + block) {
                var peak: Float = 0
                for channel in 0..<channelCount {
                    var sample = channels[channel][frame * stride]
                    for slot in active { sample = section(slot, channel, sample) }
                    sample *= channelGain[channel]
                    channels[channel][frame * stride] = sample
                    peak = max(peak, abs(sample))
                }
                let wanted = peak > Self.ceiling ? Self.ceiling / peak : 1
                reduction = wanted < reduction ? wanted : reduction + (wanted - reduction) * limiterRelease
                if reduction < 0.9999 {
                    for channel in 0..<channelCount { channels[channel][frame * stride] *= reduction }
                }
            }
            flushDenormals()
            offset += block
        }
    }

    private func isFlat(_ curve: EqCurve, _ balance: Float) -> Bool {
        abs(balance) < Self.settledBalance && abs(curve.preampDb) < Self.settledDb
            && curve.gainsDb.allSatisfy { abs($0) < Self.settledDb }
    }

    private func isSettled(_ curve: EqCurve, _ wantBalance: Float) -> Bool {
        guard abs(balance - wantBalance) < Self.settledBalance, abs(preampDb - curve.preampDb) < Self.settledDb else { return false }
        for slot in 0..<EqLayout.slotCount where abs(gainDb[slot] - curve.gainsDb[slot]) >= Self.settledDb { return false }
        return true
    }

    private func glide(towards curve: EqCurve, balance wantBalance: Float) {
        for slot in 0..<EqLayout.slotCount {
            gainDb[slot] += (curve.gainsDb[slot] - gainDb[slot]) * Self.glideRate
            let from = log(max(q[slot], 0.05)), to = log(max(curve.qs[slot], 0.05))
            q[slot] = exp(from + (to - from) * Self.glideRate)
        }
        preampDb += (curve.preampDb - preampDb) * Self.glideRate
        balance += (wantBalance - balance) * Self.glideRate
    }

    private func prepareSections() {
        active.removeAll(keepingCapacity: true)
        for slot in 0..<EqLayout.slotCount {
            if abs(gainDb[slot]) >= Self.settledDb {
                updateCoefficients(slot)
                active.append(slot)
                running[slot] = true
            } else if running[slot] {
                for channel in 0..<channelCount {
                    let i = (channel * EqLayout.slotCount + slot) * 2
                    state[i] = 0
                    state[i + 1] = 0
                }
                running[slot] = false
            }
        }
    }

    private func updateCoefficients(_ slot: Int) {
        let spec = EqLayout.slots[slot]
        let a = pow(10, gainDb[slot] / 40)
        let qValue = max(q[slot], 0.05)
        let hz = min(max(spec.frequencyHz, 10), sampleRate * 0.45)
        let base = Float(tan(Double.pi * Double(hz) / Double(sampleRate)))
        let g: Float
        let k: Float
        switch spec.kind {
        case .bell:
            g = base
            k = 1 / (qValue * a)
            mixInput[slot] = 1
            mixBand[slot] = k * (a * a - 1)
            mixLow[slot] = 0
        case .lowShelf:
            g = base / a.squareRoot()
            k = 1 / qValue
            mixInput[slot] = 1
            mixBand[slot] = k * (a - 1)
            mixLow[slot] = a * a - 1
        case .highShelf:
            g = base * a.squareRoot()
            k = 1 / qValue
            mixInput[slot] = a * a
            mixBand[slot] = k * (1 - a) * a
            mixLow[slot] = 1 - a * a
        }
        let d = 1 / (1 + g * (g + k))
        a1[slot] = d
        a2[slot] = g * d
        a3[slot] = g * (g * d)
    }

    private func prepareChannelGains() {
        let preamp = pow(10, preampDb / 20)
        if channelCount == 2 {
            channelGain[0] = preamp * min(1, 1 - balance)
            channelGain[1] = preamp * min(1, 1 + balance)
        } else {
            for channel in 0..<channelCount { channelGain[channel] = preamp }
        }
    }

    @inline(__always)
    private func section(_ slot: Int, _ channel: Int, _ input: Float) -> Float {
        let i = (channel * EqLayout.slotCount + slot) * 2
        let ic1 = state[i], ic2 = state[i + 1]
        let v3 = input - ic2
        let v1 = a1[slot] * ic1 + a2[slot] * v3
        let v2 = ic2 + a2[slot] * ic1 + a3[slot] * v3
        state[i] = 2 * v1 - ic1
        state[i + 1] = 2 * v2 - ic2
        return mixInput[slot] * input + mixBand[slot] * v1 + mixLow[slot] * v2
    }

    private func flushDenormals() {
        for slot in active {
            for channel in 0..<channelCount {
                let i = (channel * EqLayout.slotCount + slot) * 2
                if abs(state[i]) < 1e-12 { state[i] = 0 }
                if abs(state[i + 1]) < 1e-12 { state[i + 1] = 0 }
            }
        }
    }
}
