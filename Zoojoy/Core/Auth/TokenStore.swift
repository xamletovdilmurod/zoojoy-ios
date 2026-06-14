import Foundation

/// The JWT pair, Keychain-backed with an in-memory cache so the hot
/// path (a header on every request) never touches the Keychain twice.
/// Mirrors the `cachedAccess` trick in the RN client.
///
/// `final class` + an internal lock keeps it usable from the APIClient
/// actor and the main actor alike without data races.
final class TokenStore: @unchecked Sendable {
    static let shared = TokenStore()

    private let lock = NSLock()
    private var cachedAccess: String?
    private var cachedRefresh: String?
    private var loaded = false

    private init() {}

    private func loadIfNeeded() {
        guard !loaded else { return }
        cachedAccess = Keychain.get("access")
        cachedRefresh = Keychain.get("refresh")
        loaded = true
    }

    var access: String? {
        get { lock.withLock { loadIfNeeded(); return cachedAccess } }
        set {
            lock.withLock {
                cachedAccess = newValue
                if let newValue { Keychain.set(newValue, for: "access") }
                else { Keychain.delete("access") }
            }
        }
    }

    var refresh: String? {
        get { lock.withLock { loadIfNeeded(); return cachedRefresh } }
        set {
            lock.withLock {
                cachedRefresh = newValue
                if let newValue { Keychain.set(newValue, for: "refresh") }
                else { Keychain.delete("refresh") }
            }
        }
    }

    var isLoggedIn: Bool { refresh != nil }

    func bearerHeader() -> String? {
        guard let access else { return nil }
        return "Bearer \(access)"
    }

    func save(access: String, refresh: String) {
        self.access = access
        self.refresh = refresh
    }

    func clear() {
        access = nil
        refresh = nil
    }
}

private extension NSLock {
    func withLock<T>(_ body: () -> T) -> T {
        lock(); defer { unlock() }
        return body()
    }
}
