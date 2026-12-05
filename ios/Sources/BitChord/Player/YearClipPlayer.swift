import AVFoundation
import Combine

/// The Replay year story's soundtrack (YearClipPlayer): one short clip per
/// card, each from its song's best part, faded across from one card to the
/// next. Two players of its own, so the clips leave no trace in the queue,
/// the history, the Replay or the scrobbles; and two so the next card's clip
/// is already loaded and waiting at its start while this one plays.
@MainActor
final class YearClipPlayer: ObservableObject {
    struct Clip: Equatable {
        let key: String
        let videoId: String
        let startMs: Int
    }

    private final class Deck {
        let player = AVPlayer()
        var key: String?
        var fade: Task<Void, Never>?
        var loading: Task<Void, Never>?
    }

    private static let fadeInMs = 500.0
    private static let fadeOutMs = 420.0
    private static let muteFadeMs = 200.0

    private let decks = [Deck(), Deck()]
    /// Which deck is the one being heard.
    private var live = 0
    private var held = false

    var muted = false {
        didSet {
            let deck = decks[live]
            if deck.key != nil { fade(deck, to: muted ? 0 : 1, ms: Self.muteFadeMs) }
        }
    }

    init() {
        for deck in decks {
            deck.player.volume = 0
            deck.player.automaticallyWaitsToMinimizeStalling = true
        }
    }

    /// `song`'s audio from `startMs`, or nil when there is no YouTube recording to cut from.
    func clip(for song: Song, startMs: Int) -> Clip? {
        guard BestPart.isYouTubeId(song.videoId) else { return nil }
        return Clip(key: "\(song.videoId)@\(startMs)", videoId: song.videoId, startMs: startMs)
    }

    /// Loads `clip` on the waiting deck, so `play` can start it without a gap.
    func prime(_ clip: Clip?) {
        guard let clip, decks[live].key != clip.key else { return }
        let deck = decks[1 - live]
        guard deck.key != clip.key else { return }
        // The waiting deck is usually still fading the last card out: let it finish.
        let fading = deck.fade
        Task { [weak self] in
            await fading?.value
            guard let self, self.decks[self.live] !== deck, deck.key != clip.key else { return }
            self.load(deck, clip)
        }
    }

    /// Fades the clip being heard out and `clip` in; nil fades to silence.
    func play(_ clip: Clip?) {
        let current = decks[live]
        if let clip, current.key == clip.key {
            if !held { current.player.play() }
            return
        }
        stop(current)
        guard let clip else { return }
        let next = decks[1 - live]
        if next.key != clip.key { load(next, clip) }
        live = 1 - live
        next.player.volume = 0
        if !held && next.player.currentItem != nil { next.player.play() }
        fade(next, to: muted ? 0 : 1, ms: Self.fadeInMs)
    }

    /// A finger is on the card, or the share sheet is up: everything holds.
    func hold(_ holding: Bool) {
        guard held != holding else { return }
        held = holding
        let deck = decks[live]
        guard deck.key != nil, deck.player.currentItem != nil else { return }
        if holding { deck.player.pause() } else { deck.player.play() }
    }

    /// Fades out and lets go of both players.
    func release() {
        for deck in decks {
            deck.loading?.cancel()
            deck.fade?.cancel()
            deck.key = nil
            let player = deck.player
            guard player.rate > 0 else {
                player.replaceCurrentItem(with: nil)
                continue
            }
            Task { @MainActor in
                await Self.ramp(player, to: 0, ms: Self.fadeOutMs)
                player.pause()
                player.replaceCurrentItem(with: nil)
            }
        }
    }

    private func load(_ deck: Deck, _ clip: Clip) {
        deck.fade?.cancel()
        deck.loading?.cancel()
        deck.player.volume = 0
        deck.player.pause()
        deck.player.replaceCurrentItem(with: nil)
        deck.key = clip.key
        deck.loading = Task { [weak self] in
            guard let stream = try? await StreamResolver.resolve(videoId: clip.videoId) else { return }
            guard !Task.isCancelled, deck.key == clip.key else { return }
            let asset = AVURLAsset(url: stream.url, options: ["AVURLAssetHTTPHeaderFieldsKey": stream.headers])
            deck.player.replaceCurrentItem(with: AVPlayerItem(asset: asset))
            let start = CMTime(value: CMTimeValue(clip.startMs), timescale: 1000)
            _ = await deck.player.seek(to: start, toleranceBefore: .zero, toleranceAfter: .zero)
            guard let self, !Task.isCancelled, deck.key == clip.key else { return }
            // Loaded after its card already began: start it now.
            if self.decks[self.live] === deck && !self.held { deck.player.play() }
        }
    }

    private func stop(_ deck: Deck) {
        guard deck.key != nil else { return }
        deck.fade?.cancel()
        let player = deck.player
        deck.fade = Task { @MainActor in
            await Self.ramp(player, to: 0, ms: Self.fadeOutMs)
            if !Task.isCancelled { player.pause() }
        }
    }

    private func fade(_ deck: Deck, to target: Float, ms: Double) {
        deck.fade?.cancel()
        let player = deck.player
        deck.fade = Task { @MainActor in await Self.ramp(player, to: target, ms: ms) }
    }

    private static func ramp(_ player: AVPlayer, to target: Float, ms: Double) async {
        let steps = max(Int(ms / 20), 1)
        let from = player.volume
        for step in 1...steps {
            try? await Task.sleep(nanoseconds: 20_000_000)
            if Task.isCancelled { return }
            player.volume = from + (target - from) * Float(step) / Float(steps)
        }
    }
}
