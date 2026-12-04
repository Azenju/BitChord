import SwiftUI

/// How far the player is being pulled down. Only PlayerCover watches it, so
/// following the finger moves one layer and rebuilds nothing.
@MainActor
final class PlayerPull: ObservableObject {
    static let shared = PlayerPull()

    @Published private(set) var offset: CGFloat = 0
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
    func release(_ drag: DragGesture.Value, close: () -> Void) -> Bool {
        defer { axis = nil }
        guard axis == .vertical else { return false }
        let down = drag.translation.height
        let flung = drag.predictedEndTranslation.height - down
        if down > Self.closeDistance || (down > 24 && flung > Self.closeFling) {
            close()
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
        NowPlayingView()
            .mask {
                RoundedRectangle(cornerRadius: pull.offset > 0 ? Self.corner : 0, style: .continuous)
                    .ignoresSafeArea()
            }
            .offset(y: pull.offset)
            .presentationBackground(.clear)
            .onAppear { pull.reset() }
            .onDisappear { pull.reset() }
    }
}
