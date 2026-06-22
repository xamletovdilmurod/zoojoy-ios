import SwiftUI
import UIKit

/// Over-the-air update for the AD-HOC beta build (`com.zoojoy.app.beta`) — the
/// native equivalent of EAS Update. It polls a small `version.json` on our own
/// origin and, when a newer build exists, opens Apple's `itms-services` install
/// URL so iOS downloads + reinstalls the re-signed `.ipa`. No App Store review,
/// reaches only our UDID-registered ad-hoc devices.
///
/// Harmless in the App Store build: the manifest targets the BETA bundle id and
/// `version.json` never advertises a build newer than the store binary, so the
/// alert never shows there. The updater is only a network fetch + a system-URL
/// open — it never downloads or executes code, so it is Guideline 2.5.2-safe.
struct OTAVersion: Decodable {
    let build: Int            // monotonic CFBundleVersion of the latest beta
    let shortVersion: String  // marketing string, e.g. "1.5.0"
    let manifestURL: String   // https://upload.zoojoy.uz/ota/manifest.plist
    let notes: String?
}

@MainActor
final class UpdateChecker: ObservableObject {
    static let shared = UpdateChecker()

    /// Drives the "update available" alert in the root scene.
    @Published var available: OTAVersion?

    /// Same direct origin the API uses (APIClient.baseURL) — no Cloudflare, no
    /// apex/www/trailing-slash redirect, which would silently break OTA.
    private let versionURL = URL(string: "https://upload.zoojoy.uz/ota/version.json")!
    private let throttle: TimeInterval = 3600   // at most once an hour
    private let lastKey = "ota.lastCheck"

    private var currentBuild: Int {
        Int(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "0") ?? 0
    }

    /// Call on scenePhase == .active. Throttled so we don't poll every foreground.
    func checkIfDue() {
        let last = UserDefaults.standard.object(forKey: lastKey) as? Date ?? .distantPast
        guard Date().timeIntervalSince(last) >= throttle else { return }
        Task { await check() }
    }

    func check() async {
        var req = URLRequest(url: versionURL)
        req.cachePolicy = .reloadIgnoringLocalCacheData   // beat URLSession/CDN cache
        req.timeoutInterval = 10
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse, http.statusCode == 200 else { return }
            let v = try JSONDecoder().decode(OTAVersion.self, from: data)
            UserDefaults.standard.set(Date(), forKey: lastKey)
            // Numeric compare — never string compare ("9" > "10" bug).
            if v.build > currentBuild { available = v }
        } catch {
            // Offline / parse fail / endpoint not deployed yet: silently skip,
            // retry next foreground. Never blocks or crashes the app.
        }
    }

    /// Hands off to the OS installer; the app is backgrounded/terminated, so
    /// persist any state before calling. Only works in Safari's URL handler,
    /// which UIApplication.open routes to correctly.
    func install(_ v: OTAVersion) {
        guard let enc = v.manifestURL.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "itms-services://?action=download-manifest&url=\(enc)")
        else { return }
        UIApplication.shared.open(url)
    }
}
