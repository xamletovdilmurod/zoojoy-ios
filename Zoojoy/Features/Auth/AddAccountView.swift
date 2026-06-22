import SwiftUI

/// Sign into a SECOND account while already authenticated — ports
/// `app/(auth)/add-account.tsx`. Reached from the profile account
/// switcher. Differs from `LoginView`: a real back button, a compact
/// header, and a callout naming the currently-active session.
///
/// The 2FA step mirrors LoginView. On success it funnels {access,
/// refresh, user} into `AuthStore.completeSignIn`, which swaps the
/// active session to the new account.
struct AddAccountView: View {
    @EnvironmentObject private var auth: AuthStore
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model = AddAccountModel()
    @FocusState private var focus: Field?

    private enum Field { case email, password, cloud }

    /// Name of the session currently signed in, for the callout.
    private var currentName: String? {
        if case let .signedIn(user) = auth.phase { return user.name }
        return nil
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header

                if model.pendingToken == nil, let currentName {
                    currentSessionCallout(currentName)
                }

                if model.pendingToken == nil {
                    VStack(alignment: .leading, spacing: 14) {
                        VStack(alignment: .leading, spacing: 6) {
                            AuthFieldLabel(text: t("addAccount.emailLabel", "Эл. почта"))
                            AuthInputRow(icon: "envelope") {
                                TextField("you@example.com", text: $model.email)
                                    .keyboardType(.emailAddress)
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                                    .focused($focus, equals: .email)
                            }
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            AuthFieldLabel(text: t("auth.password", "Пароль"))
                            AuthInputRow(icon: "lock", trailing: AnyView(eyeToggle)) {
                                Group {
                                    if model.showPassword { TextField("••••••••", text: $model.password) }
                                    else { SecureField("••••••••", text: $model.password) }
                                }
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .focused($focus, equals: .password)
                            }
                        }
                    }
                    .padding(.top, 4)
                } else {
                    VStack(alignment: .leading, spacing: 6) {
                        AuthFieldLabel(text: t("auth.cloudPassword", "Облачный пароль"))
                        AuthInputRow(icon: "shield") {
                            SecureField("••••", text: $model.cloud)
                                .tracking(4)
                                .focused($focus, equals: .cloud)
                        }
                    }
                    .padding(.top, 4)
                }

                if let error = model.error {
                    Text(error).font(.footnote).foregroundStyle(.red)
                        .multilineTextAlignment(.leading).padding(.top, 12)
                }

                AuthPrimaryButton(
                    title: t("addAccount.signInCta", "Войти в аккаунт"),
                    icon: "arrow.right.to.line",
                    busy: model.busy,
                    action: submit
                )
                .padding(.top, 24)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 32)
        }
        .background(AuthPalette.cream.ignoresSafeArea())
        .zjScreen()
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button { dismiss() } label: { Image(systemName: "chevron.left") }
                    .tint(AuthPalette.coral)
            }
        }
        .onChange(of: model.signedIn) { _, done in
            if let r = done {
                auth.completeSignIn(access: r.access, refresh: r.refresh, user: r.user)
                dismiss()
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 14) {
            AuthIconHero(icon: "person.badge.plus", size: 56)
            Text(model.pendingToken == nil
                 ? t("addAccount.title", "Добавить аккаунт")
                 : t("addAccount.twoFactorTitle", "Двухэтапная проверка"))
                .font(.system(size: 28, weight: .black))
            Text(model.pendingToken == nil
                 ? t("addAccount.subtitleShort", "Войди в другой аккаунт, не выходя из текущего.")
                 : t("addAccount.twoFactorSubtitle", "Введите облачный пароль для этого аккаунта."))
                .font(.system(size: 14)).foregroundStyle(AuthPalette.warm)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 8)
        .padding(.bottom, 24)
    }

    private func currentSessionCallout(_ name: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "checkmark")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(Color(red: 0.039, green: 0.518, blue: 1.0))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(t("addAccount.currentEyebrow", "ТЕКУЩИЙ АККАУНТ"))
                    .font(.system(size: 11, weight: .black)).tracking(0.6)
                    .foregroundStyle(Color(red: 0.039, green: 0.518, blue: 1.0))
                Text(name).font(.system(size: 13.5, weight: .bold)).lineLimit(1)
            }
            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(Color(red: 0.039, green: 0.518, blue: 1.0).opacity(0.10))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
            .stroke(Color(red: 0.039, green: 0.518, blue: 1.0).opacity(0.30), lineWidth: 1))
        .padding(.bottom, 24)
    }

    private var eyeToggle: some View {
        Button { model.showPassword.toggle() } label: {
            Image(systemName: model.showPassword ? "eye.slash" : "eye").foregroundStyle(AuthPalette.warm)
        }
    }

    private func submit() {
        focus = nil
        Task { await model.submit() }
    }
}

@MainActor
final class AddAccountModel: ObservableObject {
    @Published var email = ""
    @Published var password = ""
    @Published var cloud = ""
    @Published var showPassword = false
    @Published var busy = false
    @Published var error: String?
    @Published var pendingToken: String?
    @Published var signedIn: AuthTokenResponse?

    func submit() async {
        if pendingToken == nil { await login() } else { await verify2FA() }
    }

    private func login() async {
        let trimmed = email.trimmingCharacters(in: .whitespaces).lowercased()
        guard !trimmed.isEmpty, !password.isEmpty else {
            error = t("addAccount.needEmailPassword", "Введите email и пароль"); return
        }
        error = nil
        busy = true
        defer { busy = false }
        do {
            let result = try await AuthExtraAPI.login(email: trimmed, password: password)
            switch result {
            case let .needs2FA(token):
                pendingToken = token
            case let .success(access, refresh, user):
                signedIn = AuthTokenResponse(access: access, refresh: refresh, user: user)
            }
        } catch {
            self.error = zjErrorMessage(error)
        }
    }

    private func verify2FA() async {
        guard let pendingToken, !cloud.isEmpty else { return }
        error = nil
        busy = true
        defer { busy = false }
        do {
            let res = try await AuthExtraAPI.verify2FA(pendingToken: pendingToken, cloudPassword: cloud)
            signedIn = res
        } catch {
            self.error = zjErrorMessage(error)
        }
    }
}
