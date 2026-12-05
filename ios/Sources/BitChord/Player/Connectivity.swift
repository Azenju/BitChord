import Foundation
import Network
import SwiftUI

/// Whether the phone can reach the network, for the "Pas de connexion" band,
/// the screens that load again by themselves, and the player that waits
/// instead of skipping a whole queue it cannot fetch.
@MainActor
final class Connectivity: ObservableObject {
    static let shared = Connectivity()

    @Published private(set) var online = true
    /// Bumped each time the network comes back: screens in error load again.
    @Published private(set) var reconnected = 0
    /// Set for a few seconds after it came back, for "De retour en ligne".
    @Published private(set) var justBack = false
    /// The network as last reported, without the grace before the band shows.
    private(set) var reachableNow = true
    /// Posted on the main queue when the network comes back.
    static let cameBack = Notification.Name("bitchord.connectivity.cameBack")

    private let monitor = NWPathMonitor()
    private var backTask: Task<Void, Never>?
    /// A drop shorter than this is not shown (a hand-over between Wi-Fi and cellular).
    private var pendingOffline: Task<Void, Never>?

    private init() {
        monitor.pathUpdateHandler = { path in
            let reachable = path.status == .satisfied
            Task { @MainActor in Connectivity.shared.update(reachable) }
        }
        monitor.start(queue: DispatchQueue(label: "bitchord.connectivity", qos: .utility))
    }

    private func update(_ reachable: Bool) {
        let wasReachable = reachableNow
        reachableNow = reachable
        if reachable && !wasReachable { NotificationCenter.default.post(name: Self.cameBack, object: nil) }
        if reachable {
            pendingOffline?.cancel()
            pendingOffline = nil
            guard !online else { return }
            withAnimation(.spring(duration: 0.4)) { online = true; justBack = true }
            reconnected += 1
            backTask?.cancel()
            backTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(2.5))
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.3)) { self?.justBack = false }
            }
        } else {
            guard online, pendingOffline == nil else { return }
            pendingOffline = Task { [weak self] in
                try? await Task.sleep(for: .seconds(1.5))
                guard !Task.isCancelled, let self else { return }
                self.pendingOffline = nil
                self.backTask?.cancel()
                withAnimation(.spring(duration: 0.4)) { self.online = false; self.justBack = false }
            }
        }
    }
}

/// The band at the top while the phone is offline, and briefly once it is back.
struct ConnectivityBanner: View {
    @ObservedObject private var connectivity = Connectivity.shared

    var body: some View {
        VStack {
            if !connectivity.online || connectivity.justBack {
                HStack(spacing: 8) {
                    Image(systemName: connectivity.online ? "wifi" : "wifi.slash")
                        .font(.system(size: 13, weight: .semibold))
                        .contentTransition(.symbolEffect(.replace))
                    Text(connectivity.online ? "De retour en ligne" : "Pas de connexion")
                        .font(.system(size: 14, weight: .semibold))
                        .contentTransition(.opacity)
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 16)
                .padding(.vertical, 9)
                .background(connectivity.online ? Color(hex: 0x2FA36B) : Color(hex: 0x3A3A3C), in: Capsule())
                .shadow(color: .black.opacity(0.25), radius: 8, y: 3)
                .transition(.move(edge: .top).combined(with: .opacity))
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.updatesFrequently)
            }
            Spacer()
        }
        .padding(.top, 6)
        .allowsHitTesting(false)
        .sensoryFeedback(.warning, trigger: connectivity.online) { _, now in !now }
    }
}

extension View {
    /// Runs `reload` when the network comes back, for a screen showing an error.
    func reloadOnReconnect(when failed: Bool, _ reload: @escaping () async -> Void) -> some View {
        modifier(ReconnectReload(failed: failed, reload: reload))
    }
}

private struct ReconnectReload: ViewModifier {
    let failed: Bool
    let reload: () async -> Void
    @ObservedObject private var connectivity = Connectivity.shared

    func body(content: Content) -> some View {
        content.onChange(of: connectivity.reconnected) { _, _ in
            guard failed else { return }
            Task { await reload() }
        }
    }
}
