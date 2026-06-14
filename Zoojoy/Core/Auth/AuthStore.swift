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

    private let api = APIClient.shared
    private let tokens = TokenStore.shared

    /// Cache key for the cached /users/me/ payload (instant-boot profile).
    static let meCacheKey = "user.me"

    func bootstrap() async {
        // Wire the "refresh token is dead" hook so a 401 from the
        // refresh endpoint bounces the user to the login screen.
        await api.setOnAuthFailed { [weak self] in
            await self?.handleForcedLogout()
        }

        guard tokens.isLoggedIn else {
            phase = .signedOut
            return
        }
        // Instant boot: paint the cached profile (name + avatar) immediately
        // so the header / profile aren't blank while we re-validate.
        if let cached: User = ResponseCache.shared.object(for: Self.meCacheKey) {
            phase = .signedIn(cached)
        }
        // Validate the session, and cache the raw bytes for the next cold launch.
        do {
            let data = try await api.requestData("users/me/")
            ResponseCache.shared.store(data, for: Self.meCacheKey)
            if let me: User = APIClient.decodeObject(data) {
                phase = .signedIn(me)
            }
        } catch {
            // A rejected refresh token already cleared the Keychain (real
            // sign-out). Otherwise keep whatever we already showed (cached
            // user, or a placeholder so the signed-in shell still loads).
            if !tokens.isLoggedIn {
                phase = .signedOut
            } else if case .signedIn = phase {
                // keep the cached user already on screen
            } else {
                phase = .signedIn(User(id: -1))
            }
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
        if let refresh = tokens.refresh {
            struct Body: Encodable { let refresh: String }
            _ = try? await api.requestData("auth/logout/", method: .post, body: Body(refresh: refresh))
        }
        tokens.clear()
        phase = .signedOut
    }

    private func handleForcedLogout() {
        tokens.clear()
        phase = .signedOut
    }
}
