import AVFoundation
import SwiftUI
import UIKit

/// A cover's looping clip, silent, over its still (CanvasArtworkPlayer in
/// PlayerHost.kt). It reports its shape once the first frame is decoded and
/// whether a frame is on screen, so the still underneath only gives way to
/// a picture that is really there. A clip that fails tries its fallback
/// rendition once, then gives up quietly: the still is always underneath.
struct CanvasVideo: UIViewRepresentable {
    let canvas: CanvasArtwork
    /// Plays while the music plays and the clip is in view.
    let playing: Bool
    var onAspect: (CGFloat) -> Void = { _ in }
    var onRendered: (Bool) -> Void = { _ in }

    func makeUIView(context: Context) -> CanvasPlayerView {
        let view = CanvasPlayerView()
        view.onAspect = onAspect
        view.onRendered = onRendered
        view.load(canvas)
        view.setPlaying(playing)
        return view
    }

    func updateUIView(_ view: CanvasPlayerView, context: Context) {
        view.onAspect = onAspect
        view.onRendered = onRendered
        if view.canvas?.url != canvas.url { view.load(canvas) }
        view.setPlaying(playing)
    }

    static func dismantleUIView(_ view: CanvasPlayerView, coordinator: ()) {
        view.tearDown()
    }
}

final class CanvasPlayerView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    private var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }

    private(set) var canvas: CanvasArtwork?
    private var player: AVQueuePlayer?
    private var looper: AVPlayerLooper?
    private var observations: [NSKeyValueObservation] = []
    private var itemObservations: [NSKeyValueObservation] = []
    private var triedFallback = false
    private var wantsPlay = false
    private var foreground: NSObjectProtocol?

    var onAspect: ((CGFloat) -> Void)?
    var onRendered: ((Bool) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isUserInteractionEnabled = false
        playerLayer.videoGravity = .resizeAspectFill
        // A clip paused by the trip to the background picks up again on the way back.
        foreground = NotificationCenter.default.addObserver(
            forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.wantsPlay else { return }
                self.player?.play()
            }
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    deinit {
        if let foreground { NotificationCenter.default.removeObserver(foreground) }
    }

    func load(_ canvas: CanvasArtwork) {
        self.canvas = canvas
        triedFallback = false
        start(canvas.url)
    }

    func setPlaying(_ playing: Bool) {
        wantsPlay = playing
        if playing { player?.play() } else { player?.pause() }
    }

    func tearDown() {
        observations = []
        itemObservations = []
        player?.pause()
        looper?.disableLooping()
        player?.removeAllItems()
        playerLayer.player = nil
        player = nil
        looper = nil
    }

    private func start(_ url: URL) {
        tearDown()
        onRendered?(false)
        let player = AVQueuePlayer()
        player.isMuted = true
        player.preventsDisplaySleepDuringVideoPlayback = false
        player.audiovisualBackgroundPlaybackPolicy = .pauses
        let looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: url))
        self.player = player
        self.looper = looper
        playerLayer.player = player

        observations = [
            playerLayer.observe(\.isReadyForDisplay, options: [.initial, .new]) { [weak self] layer, _ in
                let ready = layer.isReadyForDisplay
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.onRendered?(ready) } }
            },
            looper.observe(\.status, options: [.new]) { [weak self] looper, _ in
                guard looper.status == .failed else { return }
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.failed() } }
            },
            player.observe(\.currentItem, options: [.initial, .new]) { [weak self] player, _ in
                let item = player.currentItem
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.watch(item) } }
            },
        ]
        if wantsPlay { player.play() }
    }

    /// The looper hands the player a fresh copy of the clip on each loop; its shape is read off whichever is on.
    private func watch(_ item: AVPlayerItem?) {
        itemObservations = []
        guard let item else { return }
        itemObservations = [
            item.observe(\.presentationSize, options: [.initial, .new]) { [weak self] item, _ in
                let size = item.presentationSize
                guard size.width > 0, size.height > 0 else { return }
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.onAspect?(size.width / size.height) } }
            },
            item.observe(\.status, options: [.new]) { [weak self] item, _ in
                guard item.status == .failed else { return }
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.failed() } }
            },
        ]
    }

    private func failed() {
        guard !triedFallback, let fallback = canvas?.fallbackURL else {
            tearDown()
            onRendered?(false)
            return
        }
        triedFallback = true
        start(fallback)
    }
}

/// The bottom of a banner dissolving into the page along a smootherstep
/// curve (artworkBottomFade): `fraction` of the height, from the bottom.
struct BottomFadeMask: View {
    var fraction: CGFloat

    var body: some View {
        let start = 1 - min(max(fraction, 0), 1)
        let steps = 12
        LinearGradient(
            stops: [.init(color: .black, location: 0)] + (0...steps).map { i in
                let t = CGFloat(i) / CGFloat(steps)
                let eased = t * t * t * (t * (t * 6 - 15) + 10)
                return .init(color: .black.opacity(1 - eased), location: start + (1 - start) * t)
            },
            startPoint: .top,
            endPoint: .bottom
        )
    }
}
