import SwiftUI
import UIKit

/// "Mode haute performance" (highPerformanceMode): the screen asked to run
/// at its highest rate while the app is in front, and the moving
/// backgrounds drawn on every frame rather than 30 a second. iOS can still
/// lower it, in Low Power Mode or when the phone is hot.
@MainActor
final class PerformanceMode {
    static let shared = PerformanceMode()

    static let enabledKey = "performance.highPerformance"
    static let rateKey = "performance.refreshRate"

    private var link: CADisplayLink?

    private init() {}

    /// The rates this screen offers: 60 Hz, and its ProMotion top where it has one.
    static var supportedRates: [Int] {
        let top = UIScreen.main.maximumFramesPerSecond
        return top > 60 ? [60, top] : [60]
    }

    var enabled: Bool { UserDefaults.standard.bool(forKey: Self.enabledKey) }

    /// The rate asked for: the one chosen if this screen has it, else its highest.
    var rate: Int {
        let rates = Self.supportedRates
        let chosen = UserDefaults.standard.integer(forKey: Self.rateKey)
        return rates.contains(chosen) ? chosen : rates[rates.count - 1]
    }

    /// Starts or stops asking, after the settings change and at launch.
    func apply() {
        link?.invalidate()
        link = nil
        guard enabled else { return }
        let target = Float(rate)
        let link = CADisplayLink(target: Tick.shared, selector: #selector(Tick.frame(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: min(target, 60), maximum: target, preferred: target)
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    /// The display link's target; it only has to exist for the rate to be asked.
    private final class Tick: NSObject {
        static let shared = Tick()
        @objc func frame(_ link: CADisplayLink) {}
    }
}
