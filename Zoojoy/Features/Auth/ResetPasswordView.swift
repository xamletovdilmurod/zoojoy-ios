import SwiftUI

/// New-password screen for the reset deep link
/// (`zoojoy://reset?uidb64=…&token=…` or the universal-link path that
/// forwards the same params). POSTs to /auth/password/reset/, which
/// returns no tokens — on success we show a confirmation and bounce the
/// user back to login. Mirrors the `resetPassword` call in auth.ts.
struct ResetPasswordView: View {
    let uidb64: String
    let token: String
    var onDone: () -> Void = {}

    @State private var password = ""
    @State private var password2 = ""
    @State private var showPassword = false
    @State private var busy = false
    @State private var done = false
    @State private var error: String?
    @FocusState private var focus: Field?

    private enum Field { case password, password2 }

    var body: some View {
        ZStack {
            AuthPalette.cream.ignoresSafeArea()
            if done {
                AuthResultCard(
                    success: true,
                    title: t("auth.resetPassword.doneTitle", "Пароль обновлён"),
                    message: t("auth.resetPassword.doneMessage", "Теперь войди с новым паролем."),
                    ctaTitle: t("auth.signIn", "Войти"),
                    action: onDone
                )
            } else {
                form
            }
        }
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var form: some View {
        VStack(spacing: 0) {
            Spacer()
            AuthIconHero(icon: "lock.rotation", size: 80).padding(.bottom, 24)
            Text(t("auth.resetPassword.title", "Новый пароль"))
                .font(.system(size: 28, weight: .black))
            Text(t("auth.resetPassword.subtitle", "Придумай новый пароль для входа"))
                .font(.system(size: 15)).foregroundStyle(AuthPalette.warm)
                .multilineTextAlignment(.center)
                .padding(.top, 8).padding(.bottom, 32)

            VStack(alignment: .leading, spacing: 6) {
                AuthFieldLabel(text: t("auth.password", "Пароль"))
                AuthInputRow(icon: "lock", trailing: AnyView(eyeToggle)) {
                    Group {
                        if showPassword { TextField(t("auth.resetPassword.passwordPlaceholder", "Минимум 8 символов"), text: $password) }
                        else { SecureField(t("auth.resetPassword.passwordPlaceholder", "Минимум 8 символов"), text: $password) }
                    }
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($focus, equals: .password)
                }
                PasswordRulesView(password: password)
            }
            .padding(.bottom, 14)

            VStack(alignment: .leading, spacing: 6) {
                AuthFieldLabel(text: t("auth.resetPassword.repeatLabel", "Повторите пароль"))
                AuthInputRow(icon: passwordsMatch ? "checkmark.circle.fill" : "checkmark.circle") {
                    Group {
                        if showPassword { TextField(t("auth.resetPassword.repeatPlaceholder", "Ещё раз"), text: $password2) }
                        else { SecureField(t("auth.resetPassword.repeatPlaceholder", "Ещё раз"), text: $password2) }
                    }
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($focus, equals: .password2)
                }
            }
            .padding(.bottom, 24)

            if let error {
                Text(error).font(.footnote).foregroundStyle(.red)
                    .multilineTextAlignment(.center).padding(.bottom, 12)
            }

            AuthPrimaryButton(
                title: t("auth.resetPassword.submit", "Сохранить пароль"),
                icon: nil,
                busy: busy,
                disabled: !passwordsMatch || !PasswordRules.isValid(password),
                action: submit
            )
            Spacer(); Spacer()
        }
        .padding(.horizontal, 24)
    }

    private var passwordsMatch: Bool { !password.isEmpty && password == password2 }

    private var eyeToggle: some View {
        Button { showPassword.toggle() } label: {
            Image(systemName: showPassword ? "eye.slash" : "eye").foregroundStyle(AuthPalette.warm)
        }
    }

    private func submit() {
        guard passwordsMatch, PasswordRules.isValid(password), !busy else { return }
        focus = nil
        error = nil
        busy = true
        Task {
            do {
                try await AuthExtraAPI.resetPassword(uidb64: uidb64, token: token, newPassword: password)
                done = true
            } catch {
                self.error = zjErrorMessage(error)
            }
            busy = false
        }
    }
}
