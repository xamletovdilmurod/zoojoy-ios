import UIKit

/// Stable per-physical-device identity, sent on every request so the server can
/// recognise this device across logout/login (`X-Device-Id`) and label it
/// properly (`X-Device-Label`) instead of guessing "Unknown OS" from the
/// user-agent. The id lives in the Keychain, so it survives logout, app
/// restarts, and reinstalls — the device stays "remembered" and trusted.
enum DeviceIdentity {
    private static let key = "zoojoy.device_id"

    static let id: String = {
        if let existing = Keychain.get(key), !existing.isEmpty { return existing }
        let fresh = UUID().uuidString
        Keychain.set(fresh, for: key)
        return fresh
    }()

    /// Human-friendly label, e.g. "iPhone · iOS 18.5".
    static let label: String = {
        let d = UIDevice.current
        return "\(d.model) · iOS \(d.systemVersion)"
    }()
}
