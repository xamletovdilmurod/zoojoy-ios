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

    // MARK: Availability

    /// `GET /auth/check/` → per-field `{state: ok|error|idle, message, suggestions}`.
    struct FieldVerdict: Decodable {
        let state: String
        let message: String
        let suggestions: [String]?

        var isFree: Bool { state == "ok" }
        var isTaken: Bool { state == "error" }
    }

    struct Availability: Decodable {
        let email: FieldVerdict?
        let username: FieldVerdict?
    }

    /// Live availability check. Signup only asks about the email — the public
    /// @handle is derived from it server-side — so `username` is left for the
    /// surfaces where a handle is still typed by hand.
    static func checkAvailability(email: String? = nil, username: String? = nil) async throws -> Availability {
        var items: [URLQueryItem] = []
        if let email, !email.isEmpty { items.append(URLQueryItem(name: "email", value: email)) }
        if let username, !username.isEmpty { items.append(URLQueryItem(name: "username", value: username)) }
        var components = URLComponents()
        components.queryItems = items
        let query = components.percentEncodedQuery ?? ""
        return try await api.request("auth/check/" + (query.isEmpty ? "" : "?" + query), authed: false)
    }

    // MARK: Register

    /// Signup body: an address and a password, nothing else. `username` and
    /// `full_name` are deliberately NOT sent — the server generates the public
    /// @handle from the email local part, and the name is collected later by
    /// the profile-completion nudge.
    struct RegisterPayload: Encodable {
        let email: String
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

    // MARK: Apple

    /// `POST /auth/apple/exchange/` → { access, refresh, user }. `identityToken`
    /// is the JWT from ASAuthorizationAppleIDCredential; `fullName` is only
    /// provided by Apple on the very first sign-in (empty after that).
    static func appleExchange(identityToken: String, fullName: String) async throws -> AuthTokenResponse {
        struct Body: Encodable { let identityToken: String; let fullName: String }
        return try await api.request("auth/apple/exchange/", method: .post,
                                     body: Body(identityToken: identityToken, fullName: fullName),
                                     authed: false)
    }

    // MARK: Telegram

    struct TelegramStart: Decodable {
        let token: String
        let botUsername: String
        let deepLink: String
        let pollInterval: Int?
        let expiresIn: Int?
    }

    /// `POST /auth/telegram/start/` → { token, deep_link, … }. `kind` is
    /// "signup" or "login" — it only changes the bot's copy; both link one
    /// Telegram id to one account.
    static func telegramStart(kind: String) async throws -> TelegramStart {
        struct Body: Encodable { let kind: String }
        return try await api.request("auth/telegram/start/", method: .post, body: Body(kind: kind), authed: false)
    }

    /// `POST /auth/telegram/exchange/` — poll with the session `token`, or pass
    /// the bot link's `exchange` token. `status == "ok"` carries the JWT pair;
    /// any other status means "keep polling".
    struct TelegramExchange: Decodable {
        let status: String
        let created: Bool?
        let access: String?
        let refresh: String?
        let user: User?
    }

    static func telegramExchange(token: String? = nil, exchange: String? = nil) async throws -> TelegramExchange {
        struct Body: Encodable { let token: String?; let exchange: String? }
        return try await api.request("auth/telegram/exchange/", method: .post,
                                     body: Body(token: token, exchange: exchange), authed: false)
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
