import SwiftUI

/// Server-driven app behaviour — the "update without releasing" lever for ALL
/// users (the ad-hoc OTA track only reaches our own devices). The app polls
/// `/ota/app-config.json` (no-store, same origin as version.json); editing that
/// file on the server changes banners, texts and feature flags on every phone
/// at its next foreground — no build, no review.
struct AppRemoteConfig: Decodable, Equatable {
    struct Announcement: Decodable, Equatable {
        let id: String
        let enabled: Bool
        let title: String
        let text: String
        let url: String
    }
    let announcement: Announcement?
    let flags: [String: Bool]?
    let texts: [String: String]?

    func flag(_ key: String, default def: Bool = true) -> Bool { flags?[key] ?? def }
    func text(_ key: String) -> String? {
        guard let v = texts?[key], !v.isEmpty else { return nil }
        return v
    }
}

@MainActor
final class RemoteConfig: ObservableObject {
    static let shared = RemoteConfig()

    @Published var config: AppRemoteConfig?

    private let url = URL(string: "https://upload.zoojoy.uz/ota/app-config.json")!
    private let cacheKey = "remoteconfig.cache.v1"
    private let lastKey = "remoteconfig.lastFetch"
    private let throttle: TimeInterval = 900   // at most every 15 min

    private init() {
        // Paint instantly from the last-known config; refresh in background.
        if let d = UserDefaults.standard.data(forKey: cacheKey),
           let c = try? JSONDecoder().decode(AppRemoteConfig.self, from: d) {
            config = c
        }
    }

    /// Call on scenePhase == .active (throttled).
    func refreshIfDue() {
        let last = UserDefaults.standard.object(forKey: lastKey) as? Date ?? .distantPast
        guard Date().timeIntervalSince(last) >= throttle else { return }
        Task { await refresh() }
    }

    func refresh() async {
        var req = URLRequest(url: url)
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.timeoutInterval = 10
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard (resp as? HTTPURLResponse)?.statusCode == 200 else { return }
            let c = try JSONDecoder().decode(AppRemoteConfig.self, from: data)
            UserDefaults.standard.set(Date(), forKey: lastKey)
            UserDefaults.standard.set(data, forKey: cacheKey)
            if c != config { config = c }
        } catch {
            // Offline / not deployed: keep the cached config, retry later.
        }
    }
}
