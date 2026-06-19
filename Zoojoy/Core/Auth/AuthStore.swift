import Foundation
import SwiftUI

/// App-wide session state. Owns login / logout and the cached `User`.
/// Drives the root switch between the auth flow and the signed-in app.
@MainActor
final class AuthStore: ObservableObject {
    enum Phase: Equatable {
        case loading
        case signedOut
        case signedIn(User)
    }

    @Published private(set) var phase: Phase = .loading
    @Published var pendingError: String?
    /// Non-nil while a 2FA cloud-password challenge is open; carries the
    /// short-lived pending_token that `verify2FA` exchanges for tokens.
    @Published var pending2FAToken: String?
    @Published var busy = false

    /// True once the signed-in shell has its critical first content warmed
    /// (profile validated; conversations + home feed touched). RootView keeps
    /// the splash up until this flips, so the user never lands in an empty app.
    @Published var bootReady = false
    /// Non-nil when boot couldn't validate the session despite a live refresh
    /// token (transient 5xx/offline). RootView shows a Retry over the splash
    /// rather than dissolving into a blank signed-in shell.
    @Published var bootError: String?

    private let api = APIClient.shared
    private let tokens = TokenStore.shared

    /// Cache key for the cached /users/me/ payload (instant-boot profile).
    static let meCacheKey = "user.me"

    func bootstrap() async {
        // Re-entrant for retry: reset the boot gate each run.
        bootError = nil
        bootReady = false

        // Wire the "refresh token is dead" hook so a 401 from the
        // refresh endpoint bounces the user to the login screen.
        await api.setOnAuthFailed { [weak self] in
            await self?.handleForcedLogout()
        }

        guard tokens.isLoggedIn else {
            phase = .signedOut
            bootReady = true
            return
        }
        // Instant boot: paint the cached profile (name + avatar) immediately
        // so the header / profile aren't blank while we re-validate.
        if let cached: User = ResponseCache.shared.object(for: Self.meCacheKey) {
            phase = .signedIn(cached)
        }

        // Refresh proactively if the access token is missing/expired, so the
        // users/me fetch below doesn't have to round-trip a 401 first (the
        // intermittent boot 401). No-op if the token is still valid.
        await api.ensureValidAccessToken()

        // Validate the session, and cache the raw bytes for the next cold launch.
        do {
            let data = try await api.requestData("users/me/")
            ResponseCache.shared.store(data, for: Self.meCacheKey)
            if let me: User = APIClient.decodeObject(data) {
                phase = .signedIn(me)
            } else if case .signedIn = phase {
                // keep the cached user already on screen
            } else {
                phase = .signedIn(User(id: -1))
            }
        } catch {
            // A rejected refresh token already cleared the Keychain (real
            // sign-out) — drop to the auth gate. With the token still intact
            // this was a transient failure (5xx/offline): gate boot with a
            // retryable bootError instead of dissolving into an empty shell.
            if !tokens.isLoggedIn {
                phase = .signedOut
            } else {
                bootError = message(for: error)
                return
            }
        }

        // Warm the critical first content so the splash covers it and the
        // user doesn't land on empty tabs. Results are discarded — this only
        // primes ResponseCache (so the home + chat tabs paint instantly) and
        // confirms reachability. Best-effort: individual failures don't block
        // boot, and we time-box the warm-up so a slow endpoint can't pin the
        // splash open forever.
        await warmFirstContent()

        bootReady = true
    }

    /// Called by RootView's safety cap when boot hasn't resolved in time.
    /// Only trips if we're still mid-boot (signed-in but not ready, no error
    /// yet) — surfaces a retryable bootError so the splash shows Retry rather
    /// than dissolving into an empty signed-in shell.
    func markBootTimedOut() {
        guard !bootReady, bootError == nil else { return }
        if case .signedIn = phase {
            bootError = "Не удалось загрузить данные. Проверьте соединение."
        }
    }

    /// Best-effort warm-up of the home feed + conversation list. Both fetches
    /// run in parallel; we await whichever finishes first between "both fetches
    /// done" and a ~4s cap, so the splash covers the warm-up without a slow
    /// endpoint pinning it open. Errors are swallowed: these prime
    /// ResponseCache for an instant first paint, they don't gate boot.
    private func warmFirstContent() async {
        await withTaskGroup(of: Void.self) { group in
            // Task A: both content fetches together.
            group.addTask {
                async let feed: Void = { _ = try? await HomeAPI.fetchFeed() }()
                async let convos: Void = { _ = try? await ChatAPI.listConversations() }()
                _ = await (feed, convos)
            }
            // Task B: the safety cap.
            group.addTask { try? await Task.sleep(nanoseconds: 4_000_000_000) }
            // Whichever finishes first wins; cancel the other.
            await group.next()
            group.cancelAll()
        }
    }

    func login(email: String, password: String) async {
        pendingError = nil
        busy = true
        defer { busy = false }
        struct Body: Encodable { let email: String; let password: String }
        do {
            let result: LoginResult = try await api.request(
                "auth/login/2fa/", method: .post,
                body: Body(email: email, password: password), authed: false
            )
            switch result {
            case let .success(access, refresh, user):
                signIn(access: access, refresh: refresh, user: user)
            case let .needs2FA(pendingToken):
                pending2FAToken = pendingToken
            }
        } catch {
            pendingError = message(for: error)
        }
    }

    /// Second step for accounts protected by a cloud password.
    /// POST /auth/2fa/verify/ → {access, refresh, user}.
    func verify2FA(cloudPassword: String) async {
        guard let pendingToken = pending2FAToken else { return }
        pendingError = nil
        busy = true
        defer { busy = false }
        struct Body: Encodable { let pendingToken: String; let cloudPassword: String }
        do {
            let result: LoginResult = try await api.request(
                "auth/2fa/verify/", method: .post,
                body: Body(pendingToken: pendingToken, cloudPassword: cloudPassword), authed: false
            )
            if case let .success(access, refresh, user) = result {
                pending2FAToken = nil
                signIn(access: access, refresh: refresh, user: user)
            }
        } catch {
            pendingError = message(for: error)
        }
    }

    func cancel2FA() {
        pending2FAToken = nil
        pendingError = nil
    }

    private func signIn(access: String, refresh: String, user: User) {
        tokens.save(access: access, refresh: refresh)
        // A fresh interactive sign-in already has a valid token + a real user,
        // so the boot gate is satisfied immediately (no splash to hold).
        bootError = nil
        bootReady = true
        phase = .signedIn(user)
    }

    /// Public sign-in entry for the register / Google / email-verify flows,
    /// which obtain {access, refresh, user} from their own endpoints.
    func completeSignIn(access: String, refresh: String, user: User) {
        signIn(access: access, refresh: refresh, user: user)
    }

    private func message(for error: Error) -> String {
        (error as? APIError)?.errorDescription ?? error.localizedDescription
    }

    func logout() async {
        // Instant: clear local state + switch to the auth screen immediately,
        // then revoke the refresh token on the server in the background so the
        // user never waits on the network to sign out.
        let refresh = tokens.refresh
        tokens.clear()
        bootError = nil
        bootReady = true
        phase = .signedOut
        if let refresh {
            struct Body: Encodable { let refresh: String }
            Task.detached {
                _ = try? await APIClient.shared.requestData(
                    "auth/logout/", method: .post, body: Body(refresh: refresh))
            }
        }
    }

    private func handleForcedLogout() {
        tokens.clear()
        // Hard auth failure: clear the boot gate so the auth screen shows
        // immediately instead of staying behind the splash.
        bootError = nil
        bootReady = true
        phase = .signedOut
    }
}
