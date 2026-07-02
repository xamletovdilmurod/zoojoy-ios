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
    /// Update steering: builds BELOW `minBuild` get a blocking "please update"
    /// screen; builds below `latestBuild` get a gentle Home banner. Both link
    /// to `storeUrl`. Absent keys = no gating (old configs stay valid).
    let minBuild: Int?
    let latestBuild: Int?
    let storeUrl: String?

    func flag(_ key: String, default def: Bool = true) -> Bool { flags?[key] ?? def }
    func text(_ key: String) -> String? {
        guard let v = texts?[key], !v.isEmpty else { return nil }
        return v
    }

    static var currentBuild: Int {
        Int(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "0") ?? 0
    }
    var forcesUpdate: Bool { (minBuild ?? 0) > Self.currentBuild }
    var suggestsUpdate: Bool { (latestBuild ?? 0) > Self.currentBuild }
    var storeURL: URL? {
        URL(string: (storeUrl?.isEmpty == false ? storeUrl! : "https://apps.apple.com/app/id6763213025"))
    }
}

/// Full-screen blocking gate shown when the server's `min_build` outgrows this
/// binary — the escape hatch that lets us retire broken builds without waiting
/// for users to update on their own.
struct ForceUpdateView: View {
    let storeURL: URL?

    var body: some View {
        VStack(spacing: 18) {
            Spacer()
            Image(systemName: "arrow.down.circle.fill")
                .font(.system(size: 64))
                .foregroundStyle(Color(hex: 0xFF6B6B))
            Text(t("update.requiredTitle", "Нужно обновление"))
                .font(.title2.bold())
            Text(t("update.requiredBody", "Эта версия Zoojoy устарела. Обновите приложение, чтобы продолжить — это займёт минуту."))
                .font(.subheadline).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            Button {
                if let url = storeURL { UIApplication.shared.open(url) }
            } label: {
                Text(t("update.openStore", "Обновить в App Store"))
                    .font(.headline).foregroundStyle(.white)
                    .frame(maxWidth: .infinity).padding(.vertical, 15)
                    .background(Color(hex: 0xFF6B6B), in: RoundedRectangle(cornerRadius: 16))
            }
            .padding(.horizontal, 28)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.zjBackground.ignoresSafeArea())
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
        let dec = JSONDecoder(); dec.keyDecodingStrategy = .convertFromSnakeCase
        if let d = UserDefaults.standard.data(forKey: cacheKey),
           let c = try? dec.decode(AppRemoteConfig.self, from: d) {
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
            let dec = JSONDecoder(); dec.keyDecodingStrategy = .convertFromSnakeCase
            let c = try dec.decode(AppRemoteConfig.self, from: data)
            UserDefaults.standard.set(Date(), forKey: lastKey)
            UserDefaults.standard.set(data, forKey: cacheKey)
            if c != config { config = c }
        } catch {
            // Offline / not deployed: keep the cached config, retry later.
        }
    }
}
