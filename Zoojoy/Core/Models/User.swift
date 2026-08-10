import Foundation

/// The authenticated user as returned by /users/me/ and embedded in the
/// login response. Decoding is deliberately bulletproof: a single field
/// arriving in an unexpected type (or missing) must NEVER fail the whole
/// login — the live API carries many extra fields and occasionally a
/// different type than the local code suggests, and a thrown decode here
/// surfaces to the user as "не удалось обработать ответ сервера".
struct User: Decodable, Identifiable, Equatable {
    let id: Int
    var username: String?
    var email: String?
    var displayName: String?
    var fullName: String?
    var avatarUrl: String?
    var phone: String?
    var isStaff: Bool?
    var isModerator: Bool?
    var isPremium: Bool?
    /// How much of the profile is filled in, as computed by `/users/me/`.
    /// Absent from the login payload and from servers older than the field,
    /// hence optional — callers treat nil as "not known yet", never as 0%.
    var profileCompletion: ProfileCompletion?

    var name: String { displayName ?? fullName ?? username ?? "Профиль" }
    /// Staff who are NOT moderators are work admins (full Work-mini-app access).
    var isWorkAdmin: Bool { isStaff == true && isModerator != true }

    init(
        id: Int,
        username: String? = nil,
        email: String? = nil,
        displayName: String? = nil,
        fullName: String? = nil,
        avatarUrl: String? = nil,
        phone: String? = nil,
        isStaff: Bool? = nil,
        isModerator: Bool? = nil,
        isPremium: Bool? = nil,
        profileCompletion: ProfileCompletion? = nil
    ) {
        self.id = id
        self.username = username
        self.email = email
        self.displayName = displayName
        self.fullName = fullName
        self.avatarUrl = avatarUrl
        self.phone = phone
        self.isStaff = isStaff
        self.isModerator = isModerator
        self.isPremium = isPremium
        self.profileCompletion = profileCompletion
    }

    private enum CodingKeys: String, CodingKey {
        // The decoder runs .convertFromSnakeCase, so JSON keys arrive as
        // camelCase already (is_staff -> isStaff, display_name -> displayName).
        case id, username, email, displayName, fullName, avatarUrl, phone, isStaff, isModerator, isPremium
        case isPremiumActive
        case profileCompletion
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // id: tolerate Int or numeric String; never fatal.
        if let i = try? c.decode(Int.self, forKey: .id) {
            id = i
        } else if let s = try? c.decode(String.self, forKey: .id), let i = Int(s) {
            id = i
        } else {
            id = 0
        }
        username    = User.str(c, .username)
        email       = User.str(c, .email)
        displayName = User.str(c, .displayName)
        fullName    = User.str(c, .fullName)
        avatarUrl   = User.str(c, .avatarUrl)
        phone       = User.str(c, .phone)
        isStaff     = (try? c.decodeIfPresent(Bool.self, forKey: .isStaff)) ?? nil
        isModerator = (try? c.decodeIfPresent(Bool.self, forKey: .isModerator)) ?? nil
        // The backend exposes premium as `is_premium_active`; accept either.
        isPremium   = ((try? c.decodeIfPresent(Bool.self, forKey: .isPremium)) ?? nil)
                   ?? ((try? c.decodeIfPresent(Bool.self, forKey: .isPremiumActive)) ?? nil)
        // Only /users/me/ carries this; a login payload or an older server
        // simply leaves it nil.
        profileCompletion = (try? c.decodeIfPresent(ProfileCompletion.self, forKey: .profileCompletion)) ?? nil
    }

    /// Decode a string field tolerantly — accepts String, or coerces a
    /// number, and yields nil for null/missing/any other shape.
    private static func str(_ c: KeyedDecodingContainer<CodingKeys>, _ key: CodingKeys) -> String? {
        if let s = try? c.decodeIfPresent(String.self, forKey: key) { return s }
        if let i = try? c.decodeIfPresent(Int.self, forKey: key) { return String(i) }
        if let d = try? c.decodeIfPresent(Double.self, forKey: key) { return String(d) }
        return nil
    }
}

/// `POST /auth/login/2fa/` returns one of these two shapes.
enum LoginResult: Decodable {
    case success(access: String, refresh: String, user: User)
    case needs2FA(pendingToken: String)

    private enum CodingKeys: String, CodingKey {
        case access, refresh, user, requires2fa, pendingToken
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let pending = try? c.decodeIfPresent(String.self, forKey: .pendingToken) {
            self = .needs2FA(pendingToken: pending)
            return
        }
        let access = try c.decode(String.self, forKey: .access)
        let refresh = try c.decode(String.self, forKey: .refresh)
        // User decoding is bulletproof, so this only fails if `user` is
        // entirely absent — in which case we still have valid tokens.
        let user = (try? c.decode(User.self, forKey: .user)) ?? User(id: 0)
        self = .success(access: access, refresh: refresh, user: user)
    }
}
