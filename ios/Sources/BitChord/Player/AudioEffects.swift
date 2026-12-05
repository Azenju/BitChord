import AVFoundation
import MediaToolbox

/// BitChord's own audio stage (EqualizerProcessor in the Android DSP chain):
/// an MTAudioProcessingTap on each track's player item running the
/// equaliser and balance, and the silence watch "Ignorer les silences" uses.
/// AVPlayer offers no tap on HLS, so an HLS stream plays untouched.
@MainActor
final class AudioEffects: ObservableObject {
    static let shared = AudioEffects()

    static let settingsKey = "audio.equalizer"
    static let skipSilenceKey = "player.skipSilence"
    static let spatialKey = "player.spatialAudio"

    @Published var settings: EqSettings {
        didSet {
            // A JSON string rather than data, so a backup carries it.
            if let data = try? JSONEncoder().encode(settings) {
                UserDefaults.standard.set(String(decoding: data, as: UTF8.self), forKey: Self.settingsKey)
            }
            push()
        }
    }

    /// Whether the track playing could take the equaliser (false for HLS).
    @Published private(set) var tapActive = true

    private var contexts: [WeakContext] = []

    private init() {
        if let text = UserDefaults.standard.string(forKey: Self.settingsKey),
           let saved = try? JSONDecoder().decode(EqSettings.self, from: Data(text.utf8)) {
            settings = saved
        } else {
            settings = EqSettings()
        }
    }

    var skipSilence: Bool { UserDefaults.standard.bool(forKey: Self.skipSilenceKey) }

    /// Called when the settings move: every live tap aims at the new curve.
    private func push() {
        contexts.removeAll { $0.context == nil }
        let curve = settings.curve
        let balance = settings.effectiveBalance
        for weak in contexts { weak.context?.dsp.setTarget(curve, balance: balance) }
    }

    /// Re-reads the equaliser from storage (after a restore).
    func reload() {
        if let text = UserDefaults.standard.string(forKey: Self.settingsKey),
           let saved = try? JSONDecoder().decode(EqSettings.self, from: Data(text.utf8)) {
            settings = saved
        }
    }

    /// Puts the tap on `item`'s audio track. `onSilence` is told, on the main
    /// thread, where a silence of more than a second ends so far.
    func attach(to item: AVPlayerItem, asset: AVURLAsset, isHLS: Bool, onSilence: @escaping @MainActor (Double, Double) -> Void) {
        // Spatial audio: stereo widened by the system too, or multichannel only.
        item.allowedAudioSpatializationFormats = UserDefaults.standard.bool(forKey: Self.spatialKey)
            ? .monoStereoAndMultichannel : .multichannel
        tapActive = !isHLS
        guard !isHLS else { return }
        let context = TapContext()
        context.dsp.setTarget(settings.curve, balance: settings.effectiveBalance)
        context.watchSilence = skipSilence
        context.onSilence = { start, end in
            DispatchQueue.main.async { MainActor.assumeIsolated { onSilence(start, end) } }
        }
        contexts.removeAll { $0.context == nil }
        contexts.append(WeakContext(context: context))
        Task { [weak item] in
            guard let track = try? await asset.loadTracks(withMediaType: .audio).first,
                  let tap = Self.makeTap(context) else { return }
            let parameters = AVMutableAudioMixInputParameters(track: track)
            parameters.audioTapProcessor = tap
            let mix = AVMutableAudioMix()
            mix.inputParameters = [parameters]
            item?.audioMix = mix
        }
    }

    func setSkipSilence(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: Self.skipSilenceKey)
        contexts.removeAll { $0.context == nil }
        for weak in contexts { weak.context?.watchSilence = on }
    }

    private struct WeakContext {
        weak var context: TapContext?
    }

    // MARK: The tap

    private static func makeTap(_ context: TapContext) -> MTAudioProcessingTap? {
        var callbacks = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0,
            clientInfo: UnsafeMutableRawPointer(Unmanaged.passRetained(context).toOpaque()),
            init: tapInit,
            finalize: tapFinalize,
            prepare: tapPrepare,
            unprepare: nil,
            process: tapProcess
        )
        var tap: MTAudioProcessingTap?
        let status = MTAudioProcessingTapCreate(kCFAllocatorDefault, &callbacks, kMTAudioProcessingTapCreationFlag_PostEffects, &tap)
        return status == noErr ? tap : nil
    }
}

/// What one tap holds: its filters, the stream's layout, and the silence watch.
final class TapContext {
    let dsp = EqualizerDSP()
    var nonInterleaved = true
    var isFloat = true
    var channels = 0
    var sampleRate = 44_100.0
    var watchSilence = false
    var onSilence: ((Double, Double) -> Void)?
    /// Where the current quiet stretch began, in the item's seconds.
    var silenceStart: Double?
    var pointers: [UnsafeMutablePointer<Float>] = []
}

private func context(of tap: MTAudioProcessingTap) -> TapContext {
    Unmanaged<TapContext>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
}

private let tapInit: MTAudioProcessingTapInitCallback = { _, clientInfo, storageOut in
    storageOut.pointee = clientInfo
}

private let tapFinalize: MTAudioProcessingTapFinalizeCallback = { tap in
    Unmanaged<TapContext>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).release()
}

private let tapPrepare: MTAudioProcessingTapPrepareCallback = { tap, _, format in
    let ctx = context(of: tap)
    let description = format.pointee
    ctx.isFloat = description.mFormatFlags & kAudioFormatFlagIsFloat != 0 && description.mBitsPerChannel == 32
    ctx.nonInterleaved = description.mFormatFlags & kAudioFormatFlagIsNonInterleaved != 0
    ctx.channels = Int(description.mChannelsPerFrame)
    ctx.sampleRate = description.mSampleRate
    ctx.dsp.configure(sampleRate: description.mSampleRate, channels: ctx.channels)
    ctx.pointers.reserveCapacity(max(ctx.channels, 2))
}

private let tapProcess: MTAudioProcessingTapProcessCallback = { tap, frameCount, _, bufferList, framesOut, flagsOut in
    var range = CMTimeRange()
    guard MTAudioProcessingTapGetSourceAudio(tap, frameCount, bufferList, flagsOut, &range, framesOut) == noErr else { return }
    let ctx = context(of: tap)
    guard ctx.isFloat, ctx.channels > 0 else { return }
    let frames = Int(framesOut.pointee)
    let buffers = UnsafeMutableAudioBufferListPointer(bufferList)
    ctx.pointers.removeAll(keepingCapacity: true)
    var stride = 1
    if ctx.nonInterleaved {
        for buffer in buffers {
            if let data = buffer.mData { ctx.pointers.append(data.assumingMemoryBound(to: Float.self)) }
        }
    } else if let data = buffers.first?.mData {
        let base = data.assumingMemoryBound(to: Float.self)
        for channel in 0..<ctx.channels { ctx.pointers.append(base + channel) }
        stride = ctx.channels
    }
    guard ctx.pointers.count >= ctx.channels else { return }
    if ctx.watchSilence, range.start.isNumeric {
        var peak: Float = 0
        for channel in 0..<ctx.channels {
            let pointer = ctx.pointers[channel]
            for frame in 0..<frames { peak = max(peak, abs(pointer[frame * stride])) }
        }
        let start = range.start.seconds
        let end = start + Double(frames) / ctx.sampleRate
        // About -54 dBFS: quiet enough to be silence, loud enough to ignore dither.
        if peak < 0.002 {
            if ctx.silenceStart == nil { ctx.silenceStart = start }
            // Each further second of quiet is reported again.
            if let began = ctx.silenceStart, end - began > 1 {
                ctx.silenceStart = end
                ctx.onSilence?(began, end)
            }
        } else {
            ctx.silenceStart = nil
        }
    }
    ctx.dsp.process(ctx.pointers, stride: stride, frames: frames)
}
