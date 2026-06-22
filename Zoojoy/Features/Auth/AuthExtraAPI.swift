import Foundation

/// Public auth endpoints not already covered by `AuthStore`'s login /
/// 2fa flow. Mirrors `lib/api/auth.ts`: captcha, register, forgot,
/// resend, verify-email, Google exchange / verify-code, password reset.
///
/// All of these are unauthenticated entry points, so every call goes
/// through `APIClient.request(..., authed: false)`. Snake-case request
/// bodies are produced by the shared encoder's `.convertToSnakeCase`;
/// responses decode via `.convertFromSnakeCase`, so Swift props stay
/// camelCase with no CodingKeys.
enum AuthExtraAPI {
    private static let api = APIClient.shared

    // MARK: Captcha

    /// `GET /auth/captcha/` → { question, challenge }.
    struct Captcha: Decodable {
        let question: String
        let challenge: String
    }

    static func getCaptcha() async throws -> Captcha {
        try await api.request("auth/captcha/", authed: false)
    }

    // MARK: Register

    struct RegisterPayload: Encodable {
        let email: String
        let username: String
        let fullName: String
        let password1: String
        let password2: String
        let captchaChallenge: String
        let captchaAnswer: String
    }

    struct RegisterResponse: Decodable { let detail: String? }

    /// `POST /auth/register/mobile/`. The backend CREATES the account
    /// (inactive), sends a verification email, and returns 201
    /// `{detail: "Письмо для подтверждения отправлено…"}` — NOT tokens. The
    /// user verifies via the emailed link, then signs in. (Decoding this as
    /// `{access,refresh,user}` was the "Не удалось обработать ответ сервера"
    /// bug: the account was made but the client couldn't parse the response.)
    @discardableResult
    static func register(_ payload: RegisterPayload) async throws -> RegisterResponse {
        try await api.request("auth/register/mobile/", method: .post, body: payload, authed: false)
    }

    // MARK: Forgot / resend

    /// `POST /auth/password/forgot/`. No useful body — success is just 2xx.
    static func forgotPassword(email: String) async throws {
        struct Body: Encodable { let email: String }
        try await api.requestData("auth/password/forgot/", method: .post, body: Body(email: email), authed: false)
    }

    /// `POST /auth/resend-verification/`.
    static func resendVerification(email: String) async throws {
        struct Body: Encodable { let email: String }
        try await api.requestData("auth/resend-verification/", method: .post, body: Body(email: email), authed: false)
    }

    // MARK: Email verification

    /// `POST /auth/verify-email/` → { access, refresh, user }.
    static func verifyEmail(uidb64: String, token: String) async throws -> AuthTokenResponse {
        struct Body: Encodable { let uidb64: String; let token: String }
        return try await api.request("auth/verify-email/", method: .post, body: Body(uidb64: uidb64, token: token), authed: false)
    }

    // MARK: Google

    /// `POST /auth/google/exchange/` → { access, refresh, user }.
    static func googleExchange(_ exchange: String) async throws -> AuthTokenResponse {
        struct Body: Encodable { let exchange: String }
        return try await api.request("auth/google/exchange/", method: .post, body: Body(exchange: exchange), authed: false)
    }

    /// `POST /auth/google/verify-code/`. Returns tokens, or — when the
    /// account also has a cloud password — a 2FA `pending_token`.
    static func googleVerifyCode(verifyToken: String, code: String) async throws -> LoginResult {
        struct Body: Encodable { let verifyToken: String; let code: String }
        return try await api.request("auth/google/verify-code/", method: .post, body: Body(verifyToken: verifyToken, code: code), authed: false)
    }

    /// `POST /auth/2fa/verify/` → { access, refresh, user }. Reused by
    /// the add-account and Google-code flows that own their own state.
    static func verify2FA(pendingToken: String, cloudPassword: String) async throws -> AuthTokenResponse {
        struct Body: Encodable { let pendingToken: String; let cloudPassword: String }
        return try await api.request("auth/2fa/verify/", method: .post, body: Body(pendingToken: pendingToken, cloudPassword: cloudPassword), authed: false)
    }

    /// `POST /auth/login/2fa/`. Reused by add-account (first step).
    static func login(email: String, password: String) async throws -> LoginResult {
        struct Body: Encodable { let email: String; let password: String }
        return try await api.request("auth/login/2fa/", method: .post, body: Body(email: email, password: password), authed: false)
    }

    // MARK: Password reset

    /// `POST /auth/password/reset/`. Success is just 2xx.
    static func resetPassword(uidb64: String, token: String, newPassword: String) async throws {
        struct Body: Encodable { let uidb64: String; let token: String; let newPassword: String }
        try await api.requestData("auth/password/reset/", method: .post, body: Body(uidb64: uidb64, token: token, newPassword: newPassword), authed: false)
    }
}

/// The `{access, refresh, user}` triple every token-issuing auth
/// endpoint returns (register, verify-email, Google exchange, 2fa).
/// `Equatable` so views can drive `.onChange(of:)` off the result.
struct AuthTokenResponse: Decodable, Equatable {
    let access: String
    let refresh: String
    let user: User
}
