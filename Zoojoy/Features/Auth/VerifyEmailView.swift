import SwiftUI

/// Deep-link landing for the email-verification flow — ports
/// `app/verify.tsx` and the universal-link forwarder
/// `app/accounts/verify/[uidb64]/[token].tsx`.
///
/// Entered from `zoojoy://verify?uidb64=…&token=…` or the universal
/// link on zoojoy.uz. POSTs the pair to /auth/verify-email/ and, on
/// success, hands {access, refresh, user} to `AuthStore` to enter the
/// app. On failure shows a retry-to-login card.
struct VerifyEmailView: View {
    let uidb64: String?
    let token: String?

    @EnvironmentObject private var auth: AuthStore
    /// Called when the user taps the failure CTA (typically: dismiss to
    /// the login screen).
    var onFailLogin: () -> Void = {}

    @State private var error: String?
    @State private var started = false

    var body: some View {
        ZStack {
            AuthPalette.cream.ignoresSafeArea()
            if let error {
                AuthResultCard(
                    success: false,
                    title: t("auth.verify.failedTitle", "Не удалось подтвердить"),
                    message: error,
                    ctaTitle: t("auth.signIn", "Войти"),
                    action: onFailLogin
                )
            } else {
                VStack(spacing: 12) {
                    AuthBouncingCat(size: 120)
                    Text(t("auth.verify.inProgress", "Подтверждаем email…"))
                        .font(.system(size: 15, weight: .bold))
                }
            }
        }
        .navigationBarBackButtonHidden(true)
        .task {
            guard !started else { return }
            started = true
            await verify()
        }
    }

    @MainActor
    private func verify() async {
        guard let uidb64, let token, !uidb64.isEmpty, !token.isEmpty else {
            error = t("auth.verify.brokenLink", "Ссылка повреждена"); return
        }
        do {
            let res = try await AuthExtraAPI.verifyEmail(uidb64: uidb64, token: token)
            auth.completeSignIn(access: res.access, refresh: res.refresh, user: res.user)
        } catch {
            self.error = zjErrorMessage(error)
        }
    }
}
