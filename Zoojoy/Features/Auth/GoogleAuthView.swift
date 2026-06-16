import SwiftUI
import UIKit
import AuthenticationServices

/// Google sign-in — ports `app/google-auth.tsx` plus the in-app auth
/// session that the RN `GoogleSignInButton` opened.
///
/// Flow:
///   1. Open /auth/google/start/ in an `ASWebAuthenticationSession`
///      with callback scheme `zoojoy`. The backend redirects to
///      `zoojoy://google-auth?…` carrying one of:
///        • exchange=<one-time>     → redeem for a JWT pair
///        • verify_token=…&email=…  → existing account, prompt for the
///                                     6-digit code we mailed, then 2FA
///        • error=…                 → render the failure
///   2. The callback URL is parsed and routed to the matching state.
///
/// On success (exchange / verified code) we hand {access, refresh, user}
/// to `AuthStore.completeSignIn`.
struct GoogleAuthView: View {
    @EnvironmentObject private var auth: AuthStore
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model = GoogleAuthModel()

    /// When non-nil, the view is being driven by a cold-start deep link
    /// instead of by tapping the in-app button. The params seed the
    /// initial state and the web session is skipped.
    var initialExchange: String? = nil
    var initialVerifyToken: String? = nil
    var initialEmail: String? = nil
    var initialError: String? = nil

    @State private var webController = WebAuthController()

    var body: some View {
        ZStack {
            AuthPalette.cream.ignoresSafeArea()
            content
        }
        .navigationBarBackButtonHidden(true)
        .onChange(of: model.signedIn) { _, done in
            if let r = done { auth.completeSignIn(access: r.access, refresh: r.refresh, user: r.user) }
        }
        .task {
            model.seed(exchange: initialExchange, verifyToken: initialVerifyToken,
                       email: initialEmail, error: initialError)
            await startIfNeeded()
        }
    }

    @ViewBuilder
    private var content: some View {
        switch model.mode {
        case .idle:
            VStack(spacing: 16) {
                ProgressView().controlSize(.large).tint(AuthPalette.coral)
                Text(t("auth.google.signingIn", "Вход через Google…")).font(.system(size: 15, weight: .bold))
            }
        case .code:
            codeEntry
        case .twofa:
            twoFactorEntry
        case .error:
            AuthResultCard(
                success: false,
                title: t("auth.google.signInFailed", "Не удалось войти"),
                message: model.errorMessage ?? t("common.somethingWentWrong", "Что-то пошло не так."),
                ctaTitle: t("auth.signInAnotherWay", "Войти другим способом"),
                action: { dismiss() }
            )
        }
    }

    private var codeEntry: some View {
        VStack(spacing: 0) {
            AuthBouncingCat(size: 96).padding(.bottom, 8)
            Text(t("auth.code.title", "Введите код из письма"))
                .font(.system(size: 22, weight: .black))
            (Text(t("auth.code.sentTo", "Мы отправили 6-значный код на\n"))
                + Text(model.email ?? t("auth.code.yourEmail", "ваш email")).bold().foregroundColor(.primary))
                .font(.system(size: 14))
                .foregroundStyle(AuthPalette.warm)
                .multilineTextAlignment(.center)
                .padding(.top, 8).padding(.bottom, 24)

            TextField("••••••", text: $model.code)
                .keyboardType(.numberPad)
                .multilineTextAlignment(.center)
                .font(.system(size: 28, weight: .heavy))
                .tracking(10)
                .padding(.vertical, 14)
                .background(Color(.secondarySystemBackground))
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(AuthPalette.coral.opacity(0.3), lineWidth: 1))
                .onChange(of: model.code) { _, v in
                    let cleaned = String(v.filter(\.isNumber).prefix(6))
                    if cleaned != v { model.code = cleaned }
                    if cleaned.count == 6 { Task { await model.submitCode() } }
                }
                .padding(.bottom, 16)

            AuthPrimaryButton(
                title: t("common.confirm", "Подтвердить"), icon: nil,
                busy: model.busy, disabled: model.code.count < 6,
                action: { Task { await model.submitCode() } }
            )
            if let err = model.inlineError {
                Text(err).font(.footnote).foregroundStyle(.red).padding(.top, 12)
            }
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: 400)
    }

    private var twoFactorEntry: some View {
        VStack(spacing: 0) {
            AuthBouncingCat(size: 96).padding(.bottom, 8)
            Text(t("auth.cloudPassword", "Облачный пароль"))
                .font(.system(size: 22, weight: .black))
            Text(t("auth.twofa.prompt", "Введите 2FA пароль, который вы задали в настройках Zoojoy."))
                .font(.system(size: 14)).foregroundStyle(AuthPalette.warm)
                .multilineTextAlignment(.center)
                .padding(.top, 8).padding(.bottom, 24)

            SecureField("••••", text: $model.cloud)
                .multilineTextAlignment(.center)
                .font(.system(size: 22, weight: .bold))
                .tracking(6)
                .padding(.vertical, 14)
                .background(Color(.secondarySystemBackground))
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(AuthPalette.coral.opacity(0.3), lineWidth: 1))
                .padding(.bottom, 16)

            AuthPrimaryButton(
                title: t("auth.signIn", "Войти"), icon: nil,
                busy: model.busy, disabled: model.cloud.isEmpty,
                action: { Task { await model.submit2FA() } }
            )
            if let err = model.inlineError {
                Text(err).font(.footnote).foregroundStyle(.red).padding(.top, 12)
            }
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: 400)
    }

    /// Kicks off the web auth session only when the view was opened by
    /// the in-app button (no deep-link params were supplied).
    @MainActor
    private func startIfNeeded() async {
        guard initialExchange == nil, initialVerifyToken == nil, initialError == nil else { return }
        let startURL = APIClient.baseURL.appendingPathComponent("auth/google/start/")
        do {
            let callback = try await webController.start(url: startURL, scheme: "zoojoy")
            model.handleCallback(url: callback)
            await model.runExchangeIfNeeded()
        } catch {
            // Cancel/dismiss → silently close, like the RN button.
            if (error as? WebAuthController.AuthError) == .cancelled {
                dismiss()
            } else {
                model.fail(t("auth.google.openFailed", "Не удалось открыть Google. Попробуй ещё раз."))
            }
        }
    }
}

/// `ASWebAuthenticationSession` wrapper exposing an async `start`.
/// The session must be retained for its lifetime and needs a presenting
/// anchor, both handled here.
@MainActor
final class WebAuthController: NSObject, ASWebAuthenticationPresentationContextProviding {
    enum AuthError: Error, Equatable { case cancelled, failed }

    private var session: ASWebAuthenticationSession?

    func start(url: URL, scheme: String) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            let session = ASWebAuthenticationSession(url: url, callbackURLScheme: scheme) { callback, error in
                if let callback {
                    continuation.resume(returning: callback)
                } else if let error = error as? ASWebAuthenticationSessionError,
                          error.code == .canceledLogin {
                    continuation.resume(throwing: AuthError.cancelled)
                } else {
                    continuation.resume(throwing: AuthError.failed)
                }
            }
            session.presentationContextProvider = self
            session.prefersEphemeralWebBrowserSession = true
            self.session = session
            session.start()
        }
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        let scene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
        return scene?.keyWindow ?? ASPresentationAnchor()
    }
}

@MainActor
final class GoogleAuthModel: ObservableObject {
    enum Mode { case idle, code, twofa, error }

    @Published var mode: Mode = .idle
    @Published var errorMessage: String?
    @Published var inlineError: String?
    @Published var busy = false
    @Published var code = ""
    @Published var cloud = ""
    @Published var email: String?
    @Published var signedIn: AuthTokenResponse?

    private var exchange: String?
    private var verifyToken: String?
    private var pendingToken: String?

    func seed(exchange: String?, verifyToken: String?, email: String?, error: String?) {
        if let error { errorMessage = humanError(error); mode = .error; return }
        self.exchange = exchange
        self.verifyToken = verifyToken
        self.email = email
        if verifyToken != nil { mode = .code }
        else if exchange != nil { mode = .idle }  // runExchangeIfNeeded drives it
    }

    /// Parses a `zoojoy://google-auth?…` callback into the model state.
    func handleCallback(url: URL) {
        let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let items = comps?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }

        if let err = value("error") { errorMessage = humanError(err); mode = .error; return }
        if let vt = value("verify_token") {
            verifyToken = vt
            email = value("email")
            mode = .code
            return
        }
        if let ex = value("exchange") {
            exchange = ex
            mode = .idle
            return
        }
        errorMessage = t("auth.google.noAuthData", "Нет данных для авторизации")
        mode = .error
    }

    /// Redeems a one-time exchange code for the JWT pair when present.
    func runExchangeIfNeeded() async {
        guard let exchange, mode == .idle else { return }
        do {
            let res = try await AuthExtraAPI.googleExchange(exchange)
            signedIn = res
        } catch {
            errorMessage = zjErrorMessage(error)
            mode = .error
        }
    }

    func submitCode() async {
        guard let verifyToken, code.count >= 6, !busy else { return }
        inlineError = nil
        busy = true
        defer { busy = false }
        do {
            let result = try await AuthExtraAPI.googleVerifyCode(verifyToken: verifyToken, code: code)
            switch result {
            case let .needs2FA(token):
                pendingToken = token
                mode = .twofa
            case let .success(access, refresh, user):
                signedIn = AuthTokenResponse(access: access, refresh: refresh, user: user)
            }
        } catch {
            inlineError = zjErrorMessage(error)
        }
    }

    func submit2FA() async {
        guard let pendingToken, !cloud.isEmpty, !busy else { return }
        inlineError = nil
        busy = true
        defer { busy = false }
        do {
            let res = try await AuthExtraAPI.verify2FA(pendingToken: pendingToken, cloudPassword: cloud)
            signedIn = res
        } catch {
            inlineError = zjErrorMessage(error)
        }
    }

    func fail(_ message: String) {
        errorMessage = message
        mode = .error
    }

    private func humanError(_ code: String) -> String {
        switch code {
        case "missing_code":       return t("auth.google.err.missingCode", "Не получилось получить код от Google.")
        case "bad_state":          return t("auth.google.err.badState", "Сессия истекла. Попробуйте ещё раз.")
        case "token_not_json", "no_id_token", "verify_failed":
            return t("auth.google.err.verifyFailed", "Не удалось подтвердить ответ Google.")
        case "no_verified_email":  return t("auth.google.err.noVerifiedEmail", "Google не вернул подтверждённый email.")
        case "email_send_failed":  return t("auth.google.err.emailSendFailed", "Не удалось отправить письмо с кодом. Попробуйте позже.")
        case "server_error":       return t("auth.google.err.serverError", "Серверная ошибка. Попробуйте ещё раз.")
        default:                   return code
        }
    }
}
