import SwiftUI

/// Password-reset request — ports `app/(auth)/forgot-password.tsx`.
/// POSTs the email to /auth/password/forgot/ (no tokens returned) and
/// swaps to a "letter sent" confirmation. The actual reset is handled
/// by `ResetPasswordView`, reached from the email deep link.
struct ForgotPasswordView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var email = ""
    @State private var busy = false
    @State private var sent = false
    @State private var error: String?
    @FocusState private var focused: Bool

    var body: some View {
        ZStack {
            AuthPalette.cream.ignoresSafeArea()
            if sent {
                AuthResultCard(
                    success: true,
                    title: t("auth.forgotSentTitle", "Письмо отправлено"),
                    message: t("auth.forgotSentMessage", "Если email найден — мы отправили ссылку для сброса. Проверь входящие и папку «Спам»."),
                    ctaTitle: t("auth.backToLogin", "← Вернуться ко входу"),
                    action: { dismiss() }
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
            AuthIconHero(icon: "envelope.fill", size: 80)
                .padding(.bottom, 24)
            Text(t("auth.forgotTitle", "Сброс пароля"))
                .font(.system(size: 28, weight: .black))
            Text(t("auth.forgotSubtitle", "Укажи email — отправим ссылку для сброса пароля"))
                .font(.system(size: 15))
                .foregroundStyle(AuthPalette.warm)
                .multilineTextAlignment(.center)
                .padding(.top, 8)
                .padding(.bottom, 32)
                .padding(.horizontal, 16)

            VStack(alignment: .leading, spacing: 6) {
                AuthFieldLabel(text: t("auth.email", "Эл. почта"))
                AuthInputRow(icon: "envelope") {
                    TextField("you@example.com", text: $email)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($focused)
                        .submitLabel(.go)
                        .onSubmit(submit)
                }
            }
            .padding(.bottom, 24)

            if let error {
                Text(error).font(.footnote).foregroundStyle(.red)
                    .multilineTextAlignment(.center).padding(.bottom, 12)
            }

            AuthPrimaryButton(
                title: t("auth.forgotSubmit", "Отправить ссылку"),
                icon: "paperplane.fill",
                busy: busy,
                disabled: email.trimmingCharacters(in: .whitespaces).isEmpty,
                action: submit
            )
            Spacer()
            Spacer()
        }
        .padding(.horizontal, 24)
        .onAppear { focused = true }
    }

    private func submit() {
        let trimmed = email.trimmingCharacters(in: .whitespaces).lowercased()
        guard !trimmed.isEmpty, !busy else { return }
        focused = false
        error = nil
        busy = true
        Task {
            do {
                try await AuthExtraAPI.forgotPassword(email: trimmed)
                sent = true
            } catch {
                self.error = t("auth.forgotFailed", "Не удалось отправить письмо")
            }
            busy = false
        }
    }
}
