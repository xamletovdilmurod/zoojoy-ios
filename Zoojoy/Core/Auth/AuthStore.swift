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
    /// `nonisolated` so a surface that re-reads `/users/me/` off the main actor
    /// can refresh the same entry without hopping back for the key alone.
    nonisolated static let meCacheKey = "user.me"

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

        // INSTANT BOOT for a returning user: if we have a cached profile, show
        // the app immediately and validate + warm in the BACKGROUND. The user
        // never waits on the network, and a slow warm-up / media flood can no
        // longer surface a "failed to load" error on a perfectly good session.
        // A genuinely dead session is handled by the global 401 → forced-logout
        // hook, which drops to the login screen.
        if let cached: User = ResponseCache.shared.object(for: Self.meCacheKey) {
            phase = .signedIn(cached)
            bootReady = true
            RealtimeStore.shared.connect()
            Task { await self.validateSessionInBackground() }
            return
        }

        // First launch / no cached profile: we must validate before showing the
        // app, so the splash genuinely covers the first load.
        await api.ensureValidAccessToken()
        do {
            let data = try await api.requestData("users/me/")
            ResponseCache.shared.store(data, for: Self.meCacheKey)
            phase = .signedIn(APIClient.decodeObject(data) ?? User(id: -1))
        } catch {
            // Rejected refresh token already cleared the Keychain → real sign
            // out. Token still intact = transient (5xx/offline): on a FIRST
            // launch with nothing cached, a retry is the honest option.
            if !tokens.isLoggedIn {
                phase = .signedOut
            } else {
                bootError = message(for: error)
                return
            }
        }
        bootReady = true
        if case .signedIn = phase { RealtimeStore.shared.connect() }
        Task { await warmFirstContent() }
    }

    /// Background re-validation for an instant-booted (cached) session: refresh
    /// the token if needed, re-fetch users/me to update the cached profile, and
    /// warm first content. Never blocks the UI or raises a boot error — a dead
    /// refresh token is caught by the global 401 hook.
    private func validateSessionInBackground() async {
        await api.ensureValidAccessToken()
        if let data = try? await api.requestData("users/me/") {
            ResponseCache.shared.store(data, for: Self.meCacheKey)
            if let me: User = APIClient.decodeObject(data) { phase = .signedIn(me) }
        }
        await warmFirstContent()
    }

    /// Called by RootView's safety cap when boot hasn't resolved in time. If we
    /// already have a signed-in session (e.g. cached profile), just let the user
    /// in rather than blocking on a slow warm-up; only show the retryable error
    /// when there's no usable session at all.
    func markBootTimedOut() {
        guard !bootReady else { return }
        if case .signedIn = phase {
            bootReady = true
        } else if bootError == nil {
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
                async let feed: Void = { _ = try? await HomeAPI.fetchFeedPage() }()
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
        RealtimeStore.shared.connect()
    }

    /// Public sign-in entry for the register / Google / email-verify flows,
    /// which obtain {access, refresh, user} from their own endpoints.
    func completeSignIn(access: String, refresh: String, user: User) {
        signIn(access: access, refresh: refresh, user: user)
    }

    /// Sign in / sign up with Apple. The identity token is verified server-side
    /// (auth/apple/exchange/), which creates or links the account by Apple's
    /// stable id and returns the JWT pair. `fullName` is sent only on the first
    /// sign-in, when Apple provides it.
    func signInWithApple(identityToken: String, fullName: String) async throws {
        let r = try await AuthExtraAPI.appleExchange(identityToken: identityToken, fullName: fullName)
        completeSignIn(access: r.access, refresh: r.refresh, user: r.user)
    }

    /// Handle an incoming `zoojoy://…` deep link. Currently the Telegram bot's
    /// "Открыть Zoojoy" button (`zoojoy://telegram-auth?exchange=…`): redeem the
    /// one-time token for the JWT pair and sign in. No-op for anything else.
    func handleDeepLink(_ url: URL) async {
        guard url.scheme == "zoojoy" else { return }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? {
            items.first(where: { $0.name == name })?.value?.nilIfEmpty
        }

        switch url.host {
        case "telegram-auth":
            guard let exchange = value("exchange") else { return }
            if let r = try? await AuthExtraAPI.telegramExchange(exchange: exchange),
               r.status == "ok", let a = r.access, let rf = r.refresh, let u = r.user {
                signIn(access: a, refresh: rf, user: u)
            }

        // Tapped "Открыть в приложении" in the confirmation email. The web
        // link lands here through /app/verify/, which bounces https → scheme
        // because Gmail refuses to link a custom scheme directly.
        case "verify":
            guard let uid = value("uidb64"), let token = value("token") else {
                bootError = t("auth.error.linkCorrupted", "Ссылка повреждена")
                return
            }
            do {
                let r = try await AuthExtraAPI.verifyEmail(uidb64: uid, token: token)
                signIn(access: r.access, refresh: r.refresh, user: r.user)
            } catch {
                bootError = message(for: error)
            }

        default:
            return
        }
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
        // The cached profile belongs to the session that just ended: drop it,
        // or the next account to sign in on this device instant-boots as the
        // previous one (name, avatar, profile-completion) until /users/me/
        // answers.
        ResponseCache.shared.remove(Self.meCacheKey)
        RealtimeStore.shared.disconnect()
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
        ResponseCache.shared.remove(Self.meCacheKey)
        RealtimeStore.shared.disconnect()
        // Hard auth failure: clear the boot gate so the auth screen shows
        // immediately instead of staying behind the splash.
        bootError = nil
        bootReady = true
        phase = .signedOut
    }
}

private extension String {
    /// Query values arrive as "" rather than nil when a link is malformed.
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
