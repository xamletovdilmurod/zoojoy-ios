import SwiftUI
import AuthenticationServices

/// "Continue with Apple" — Apple's native Sign in with Apple button, required
/// by App Store Guideline 4.8 alongside the Google / Telegram logins. The
/// identity token is verified server-side (auth/apple/exchange/), which
/// creates or links the account by Apple's stable id and returns the JWT pair.
struct AuthAppleButton: View {
    @EnvironmentObject private var auth: AuthStore
    @Environment(\.colorScheme) private var scheme
    var disabled: Bool = false
    var onError: (String) -> Void = { _ in }

    var body: some View {
        SignInWithAppleButton(
            .continue,
            onRequest: { $0.requestedScopes = [.fullName, .email] },
            onCompletion: handle
        )
        .signInWithAppleButtonStyle(scheme == .dark ? .white : .black)
        .frame(maxWidth: .infinity)
        .frame(height: 50)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .opacity(disabled ? 0.45 : 1)
        .allowsHitTesting(!disabled)
    }

    private func handle(_ result: Result<ASAuthorization, Error>) {
        switch result {
        case .success(let authorization):
            guard let cred = authorization.credential as? ASAuthorizationAppleIDCredential,
                  let data = cred.identityToken,
                  let token = String(data: data, encoding: .utf8) else {
                onError(t("auth.apple.failed", "Не удалось войти через Apple"))
                return
            }
            // Apple provides the name only on the very first authorization.
            let name = [cred.fullName?.givenName, cred.fullName?.familyName]
                .compactMap { $0 }.joined(separator: " ")
            Task {
                do { try await auth.signInWithApple(identityToken: token, fullName: name) }
                catch { onError(zjErrorMessage(error)) }
            }
        case .failure(let error):
            // A user-cancelled sheet is not an error worth surfacing.
            if (error as? ASAuthorizationError)?.code == .canceled { return }
            onError(zjErrorMessage(error))
        }
    }
}
