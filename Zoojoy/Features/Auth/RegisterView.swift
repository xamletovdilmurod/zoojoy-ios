import SwiftUI

/// Account creation with arithmetic captcha — ports
/// `app/(auth)/register.tsx`. On success the backend returns
/// {access, refresh, user}; we hand it straight to `AuthStore` so the
/// new user lands inside the app. Apple Guideline 1.2 requires the
/// explicit terms toggle before any UGC access, so submit stays
/// disabled until the captcha is solved AND the box is checked.
struct RegisterView: View {
    @EnvironmentObject private var auth: AuthStore
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model = RegisterModel()
    @FocusState private var focus: Field?
    @State private var appeared = false

    private enum Field { case email, username, fullName, password1, password2, captcha }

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

                        field(t("auth.username", "Имя пользователя"), icon: "at", focusedField: .username) {
                            TextField(t("auth.usernamePlaceholder", "username"), text: $model.username)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .focused($focus, equals: .username)
                        }
                        .authAppear(appeared, index: 3)

                        FieldVerdictRow(verdict: model.usernameVerdict, checking: model.checkingUsername)
                        usernameSuggestions

                        field(t("auth.fullName", "Полное имя"), icon: "person", focusedField: .fullName) {
                            TextField(t("auth.fullNamePlaceholder", "Имя Фамилия"), text: $model.fullName)
                                .focused($focus, equals: .fullName)
                        }
                        .authAppear(appeared, index: 4)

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
                        .authAppear(appeared, index: 5)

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
                        .authAppear(appeared, index: 6)
                    }

                    captchaCard.authAppear(appeared, index: 7)
                    termsToggle.authAppear(appeared, index: 8)

                    if let error = model.error {
                        Text(error)
                            .font(.footnote)
                            .foregroundStyle(.red)
                            .multilineTextAlignment(.center)
                    }

                    AuthPrimaryButton(
                        title: t("auth.register", "Зарегистрироваться"),
                        busy: model.busy,
                        disabled: model.captcha == nil || !model.agreed
                                  || !PasswordRules.isValid(model.password1)
                                  || !model.identityIsFree,
                        action: submit
                    )
                    .authAppear(appeared, index: 9)

                    divider.authAppear(appeared, index: 10)

                    AuthGoogleButton(label: "Sign up with Google", disabled: !model.agreed) {
                        showGoogle = true
                    }
                    .authAppear(appeared, index: 11)

                    AuthTelegramButton(label: t("auth.telegram.signUp", "Регистрация через Telegram"),
                                       disabled: !model.agreed) {
                        showTelegram = true
                    }
                    .authAppear(appeared, index: 11)
                    if !model.agreed {
                        Text(t("auth.acceptTermsForGoogle", "Сначала примите условия выше, чтобы войти через Google."))
                            .font(.system(size: 11))
                            .foregroundStyle(AuthPalette.warm)
                            .multilineTextAlignment(.center)
                    }

                    HStack(spacing: 4) {
                        Text(t("auth.haveAccount", "Уже есть аккаунт?")).foregroundStyle(AuthPalette.warm)
                        Button(t("auth.signInArrow", "Войти →")) { dismiss() }
                            .font(.system(size: 14, weight: .black))
                            .foregroundStyle(AuthPalette.coral)
                    }
                    .font(.system(size: 14))
                    .padding(.top, 8)
                    .padding(.bottom, 24)
                    .authAppear(appeared, index: 12)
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
            withAnimation { appeared = true }
        }
        .task { await model.loadCaptcha() }
        .alert(t("auth.checkEmailTitle", "Подтвердите email"),
               isPresented: $model.verificationSent) {
            Button(t("common.ok", "OK")) { dismiss() }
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

    @ViewBuilder
    private var usernameSuggestions: some View {
        if let picks = model.usernameVerdict?.suggestions, !picks.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 7) {
                    ForEach(picks, id: \.self) { pick in
                        Button {
                            model.username = pick
                            model.scheduleAvailabilityCheck(immediate: true)
                        } label: {
                            Text(pick)
                                .font(.system(size: 12, weight: .bold))
                                .padding(.horizontal, 11).padding(.vertical, 6)
                                .overlay(Capsule().strokeBorder(Color.secondary.opacity(0.35), lineWidth: 1.4))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 2)
            }
        }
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
            Text(t("auth.joinCommunity", "Присоединяйся к сообществу Zoojoy"))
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

    private func submit() {
        focus = nil
        Task { await model.submit() }
    }
}

/// Inline "free / taken" line under the email and username fields.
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
    @Published var username = "" { didSet { if username != oldValue { scheduleAvailabilityCheck() } } }
    @Published var fullName = ""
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
    @Published var usernameVerdict: AuthExtraAPI.FieldVerdict?
    @Published var checkingEmail = false
    @Published var checkingUsername = false

    private var availabilityTask: Task<Void, Never>?

    var identityIsFree: Bool {
        emailVerdict?.isTaken != true && usernameVerdict?.isTaken != true
    }

    /// Debounced live check; `immediate` skips the wait after a suggestion tap.
    func scheduleAvailabilityCheck(immediate: Bool = false) {
        availabilityTask?.cancel()
        let mail = email.trimmingCharacters(in: .whitespaces)
        let nick = username.trimmingCharacters(in: .whitespaces)
        if mail.isEmpty { emailVerdict = nil; checkingEmail = false }
        if nick.isEmpty { usernameVerdict = nil; checkingUsername = false }
        guard !mail.isEmpty || !nick.isEmpty else { return }
        checkingEmail = !mail.isEmpty
        checkingUsername = !nick.isEmpty

        availabilityTask = Task { [weak self] in
            if !immediate {
                try? await Task.sleep(nanoseconds: 400_000_000)
                if Task.isCancelled { return }
            }
            let result = try? await AuthExtraAPI.checkAvailability(
                email: mail.isEmpty ? nil : mail,
                username: nick.isEmpty ? nil : nick
            )
            guard let self, !Task.isCancelled else { return }
            await MainActor.run {
                self.checkingEmail = false
                self.checkingUsername = false
                // No verdict on a network failure — the server decides on submit.
                self.emailVerdict = mail.isEmpty ? nil : result?.email
                self.usernameVerdict = nick.isEmpty ? nil : result?.username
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
        guard !trimmedEmail.isEmpty, !username.trimmingCharacters(in: .whitespaces).isEmpty,
              !fullName.trimmingCharacters(in: .whitespaces).isEmpty, !password1.isEmpty else {
            error = t("auth.fillAllFields", "Заполните все поля"); return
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
                username: username.trimmingCharacters(in: .whitespaces),
                fullName: fullName.trimmingCharacters(in: .whitespaces),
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
