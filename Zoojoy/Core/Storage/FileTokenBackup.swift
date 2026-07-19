import Foundation

/// Last-resort persistent store for the JWT pair, used ONLY when the Keychain
/// write fails (the iOS Simulator / ad-hoc builds can return
/// errSecMissingEntitlement and silently drop every write). Lives in the
/// app-support container with data protection equivalent to the Keychain's
/// kSecAttrAccessibleAfterFirstUnlock. Survives app restarts. It does NOT
/// survive a reinstall — that's fine: on real devices the Keychain is the
/// primary store (and it does survive reinstalls); this is only a safety net
/// for environments where the Keychain itself doesn't work.
enum FileTokenBackup {
    private static let dir: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let d = base.appendingPathComponent("zoojoy-auth", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()

    private static func url(_ key: String) -> URL { dir.appendingPathComponent(key) }

    static func write(_ value: String, key: String) {
        try? Data(value.utf8).write(
            to: url(key),
            options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
    static func read(_ key: String) -> String? {
        guard let d = try? Data(contentsOf: url(key)) else { return nil }
        return String(data: d, encoding: .utf8)
    }
    static func delete(_ key: String) {
        try? FileManager.default.removeItem(at: url(key))
    }
}
