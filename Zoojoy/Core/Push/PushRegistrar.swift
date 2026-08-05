import SwiftUI
import UserNotifications

/// Native APNs push for the Swift app (the Expo path died with the RN app).
/// Asks permission after sign-in, registers with APNs, uploads the hex device
/// token to `users/me/push-tokens/` (platform "ios"), shows banners in the
/// foreground, and opens a push's `url` on tap.
final class PushDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        // Rejoin the background upload session on EVERY launch, including a
        // launch iOS made on its own to hand us a finished transfer. Without
        // this the results of uploads that completed while the app was dead
        // are never delivered and their outbox rows linger as unsent.
        UploadCenter.shared.activate()
        return true
    }

    /// iOS relaunched (or woke) the app purely to deliver background upload
    /// events. Stash the completion handler, recreate the session by
    /// identifier, and call the handler back once the session reports it has
    /// nothing left to say (`urlSessionDidFinishEvents`).
    func application(_ application: UIApplication,
                     handleEventsForBackgroundURLSession identifier: String,
                     completionHandler: @escaping () -> Void) {
        guard identifier == BackgroundUploader.sessionIdentifier else {
            completionHandler()
            return
        }
        BackgroundUploader.shared.backgroundCompletionHandler = completionHandler
        UploadCenter.shared.activate()
    }

    func application(_ application: UIApplication,
                     didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        let token = deviceToken.map { String(format: "%02x", $0) }.joined()
        Task { await PushRegistrar.upload(token: token) }
    }

    func application(_ application: UIApplication,
                     didFailToRegisterForRemoteNotificationsWithError error: Error) {
        // Simulator / entitlement issues — nothing actionable at runtime.
    }

    /// Foreground pushes still show as a banner (like Telegram).
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound, .badge])
    }

    /// Tap on a push: open its url when the payload carries one.
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let info = response.notification.request.content.userInfo
        if let data = info["data"] as? [String: Any],
           let raw = data["url"] as? String, let url = URL(string: raw) {
            DispatchQueue.main.async { UIApplication.shared.open(url) }
        }
        completionHandler()
    }
}

enum PushRegistrar {
    private struct RegisterBody: Encodable {
        let token: String
        let platform: String
        let deviceLabel: String
    }
    private struct RegisterReply: Decodable { let id: Int? }

    /// Ask for permission (first time) and (re)register with APNs. Call once
    /// per launch after sign-in — token uploads are idempotent server-side.
    @MainActor
    static func register() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
            guard granted else { return }
            DispatchQueue.main.async {
                UIApplication.shared.registerForRemoteNotifications()
            }
        }
    }

    static func upload(token: String) async {
        let label = await MainActor.run { UIDevice.current.name }
        _ = try? await APIClient.shared.request(
            "users/me/push-tokens/", method: .post,
            body: RegisterBody(token: token, platform: "ios", deviceLabel: label)
        ) as RegisterReply
    }
}
