import SwiftUI

/// How far the player is being pulled down. Only PlayerCover watches it, so
/// following the finger moves one layer and rebuilds nothing.
@MainActor
final class PlayerPull: ObservableObject {
    static let shared = PlayerPull()

    @Published private(set) var offset: CGFloat = 0
    /// The screen's height, for how far a close travels (PlayerCover measures it).
    var height: CGFloat = 900
    /// Set while the player glides down into the mini player.
    @Published private(set) var closing = false
    /// Bumped when the player has gone: the mini player answers with a little bounce.
    @Published private(set) var landed = 0
    /// Set by the first movement of a drag: down pulls the page, sideways is
    /// left to the sleeve's skip. Not published: nothing draws from it.
    private(set) var axis: Axis?

    /// Past this, or flung hard enough, letting go closes the player.
    static let closeDistance: CGFloat = 140
    static let closeFling: CGFloat = 420

    private init() {}

    func reset() {
        offset = 0
        axis = nil
        closing = false
    }

    /// How far down the screen the player is, 0 to 1.
    var progress: CGFloat { height > 0 ? min(max(offset / height, 0), 1) : 0 }

    /// Glides the player down into the mini player, keeping the speed it was
    /// let go with, then takes the cover away without the system's own slide.
    func close(velocity: CGFloat = 0, _ dismiss: @escaping () -> Void) {
        guard !closing else { return }
        closing = true
        axis = nil
        let remaining = max(height - offset, 1)
        let speed = max(velocity, 0) / remaining
        withAnimation(.interpolatingSpring(mass: 1, stiffness: 170, damping: 26, initialVelocity: speed)) {
            offset = height
        }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(380))
            var quiet = Transaction()
            quiet.disablesAnimations = true
            withTransaction(quiet) { dismiss() }
            landed &+= 1
        }
    }

    /// Follows a drag; true while it is the page's own (downwards).
    @discardableResult
    func track(_ drag: DragGesture.Value) -> Bool {
        if axis == nil {
            let dx = drag.translation.width, dy = drag.translation.height
            axis = dy > 0 && dy > abs(dx) ? .vertical : .horizontal
        }
        guard axis == .vertical else { return false }
        offset = max(0, drag.translation.height)
        return true
    }

    /// Lets go: closes the player through `close`, or springs it back. True
    /// when the drag was the page's, so the sleeve does not also skip.
    @discardableResult
    func release(_ drag: DragGesture.Value, close dismiss: @escaping () -> Void) -> Bool {
        defer { if !closing { axis = nil } }
        guard axis == .vertical else { return false }
        let down = drag.translation.height
        let flung = drag.predictedEndTranslation.height - down
        if down > Self.closeDistance || (down > 24 && flung > Self.closeFling) {
            close(velocity: drag.velocity.height, dismiss)
        } else {
            withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) { offset = 0 }
        }
        return true
    }
}

/// The player over the whole screen, as Apple Music shows it: no card, no
/// strip of the page above it. Pulled down it follows the finger with the
/// app showing behind, its corners rounding like the screen's.
struct PlayerCover: View {
    @ObservedObject private var pull = PlayerPull.shared
    /// iPhone screens' own corner, near enough on every Face ID model.
    private static let corner: CGFloat = 48

    var body: some View {
        let progress = pull.progress
        NowPlayingView()
            .mask {
                RoundedRectangle(cornerRadius: pull.offset > 0 ? Self.corner : 0, style: .continuous)
                    .ignoresSafeArea()
            }
            // Shrinking a little as it goes down, as if into the mini player,
            // and fading over the last stretch rather than vanishing at once.
            .scaleEffect(1 - 0.14 * progress, anchor: .top)
            .opacity(1 - max(0, progress - 0.55) / 0.45)
            .offset(y: pull.offset)
            .allowsHitTesting(!pull.closing)
            .presentationBackground(.clear)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { if $0 > 0 { pull.height = $0 } }
            .onAppear { pull.reset() }
            .onDisappear { pull.reset() }
    }
}
