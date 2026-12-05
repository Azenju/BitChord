import Foundation
import Network
import SwiftUI

/// Settings › Pochette animée (AppSettings.animatedCanvas and
/// canvasOverCellular): whether the looping clips play at all, and whether
/// they may over a metered connection. A clip loops for as long as its track
/// plays, so on cellular its cost repeats on every loop: off by default.
@MainActor
final class CanvasSettings: ObservableObject {
    static let shared = CanvasSettings()

    private let defaults = UserDefaults.standard
    private let monitor = NWPathMonitor()

    @Published var animatedCanvas: Bool { didSet { defaults.set(animatedCanvas, forKey: "canvas.animated") } }
    @Published var canvasOverCellular: Bool { didSet { defaults.set(canvasOverCellular, forKey: "canvas.cellular") } }
    /// Cellular, or a hotspot the system marks as expensive.
    @Published private(set) var metered = false

    /// Whether a clip may be looked up and played right now.
    var allowedNow: Bool { animatedCanvas && (!metered || canvasOverCellular) }

    /// Read again after a backup was restored under it.
    func reload() {
        animatedCanvas = defaults.object(forKey: "canvas.animated") as? Bool ?? true
        canvasOverCellular = defaults.object(forKey: "canvas.cellular") as? Bool ?? false
    }

    private init() {
        animatedCanvas = defaults.object(forKey: "canvas.animated") as? Bool ?? true
        canvasOverCellular = defaults.object(forKey: "canvas.cellular") as? Bool ?? false
        monitor.pathUpdateHandler = { path in
            let expensive = path.isExpensive || path.isConstrained
            Task { @MainActor in
                let settings = CanvasSettings.shared
                if settings.metered != expensive { settings.metered = expensive }
            }
        }
        monitor.start(queue: DispatchQueue(label: "CanvasSettings.network"))
    }
}
