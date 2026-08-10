import SwiftUI

/// Sign-in screen — ports `app/(auth)/login.tsx`. Email + password with a
/// coral identity, the cloud-password 2FA step surfaced as a sheet, and
/// links out to Register / Forgot. The logo, title, fields and CTA cascade
/// in on appear (staggered fade + slide-up spring); the active field lifts
/// a coral glow and the primary button dips on press. All session calls go
/// straight to `AuthStore` (login / verify2FA / cancel2FA) untouched.
struct LoginView: View {
    @EnvironmentObject private var auth: AuthStore
    @State private var email = ""
    @State private var password = ""
    @State private var cloudPassword = ""
    @State private var showPassword = false
    @State private var showRegister = false
    @State private var showForgot = false
    @State private var showGoogle = false
    @State private var showTelegram = false
    @State private var appeared = false
    @FocusState private var focus: Field?

    private enum Field { case email, password }

    private var canSubmit: Bool {
        !email.trimmingCharacters(in: .whitespaces).isEmpty && !password.isEmpty && !auth.busy
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AuthPawBackdrop()

                ScrollView {
                    VStack(spacing: 0) {
                        Spacer(minLength: 28)
                        hero
                        card
                        footer
                        Spacer(minLength: 24)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 24)
                }
                .scrollDismissesKeyboard(.interactively)
                .zjScreen()
            }
            .navigationBarHidden(true)
        }
        .onAppear {
            guard !appeared else { return }
            withAnimation { appeared = true }
        }
        .sheet(isPresented: Binding(
            get: { auth.pending2FAToken != nil },
            set: { if !$0 { auth.cancel2FA() } }
        )) {
            twoFactorSheet
        }
        .sheet(isPresented: $showRegister) {
            RegisterView()
                .presentationDragIndicator(.visible)
                // A rounder corner over translucent material lets the coral
                // paws of the login screen stay faintly visible behind the
                // sheet, so it reads as sliding on top rather than replacing.
                .presentationCornerRadius(30)
                .presentationBackground(.regularMaterial)
        }
        .sheet(isPresented: $showForgot) {
            NavigationStack { ForgotPasswordView() }
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(30)
                .presentationBackground(.regularMaterial)
        }
        .sheet(isPresented: $showGoogle) { GoogleAuthView() }
        .sheet(isPresented: $showTelegram) { TelegramAuthView(kind: "login") }
    }

    private var hero: some View {
        VStack(spacing: 14) {
            RoundedRectangle(cornerRadius: 32, style: .continuous)
                .fill(AuthPalette.primaryGradient)
                .frame(width: 108, height: 108)
                .overlay(
                    Text("Z")
                        .font(.system(size: 60, weight: .black))
                        .foregroundStyle(.white)
                )
                .shadow(color: AuthPalette.coral.opacity(0.45), radius: 26, y: 14)
                .scaleEffect(appeared ? 1 : 0.6)
                .opacity(appeared ? 1 : 0)
                .animation(.spring(response: 0.6, dampingFraction: 0.62), value: appeared)

            Text("ZOOJOY")
                .font(.system(size: 12, weight: .black))
                .tracking(4)
                .foregroundStyle(AuthPalette.coral)
                .authAppear(appeared, index: 1)

            Text(t("auth.welcomeBack", "С возвращением"))
                .font(.system(size: 28, weight: .black))
                .foregroundStyle(.primary)
                .authAppear(appeared, index: 2)
            Text(t("auth.welcomeSubtitle", "Войди, чтобы продолжить заботиться о питомцах"))
                .font(.system(size: 15))
                .foregroundStyle(AuthPalette.warm)
                .multilineTextAlignment(.center)
                .authAppear(appeared, index: 3)
        }
        .padding(.bottom, 28)
    }

    private var card: some View {
        VStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                AuthFieldLabel(text: t("auth.emailLabel", "Эл. почта"))
                AuthInputRow(icon: "envelope", isFocused: focus == .email) {
                    TextField("you@example.com", text: $email)
                        .textContentType(.emailAddress)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($focus, equals: .email)
                        .submitLabel(.next)
                        .onSubmit { focus = .password }
                }
            }
            .authAppear(appeared, index: 4)

            VStack(alignment: .leading, spacing: 6) {
                AuthFieldLabel(text: t("auth.password", "Пароль"))
                AuthInputRow(
                    icon: "lock",
                    trailing: AnyView(eyeToggle),
                    isFocused: focus == .password
                ) {
                    Group {
                        if showPassword {
                            TextField("••••••••", text: $password)
                        } else {
                            SecureField("••••••••", text: $password)
                        }
                    }
                    .textContentType(.password)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($focus, equals: .password)
                    .submitLabel(.go)
                    .onSubmit(submit)
                }
            }
            .authAppear(appeared, index: 5)

            HStack {
                Spacer()
                Button(t("auth.forgotPassword", "Забыли пароль?")) { showForgot = true }
                    .font(.system(size: 12, weight: .black))
                    .foregroundStyle(AuthPalette.coral)
            }
            .authAppear(appeared, index: 6)

            if auth.pending2FAToken == nil, let error = auth.pendingError {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }

            AuthPrimaryButton(
                title: t("auth.signIn", "Войти"),
                busy: auth.busy,
                disabled: !canSubmit,
                action: submit
            )
            .authAppear(appeared, index: 7)

            divider
                .authAppear(appeared, index: 8)

            AuthGoogleButton {
                focus = nil
                showGoogle = true
            }
            .authAppear(appeared, index: 9)

            AuthTelegramButton {
                focus = nil
                showTelegram = true
            }
            .authAppear(appeared, index: 10)
        }
        .padding(20)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .stroke(Color.white.opacity(0.25), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.08), radius: 24, y: 12)
        .animation(.easeInOut(duration: 0.25), value: auth.pendingError)
    }

    private var footer: some View {
        VStack(spacing: 12) {
            HStack(spacing: 4) {
                Text(t("auth.noAccount", "Нет аккаунта?")).foregroundStyle(AuthPalette.warm)
                Button(t("auth.createArrow", "Создать →")) { showRegister = true }
                    .font(.system(size: 14, weight: .black))
                    .foregroundStyle(AuthPalette.coral)
            }
            .font(.system(size: 14))
        }
        .padding(.top, 22)
        .authAppear(appeared, index: 11)
    }

    private var eyeToggle: some View {
        Button { showPassword.toggle() } label: {
            Image(systemName: showPassword ? "eye.slash" : "eye")
                .foregroundStyle(AuthPalette.warm)
        }
    }

    private var divider: some View {
        HStack {
            Rectangle().fill(Color.secondary.opacity(0.2)).frame(height: 1)
            Text(t("auth.dividerOr", "ИЛИ")).font(.system(size: 10, weight: .black)).tracking(1.2)
                .foregroundStyle(AuthPalette.warm).padding(.horizontal, 12)
            Rectangle().fill(Color.secondary.opacity(0.2)).frame(height: 1)
        }
    }

    private var twoFactorSheet: some View {
        VStack(spacing: 20) {
            Spacer(minLength: 8)
            AuthIconHero(icon: "lock.shield.fill", size: 80)
            Text(t("auth.twoFactorTitle", "Двухэтапная проверка"))
                .font(.system(size: 22, weight: .black))
            Text(t("auth.enterCloudPassword", "Введите облачный пароль"))
                .foregroundStyle(AuthPalette.warm)
                .font(.system(size: 14))

            VStack(alignment: .leading, spacing: 6) {
                AuthFieldLabel(text: t("auth.cloudPassword", "Облачный пароль"))
                AuthInputRow(icon: "shield") {
                    SecureField("••••", text: $cloudPassword)
                        .textContentType(.password)
                        .submitLabel(.go)
                        .onSubmit(verify)
                }
            }

            if let error = auth.pendingError {
                Text(error).foregroundStyle(.red).font(.footnote).multilineTextAlignment(.center)
            }

            AuthPrimaryButton(
                title: t("common.confirm", "Подтвердить"),
                icon: nil,
                busy: auth.busy,
                disabled: cloudPassword.isEmpty,
                action: verify
            )

            Spacer()
        }
        .padding(24)
        .background(AuthPalette.cream.ignoresSafeArea())
        .presentationDetents([.medium])
        .onDisappear { cloudPassword = "" }
    }

    private func submit() {
        guard canSubmit else { return }
        focus = nil
        Task { await auth.login(email: email.trimmingCharacters(in: .whitespaces).lowercased(), password: password) }
    }

    private func verify() {
        guard !cloudPassword.isEmpty, !auth.busy else { return }
        Task { await auth.verify2FA(cloudPassword: cloudPassword) }
    }
}
