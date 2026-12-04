import AVFoundation
import SwiftUI
import UIKit

/// A music video's picture, the way the web player's videoDeck plays one
/// (MusicVideoEngine): a second AVPlayer, muted, held to the main player's
/// clock. The audio stays where it is and stays the clock; the picture
/// follows it, its rate nudged a few percent for small drift, a seek for a
/// large one. It streams only while a surface wants it, so a music video
/// playing with the player shut costs no more data than the song.
@MainActor
final class MusicVideoEngine: ObservableObject {
    static let shared = MusicVideoEngine()

    let player = AVPlayer()
    /// The picture's width over its height.
    @Published private(set) var aspect: CGFloat = 16 / 9
    /// The heights the playing video offers, lowest first.
    @Published private(set) var heights: [Int] = []
    /// The height held, or nil to choose by the connection. Remembered.
    @Published var heldHeight: Int? = UserDefaults.standard.object(forKey: "video.height") as? Int {
        didSet {
            UserDefaults.standard.set(heldHeight, forKey: "video.height")
            if let renditions = loaded?.renditions { show(pick(renditions)) }
        }
    }
    @Published private(set) var playingHeight: Int?
    @Published private(set) var failed = false

    private var surfaces = 0
    private var videoId: String?
    private var loaded: (videoId: String, renditions: [VideoRendition])?
    private var loadTask: Task<Void, Never>?
    private var syncTimer: Timer?
    private weak var clock: AVPlayer?

    /// Past this the picture jumps to the audio; under it, its rate is nudged.
    static let seekThreshold = 0.6

    private init() {
        player.isMuted = true
        player.automaticallyWaitsToMinimizeStalling = false
        player.preventsDisplaySleepDuringVideoPlayback = true
    }

    /// A surface came on screen for `videoId`, following `clock`.
    func attach(videoId: String, clock: AVPlayer) {
        surfaces += 1
        self.clock = clock
        follow(videoId)
    }

    /// The track changed under a surface that stays.
    func follow(_ videoId: String) {
        guard surfaces > 0 else { return }
        startSync()
        guard self.videoId != videoId else { return }
        self.videoId = videoId
        failed = false
        player.replaceCurrentItem(with: nil)
        playingHeight = nil
        loadTask?.cancel()
        if let loaded, loaded.videoId == videoId {
            heights = loaded.renditions.map(\.height)
            show(pick(loaded.renditions))
            return
        }
        heights = []
        loadTask = Task { [weak self] in
            let renditions = await Self.resolve(videoId)
            guard let self, !Task.isCancelled, self.videoId == videoId else { return }
            self.loaded = (videoId, renditions)
            self.heights = renditions.map(\.height)
            if let rendition = self.pick(renditions) { self.show(rendition) } else { self.failed = true }
        }
    }

    /// A surface left. With none left the picture stops streaming.
    func release() {
        surfaces = max(surfaces - 1, 0)
        guard surfaces == 0 else { return }
        // A moment's grace: the full screen opens before the card underneath goes.
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard let self, self.surfaces == 0 else { return }
            self.stop()
        }
    }

    private func stop() {
        loadTask?.cancel()
        syncTimer?.invalidate()
        syncTimer = nil
        player.pause()
        player.replaceCurrentItem(with: nil)
        videoId = nil
        playingHeight = nil
    }

    /// Auto: up to 720p on Wi-Fi, 360p on a metered connection.
    private func pick(_ renditions: [VideoRendition]) -> VideoRendition? {
        let ceiling = heldHeight ?? (CanvasSettings.shared.metered ? 360 : 720)
        return StreamResolver.pick(renditions, maxHeight: ceiling)
    }

    private func show(_ rendition: VideoRendition?) {
        guard let rendition, rendition.height != playingHeight || player.currentItem == nil else { return }
        let resumeAt = clock?.currentTime() ?? .zero
        let asset = AVURLAsset(url: rendition.url, options: ["AVURLAssetHTTPHeaderFieldsKey": rendition.headers])
        let item = AVPlayerItem(asset: asset)
        item.preferredForwardBufferDuration = 8
        player.replaceCurrentItem(with: item)
        player.seek(to: resumeAt, toleranceBefore: .zero, toleranceAfter: .zero)
        playingHeight = rendition.height
        if rendition.height > 0 { aspect = min(max(CGFloat(rendition.width) / CGFloat(rendition.height), 1), 2.4) }
        sync()
    }

    private func startSync() {
        guard syncTimer == nil else { return }
        let timer = Timer(timeInterval: 0.25, repeats: true) { _ in
            MainActor.assumeIsolated { MusicVideoEngine.shared.sync() }
        }
        RunLoop.main.add(timer, forMode: .common)
        syncTimer = timer
    }

    /// Holds the picture to the audio.
    private func sync() {
        guard let clock, player.currentItem != nil else { return }
        let target = clock.currentTime().seconds
        let shown = player.currentTime().seconds
        guard target.isFinite, shown.isFinite else { return }
        let drift = shown - target
        if clock.rate == 0 {
            if player.rate != 0 { player.pause() }
            if abs(drift) > 0.1 {
                player.seek(to: clock.currentTime(), toleranceBefore: .zero, toleranceAfter: .zero)
            }
            return
        }
        if abs(drift) > Self.seekThreshold {
            // Aimed a little ahead: the seek itself takes time.
            let ahead = CMTime(seconds: target + 0.15, preferredTimescale: 600)
            player.seek(to: ahead, toleranceBefore: .zero, toleranceAfter: .zero)
            player.rate = clock.rate
            return
        }
        let nudge = min(max(drift * 0.5, -0.05), 0.05)
        player.rate = clock.rate * Float(1 - nudge)
    }

    /// Asks the same clients as the audio, in order, for the picture.
    nonisolated private static func resolve(_ videoId: String) async -> [VideoRendition] {
        for client in StreamResolver.clients {
            guard let response = try? await InnerTube.shared.player(videoId: videoId, client: client) else { continue }
            let renditions = StreamResolver.videoRenditions(from: response, client: client)
            if !renditions.isEmpty { return renditions }
        }
        return []
    }
}

/// The picture on a layer (MusicVideoSurface): fitted to its box, or
/// cropped to it under square video thumbnails.
struct MusicVideoSurface: UIViewRepresentable {
    var fill = false
    var onRendered: (Bool) -> Void = { _ in }

    final class LayerView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
        var observation: NSKeyValueObservation?
    }

    func makeUIView(context: Context) -> LayerView {
        let view = LayerView()
        view.backgroundColor = .clear
        view.playerLayer.player = MusicVideoEngine.shared.player
        let callback = onRendered
        view.observation = view.playerLayer.observe(\.isReadyForDisplay, options: [.initial, .new]) { layer, _ in
            let ready = layer.isReadyForDisplay
            DispatchQueue.main.async { callback(ready) }
        }
        return view
    }

    func updateUIView(_ view: LayerView, context: Context) {
        view.playerLayer.videoGravity = fill ? .resizeAspectFill : .resizeAspect
    }

    static func dismantleUIView(_ view: LayerView, coordinator: ()) {
        view.observation?.invalidate()
        view.playerLayer.player = nil
    }
}

/// Black with a spinner under the picture until its first frame lands (VideoLoadingBackdrop).
struct VideoLoadingBackdrop: View {
    var failed = false

    var body: some View {
        ZStack {
            Color.black
            if failed {
                Image(systemName: "video.slash").font(.system(size: 22)).foregroundStyle(.white.opacity(0.5))
            } else {
                ProgressView().tint(.white)
            }
        }
    }
}

/// The full-screen button and the quality menu in the picture's corner (VideoCornerControls).
struct VideoCornerControls: View {
    let fullscreen: Bool
    let onToggleFullscreen: () -> Void
    @ObservedObject private var engine = MusicVideoEngine.shared

    var body: some View {
        HStack(spacing: 8) {
            if !engine.heights.isEmpty {
                Menu {
                    Picker("Qualité vidéo", selection: $engine.heldHeight) {
                        Text("Auto").tag(Int?.none)
                        ForEach(engine.heights.reversed(), id: \.self) { height in
                            Text("\(height)p").tag(Int?.some(height))
                        }
                    }
                } label: {
                    cornerGlyph("gearshape.fill")
                }
            }
            Button(action: onToggleFullscreen) {
                cornerGlyph(fullscreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
            }
            .buttonStyle(.plain)
        }
    }

    private func cornerGlyph(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 32, height: 32)
            .background(.black.opacity(0.35), in: Circle())
    }
}

/// The music video in the player, across its width at its own shape, or in
/// the sleeve's square under square video thumbnails.
struct MusicVideoCard: View {
    let videoId: String
    let clock: AVPlayer
    var square = false
    let onFullscreen: () -> Void
    @ObservedObject private var engine = MusicVideoEngine.shared
    @State private var rendered = false

    var body: some View {
        ZStack(alignment: .topTrailing) {
            if !rendered { VideoLoadingBackdrop(failed: engine.failed) }
            MusicVideoSurface(fill: square) { rendered = $0 }
            VideoCornerControls(fullscreen: false, onToggleFullscreen: onFullscreen)
                .padding(8)
        }
        .aspectRatio(square ? 1 : engine.aspect, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .onAppear { engine.attach(videoId: videoId, clock: clock) }
        .onDisappear { engine.release() }
        .onChange(of: videoId) { _, id in engine.follow(id) }
    }
}

/// The picture on black, the whole screen (the landscape player).
struct MusicVideoFullscreen: View {
    let videoId: String
    let clock: AVPlayer
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var engine = MusicVideoEngine.shared
    @State private var rendered = false
    @State private var chrome = true

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()
            if !rendered { VideoLoadingBackdrop(failed: engine.failed).ignoresSafeArea() }
            MusicVideoSurface { rendered = $0 }
                .ignoresSafeArea()
                .onTapGesture { withAnimation(.easeInOut(duration: 0.2)) { chrome.toggle() } }
            if chrome {
                VideoCornerControls(fullscreen: true) { dismiss() }
                    .padding(16)
                    .transition(.opacity)
            }
        }
        .statusBarHidden()
        .onAppear {
            engine.attach(videoId: videoId, clock: clock)
            ScreenOrientation.landscape()
        }
        .onDisappear {
            engine.release()
            ScreenOrientation.portrait()
        }
        .onChange(of: videoId) { _, id in engine.follow(id) }
    }
}

/// Turns the screen for a music video, as YouTube does (ScreenOrientation):
/// full screen asks for landscape, leaving it asks for portrait. Only a
/// nudge: once the phone is held the other way the screen follows it again.
@MainActor
enum ScreenOrientation {
    static func landscape() { request(.landscape) }
    static func portrait() { request(.portrait) }

    private static func request(_ mask: UIInterfaceOrientationMask) {
        // A tablet's window is the listener's to turn.
        guard UIDevice.current.userInterfaceIdiom == .phone else { return }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first else { return }
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { _ in }
    }
}
