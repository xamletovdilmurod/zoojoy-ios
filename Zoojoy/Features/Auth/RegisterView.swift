import SwiftUI

/// Account creation with arithmetic captcha — ports
/// `app/(auth)/register.tsx`. Signup asks for an email and a password and
/// nothing else: the backend derives the public @handle from the address,
/// and the name / photo / city / phone / bio are gathered later by the
/// profile-completion nudge on the home screen. On success the backend
/// creates the (inactive) account and emails a verification link.
/// Apple Guideline 1.2 requires the explicit terms toggle before any UGC
/// access, so submit stays disabled until the captcha is solved AND the
/// box is checked.
struct RegisterView: View {
    /// Closes the screen. Presented inside `ZjSheet` there is no system
    /// presentation for `\.dismiss` to end, so the host passes the way out.
    var onClose: (() -> Void)? = nil

    @EnvironmentObject private var auth: AuthStore
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model = RegisterModel()
    @FocusState private var focus: Field?
    @State private var appeared = false
    /// Bumped every time the server rejects the form, which drives the shake.
    @State private var shakes = 0

    private enum Field { case email, password1, password2, captcha }

    var body: some View {
        ZStack {
            AuthPawBackdrop()

            ScrollView {
                VStack(spacing: 16) {
                    header

                    VStack(spacing: 16) {
                        field(t("auth.email", "Эл. почта"), icon: "envelope", focusedField: .email) {
                            TextField(t("auth.emailPlaceholder", "you@example.com"), text: $model.email)
                                .keyboardType(.emailAddress)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .focused($focus, equals: .email)
                        }
                        .authAppear(appeared, index: 2)

                        FieldVerdictRow(verdict: model.emailVerdict, checking: model.checkingEmail)

                        VStack(alignment: .leading, spacing: 6) {
                            AuthFieldLabel(text: t("auth.password", "Пароль"))
                            AuthInputRow(icon: "lock", trailing: AnyView(eyeToggle), isFocused: focus == .password1) {
                                Group {
                                    if model.showPassword {
                                        TextField(t("auth.minChars", "Минимум 8 символов"), text: $model.password1)
                                    } else {
                                        SecureField(t("auth.minChars", "Минимум 8 символов"), text: $model.password1)
                                    }
                                }
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .focused($focus, equals: .password1)
                            }
                            PasswordRulesView(password: model.password1)
                        }
                        .authAppear(appeared, index: 3)

                        VStack(alignment: .leading, spacing: 6) {
                            AuthFieldLabel(text: t("auth.repeatPassword", "Повторите пароль"))
                            AuthInputRow(icon: passwordsMatch ? "checkmark.circle.fill" : "checkmark.circle", isFocused: focus == .password2) {
                                Group {
                                    if model.showPassword {
                                        TextField(t("auth.passwordRepeatPlaceholder", "Ещё раз"), text: $model.password2)
                                    } else {
                                        SecureField(t("auth.passwordRepeatPlaceholder", "Ещё раз"), text: $model.password2)
                                    }
                                }
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .focused($focus, equals: .password2)
                            }
                        }
                        .authAppear(appeared, index: 4)
                    }

                    captchaCard.authAppear(appeared, index: 5)
                    termsToggle.authAppear(appeared, index: 6)

                    if let error = model.error {
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 13))
                            Text(error)
                                .font(.footnote)
                                .multilineTextAlignment(.leading)
                        }
                        .foregroundStyle(.red)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 11)
                        .background(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(Color.red.opacity(0.10))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .stroke(Color.red.opacity(0.28), lineWidth: 1)
                                )
                        )
                        .authShake(shakes)
                        .transition(.asymmetric(
                            insertion: .push(from: .top).combined(with: .opacity),
                            removal: .opacity
                        ))
                    }

                    AuthPrimaryButton(
                        title: t("auth.register", "Зарегистрироваться"),
                        busy: model.busy,
                        disabled: model.captcha == nil || !model.agreed
                                  || !PasswordRules.isValid(model.password1)
                                  || !model.identityIsFree,
                        action: submit
                    )
                    .authAppear(appeared, index: 7)

                    divider.authAppear(appeared, index: 8)

                    AuthAppleButton(disabled: !model.agreed, onError: { model.error = $0 })
                        .authAppear(appeared, index: 9)

                    AuthGoogleButton(label: "Sign up with Google", disabled: !model.agreed) {
                        showGoogle = true
                    }
                    .authAppear(appeared, index: 9)

                    AuthTelegramButton(label: t("auth.telegram.signUp", "Регистрация через Telegram"),
                                       disabled: !model.agreed) {
                        showTelegram = true
                    }
                    .authAppear(appeared, index: 9)
                    if !model.agreed {
                        Text(t("auth.acceptTermsForGoogle", "Сначала примите условия выше, чтобы войти через Google."))
                            .font(.system(size: 11))
                            .foregroundStyle(AuthPalette.warm)
                            .multilineTextAlignment(.center)
                    }

                    HStack(spacing: 4) {
                        Text(t("auth.haveAccount", "Уже есть аккаунт?")).foregroundStyle(AuthPalette.warm)
                        Button(t("auth.signInArrow", "Войти →")) { close() }
                            .font(.system(size: 14, weight: .black))
                            .foregroundStyle(AuthPalette.coral)
                    }
                    .font(.system(size: 14))
                    .padding(.top, 8)
                    .padding(.bottom, 24)
                    .authAppear(appeared, index: 10)
                }
                .padding(.horizontal, 24)
            }
            .scrollDismissesKeyboard(.interactively)
            .zjScreen()
        }
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            guard !appeared else { return }
            // Hold the cascade until the sheet has finished travelling up.
            // Firing it in the same frame as the presentation spends the
            // whole stagger behind the moving sheet, so the form looks
            // static the moment it lands — the animation happens where
            // nobody can see it.
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(240))
                appeared = true
            }
        }
        .task { await model.loadCaptcha() }
        .onChange(of: model.error) { _, now in
            guard now != nil else { return }
            withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) { shakes += 1 }
            AuthHaptics.reject()
        }
        .onChange(of: focus) { _, now in
            if now != nil { AuthHaptics.focus() }
        }
        .onChange(of: model.verificationSent) { _, sent in
            if sent { AuthHaptics.success() }
        }
        .alert(t("auth.checkEmailTitle", "Подтвердите email"),
               isPresented: $model.verificationSent) {
            Button(t("common.ok", "OK")) { close() }
        } message: {
            Text(t("auth.checkEmailBody", "Мы отправили письмо для подтверждения на вашу почту. Откройте ссылку из письма, затем войдите."))
        }
        .sheet(isPresented: $showGoogle) { GoogleAuthView() }
        .sheet(isPresented: $showTelegram) { TelegramAuthView(kind: "signup") }
    }

    @State private var showGoogle = false
    @State private var showTelegram = false

    private var passwordsMatch: Bool {
        !model.password1.isEmpty && model.password1 == model.password2
    }

    private var header: some View {
        VStack(spacing: 12) {
            AuthIconHero(icon: "person.badge.plus")
                .shadow(color: AuthPalette.coral.opacity(0.4), radius: 22, y: 12)
                .scaleEffect(appeared ? 1 : 0.6)
                .opacity(appeared ? 1 : 0)
                .animation(.spring(response: 0.6, dampingFraction: 0.62), value: appeared)
            Text(t("auth.createAccount", "Создать аккаунт"))
                .font(.system(size: 28, weight: .black))
                .authAppear(appeared, index: 1)
            Text(t("auth.signupOnlyEmail", "Только почта и пароль — остальное заполните позже, когда захотите."))
                .font(.system(size: 15))
                .foregroundStyle(AuthPalette.warm)
                .multilineTextAlignment(.center)
                .authAppear(appeared, index: 1)
        }
        .padding(.top, 8)
        .padding(.bottom, 12)
    }

    private var eyeToggle: some View {
        Button { model.showPassword.toggle() } label: {
            Image(systemName: model.showPassword ? "eye.slash" : "eye")
                .foregroundStyle(AuthPalette.warm)
        }
    }

    @ViewBuilder
    private func field(_ label: String, icon: String, focusedField: Field, @ViewBuilder _ input: @escaping () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            AuthFieldLabel(text: label)
            AuthInputRow(icon: icon, isFocused: focus == focusedField, content: input)
        }
    }

    private var captchaCard: some View {
        Group {
            if let captcha = model.captcha {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 6) {
                        Image(systemName: "shield").font(.system(size: 12))
                        Text(t("auth.captchaHumanCheck", "ПРОВЕРКА НА ЧЕЛОВЕКА"))
                            .font(.system(size: 10, weight: .black)).tracking(1.2)
                    }
                    .foregroundStyle(AuthPalette.coral)

                    HStack(spacing: 12) {
                        Text("\(captcha.question) = ?")
                            .font(.system(size: 22, weight: .black))
                            .frame(maxWidth: .infinity, alignment: .leading)
                        TextField("?", text: $model.captchaAnswer)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.center)
                            .font(.system(size: 20, weight: .black))
                            .frame(width: 72)
                            .padding(.vertical, 10)
                            .background(Color.zjTertiary)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(AuthPalette.coral.opacity(0.3), lineWidth: 2))
                            .focused($focus, equals: .captcha)
                        Button { Task { await model.loadCaptcha() } } label: {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 16))
                                .foregroundStyle(AuthPalette.coral)
                                .frame(width: 40, height: 40)
                                .background(AuthPalette.coral.opacity(0.1))
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                    }
                }
                .padding(16)
                .background(Color.zjElevated)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(AuthPalette.coral.opacity(0.2), lineWidth: 2))
                .transition(.opacity.combined(with: .move(edge: .top)))
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 6) {
                        Image(systemName: "shield").font(.system(size: 12))
                        Text(t("auth.captchaHumanCheck", "ПРОВЕРКА НА ЧЕЛОВЕКА"))
                            .font(.system(size: 10, weight: .black)).tracking(1.2)
                    }
                    .foregroundStyle(AuthPalette.coral)

                    HStack(spacing: 12) {
                        SkeletonBar(height: 22)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        SkeletonBar(width: 72, height: 44, cornerRadius: 12)
                        SkeletonBar(width: 40, height: 40, cornerRadius: 12)
                    }
                    .shimmering()
                }
                .padding(16)
                .background(Color.zjElevated)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(AuthPalette.coral.opacity(0.2), lineWidth: 2))
                .accessibilityHidden(true)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    private var termsToggle: some View {
        Button { model.agreed.toggle() } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: model.agreed ? "checkmark.square.fill" : "square")
                    .font(.system(size: 22))
                    .foregroundStyle(model.agreed ? AuthPalette.coral : AuthPalette.warm)
                VStack(alignment: .leading, spacing: 4) {
                    Text(t("auth.termsAgreement", "Я соглашаюсь с Правилами Zoojoy и подтверждаю: Zoojoy применяет нулевую терпимость к оскорбительному контенту, спаму, мошенничеству и абьюзу. За нарушение — мгновенная блокировка."))
                        .font(.system(size: 13))
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.leading)
                    if let url = URL(string: "https://www.zoojoy.uz/privacy/") {
                        Link(t("auth.privacyPolicyArrow", "Политика конфиденциальности →"), destination: url)
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(AuthPalette.coral)
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.zjElevated)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(AuthPalette.coral.opacity(0.18), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private var divider: some View {
        HStack {
            Rectangle().fill(Color.secondary.opacity(0.2)).frame(height: 1)
            Text(t("common.orUpper", "ИЛИ")).font(.system(size: 10, weight: .black)).tracking(1.2)
                .foregroundStyle(AuthPalette.warm).padding(.horizontal, 12)
            Rectangle().fill(Color.secondary.opacity(0.2)).frame(height: 1)
        }
        .padding(.top, 8)
    }

    /// Prefer the host's way out; fall back to the system presentation so
    /// the screen still closes if it is ever pushed or sheeted normally.
    private func close() {
        if let onClose { onClose() } else { dismiss() }
    }

    private func submit() {
        focus = nil
        Task { await model.submit() }
    }
}

/// Inline "free / taken" line under the email field.
struct FieldVerdictRow: View {
    let verdict: AuthExtraAPI.FieldVerdict?
    let checking: Bool

    var body: some View {
        if checking || (verdict.map { $0.state != "idle" } ?? false) {
            HStack(spacing: 6) {
                if checking {
                    ProgressView().controlSize(.mini)
                    Text(t("auth.checking", "Проверяем…"))
                        .foregroundStyle(AuthPalette.warm)
                } else if let verdict {
                    Image(systemName: verdict.isFree ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                        .font(.system(size: 12))
                    Text(verdict.message)
                }
                Spacer(minLength: 0)
            }
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(checking ? AuthPalette.warm : ((verdict?.isFree ?? false) ? .green : .red))
            .padding(.top, -8)
        }
    }
}

@MainActor
final class RegisterModel: ObservableObject {
    @Published var email = "" { didSet { if email != oldValue { scheduleAvailabilityCheck() } } }
    @Published var password1 = ""
    @Published var password2 = ""
    @Published var captchaAnswer = ""
    @Published var showPassword = false
    @Published var agreed = false

    @Published var captcha: AuthExtraAPI.Captcha?
    @Published var busy = false
    @Published var error: String?
    /// Set on success: the account is created and a verification email was
    /// sent. The View shows "check your email" and routes back to login (the
    /// backend requires email verification before sign-in).
    @Published var verificationSent = false

    @Published var emailVerdict: AuthExtraAPI.FieldVerdict?
    @Published var checkingEmail = false

    private var availabilityTask: Task<Void, Never>?

    var identityIsFree: Bool { emailVerdict?.isTaken != true }

    /// Debounced live check that the address is still free.
    func scheduleAvailabilityCheck() {
        availabilityTask?.cancel()
        let mail = email.trimmingCharacters(in: .whitespaces)
        guard !mail.isEmpty else {
            emailVerdict = nil
            checkingEmail = false
            return
        }
        checkingEmail = true

        availabilityTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 400_000_000)
            if Task.isCancelled { return }
            let result = try? await AuthExtraAPI.checkAvailability(email: mail)
            guard let self, !Task.isCancelled else { return }
            await MainActor.run {
                self.checkingEmail = false
                // No verdict on a network failure — the server decides on submit.
                self.emailVerdict = result?.email
            }
        }
    }

    func loadCaptcha() async {
        do {
            let next = try await AuthExtraAPI.getCaptcha()
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { captcha = next }
        }
        catch { /* keep the form usable; user can retry refresh */ }
    }

    func submit() async {
        guard let captcha else { return }
        error = nil
        let trimmedEmail = email.trimmingCharacters(in: .whitespaces).lowercased()
        guard !trimmedEmail.isEmpty, !password1.isEmpty else {
            error = t("auth.needEmailPassword", "Нужны email и пароль."); return
        }
        guard password1 == password2 else { error = t("auth.passwordsDontMatch", "Пароли не совпадают"); return }
        guard PasswordRules.isValid(password1) else {
            error = t("auth.passwordTooWeak", "Пароль слишком простой — выполните все условия под полем.")
            return
        }
        guard agreed else { error = t("auth.confirmCommunityRules", "Подтвердите согласие с правилами сообщества."); return }

        busy = true
        defer { busy = false }
        do {
            let res = try await AuthExtraAPI.register(.init(
                email: trimmedEmail,
                password1: password1,
                password2: password2,
                captchaChallenge: captcha.challenge,
                captchaAnswer: captchaAnswer.trimmingCharacters(in: .whitespaces)
            ))
            _ = res
            verificationSent = true
        } catch {
            self.error = zjErrorMessage(error)
            // A bad captcha answer is the common failure — refresh it.
            await loadCaptcha()
            captchaAnswer = ""
        }
    }
}
