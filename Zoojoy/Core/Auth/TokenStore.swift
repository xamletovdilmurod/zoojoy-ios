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
        cachedAccess = Keychain.get("access") ?? FileTokenBackup.read("access")
        cachedRefresh = Keychain.get("refresh") ?? FileTokenBackup.read("refresh")
        loaded = true
    }

    /// Keychain is the primary store (survives reinstalls on device). If the
    /// Keychain write fails (Simulator / ad-hoc builds), fall back to the file
    /// store so the session still survives a cold restart. When the Keychain
    /// write succeeds the fallback copy is removed, so it's a no-op on device.
    private static func persist(_ value: String?, key: String) {
        if let value {
            if Keychain.set(value, for: key) { FileTokenBackup.delete(key) }
            else { FileTokenBackup.write(value, key: key) }
        } else {
            Keychain.delete(key)
            FileTokenBackup.delete(key)
        }
    }

    var access: String? {
        get { lock.withLock { loadIfNeeded(); return cachedAccess } }
        set {
            lock.withLock {
                cachedAccess = newValue
                Self.persist(newValue, key: "access")
            }
        }
    }

    var refresh: String? {
        get { lock.withLock { loadIfNeeded(); return cachedRefresh } }
        set {
            lock.withLock {
                cachedRefresh = newValue
                Self.persist(newValue, key: "refresh")
            }
        }
    }

    var isLoggedIn: Bool { refresh != nil }

    /// True when there is no access token, or the cached one is unparseable,
    /// already expired, or within a 30s skew window of its `exp`. The boot
    /// path reads this to refresh proactively instead of eating a 401.
    /// A malformed/expired token is always treated as expired so we never
    /// ride a dead token into the first request.
    var accessTokenIsExpired: Bool {
        lock.withLock {
            loadIfNeeded()
            guard let token = cachedAccess, let exp = Self.expiry(of: token) else { return true }
            return exp <= Date().addingTimeInterval(30)
        }
    }

    /// Decode a JWT's `exp` claim from its middle (payload) segment. Returns
    /// nil for anything that isn't a well-formed three-part token carrying a
    /// numeric `exp` — callers treat nil as "expired". Pure/static so it can
    /// run inside the lock without touching instance state.
    private static func expiry(of token: String) -> Date? {
        let parts = token.split(separator: ".")
        guard parts.count == 3 else { return nil }
        guard let payload = base64URLDecode(String(parts[1])),
              let json = try? JSONSerialization.jsonObject(with: payload) as? [String: Any] else {
            return nil
        }
        // `exp` may decode as Double or Int depending on the JSON number.
        let exp: Double
        if let d = json["exp"] as? Double { exp = d }
        else if let i = json["exp"] as? Int { exp = Double(i) }
        else { return nil }
        return Date(timeIntervalSince1970: exp)
    }

    /// base64url → Data, restoring the standard alphabet and any stripped
    /// `=` padding. nil on malformed input.
    private static func base64URLDecode(_ s: String) -> Data? {
        var str = s.replacingOccurrences(of: "-", with: "+")
                   .replacingOccurrences(of: "_", with: "/")
        let pad = str.count % 4
        if pad > 0 { str += String(repeating: "=", count: 4 - pad) }
        return Data(base64Encoded: str)
    }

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
