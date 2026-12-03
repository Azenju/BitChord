import Foundation
import Security

/// The signed-in YouTube Music account, kept in the Keychain.
@MainActor
final class AccountStore: ObservableObject {
    static let shared = AccountStore()
    private static let service = "com.music.bitchord.ios.account"

    @Published private(set) var session: AccountSession?
    /// Bumped on every sign-in or sign-out, so screens reload what they show.
    @Published private(set) var generation = 0

    var isSignedIn: Bool { session != nil }

    private init() {
        if let data = Self.read(), let saved = try? JSONDecoder().decode(AccountSession.self, from: data) {
            session = saved
            InnerTube.shared.session = saved
        }
    }

    func signIn(cookie: String) async throws {
        do {
            let fresh = try await InnerTube.shared.signIn(cookie: cookie)
            session = fresh
            generation += 1
            if let data = try? JSONEncoder().encode(fresh) { Self.write(data) }
        } catch {
            // Back to how things were before the attempt.
            InnerTube.shared.session = session
            throw error
        }
    }

    func signOut() {
        session = nil
        InnerTube.shared.session = nil
        generation += 1
        Self.write(nil)
        LoginCookies.clear()
    }

    // MARK: Keychain

    private static func query() -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: "session"]
    }

    private static func read() -> Data? {
        var request = query()
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess else { return nil }
        return result as? Data
    }

    private static func write(_ data: Data?) {
        SecItemDelete(query() as CFDictionary)
        guard let data else { return }
        var item = query()
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(item as CFDictionary, nil)
    }
}
