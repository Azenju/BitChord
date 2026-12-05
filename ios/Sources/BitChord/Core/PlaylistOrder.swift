import Foundation

/// One step of rearranging a playlist (PlaylistMove): put `setVideoId` directly
/// before `before`, or at the end when that is nil. By entry rather than by
/// position, which is the shape YouTube's `ACTION_MOVE_VIDEO_BEFORE` takes, and
/// because a position means nothing once the first move has shifted everything after it.
struct PlaylistMove: Equatable {
    var setVideoId: String
    var before: String?
}

enum PlaylistOrder {
    /// The moves that turn the playlist `current` into `target`, both given as
    /// set-video-ids, fewest first (playlistMoves).
    ///
    /// Only the entries outside the longest run already in the right relative
    /// order move at all, so dragging one track to a new spot is one move
    /// however far it went. The rest are placed walking `target` from its end,
    /// each directly before the entry that should follow it, which by then is
    /// already where it belongs.
    ///
    /// Empty when nothing changed, and when the two lists are not the same
    /// entries: a playlist that gained or lost a row since `current` was read
    /// is not one this can safely rearrange.
    static func moves(current: [String], target: [String]) -> [PlaylistMove] {
        guard current != target else { return [] }
        let currentSet = Set(current)
        guard current.count == target.count, currentSet == Set(target), currentSet.count == current.count else { return [] }
        var position: [String: Int] = [:]
        for (index, id) in current.enumerated() { position[id] = index }
        let stay = Set(longestIncreasingRun(target.map { position[$0] ?? 0 }).map { target[$0] })
        var moves: [PlaylistMove] = []
        for index in target.indices.reversed() {
            let id = target[index]
            if stay.contains(id) { continue }
            moves.append(PlaylistMove(setVideoId: id, before: index + 1 < target.count ? target[index + 1] : nil))
        }
        return moves
    }

    /// Indices into `values` of one longest strictly increasing subsequence.
    static func longestIncreasingRun(_ values: [Int]) -> [Int] {
        guard !values.isEmpty else { return [] }
        var tails = [Int](repeating: 0, count: values.count)
        var previous = [Int](repeating: -1, count: values.count)
        var length = 0
        for i in values.indices {
            var low = 0
            var high = length
            while low < high {
                let mid = (low + high) / 2
                if values[tails[mid]] < values[i] { low = mid + 1 } else { high = mid }
            }
            if low > 0 { previous[i] = tails[low - 1] }
            tails[low] = i
            if low == length { length += 1 }
        }
        var run: [Int] = []
        var at = tails[length - 1]
        while at >= 0 {
            run.append(at)
            at = previous[at]
        }
        return run.reversed()
    }

    /// `current` with `moves` applied, as YouTube would: for checking a plan.
    static func apply(_ moves: [PlaylistMove], to current: [String]) -> [String] {
        var order = current
        for move in moves {
            guard let from = order.firstIndex(of: move.setVideoId) else { continue }
            order.remove(at: from)
            if let before = move.before, let to = order.firstIndex(of: before) {
                order.insert(move.setVideoId, at: to)
            } else {
                order.append(move.setVideoId)
            }
        }
        return order
    }
}
