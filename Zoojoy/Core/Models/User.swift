import Foundation

/// The authenticated user as returned by /users/me/ and embedded in
/// the login response. Most fields are optional so a leaner payload
/// (or a future field rename on the backend) never breaks decoding.
struct User: Codable, Identifiable, Equatable {
    let id: Int
    var username: String? = nil
    var email: String? = nil
    var displayName: String? = nil
    var fullName: String? = nil
    var avatarUrl: String? = nil
    var phone: String? = nil
    var isStaff: Bool? = nil
    var isPremium: Bool? = nil

    var name: String { displayName ?? fullName ?? username ?? "Профиль" }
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
        if let pending = try c.decodeIfPresent(String.self, forKey: .pendingToken),
           (try? c.decodeIfPresent(Bool.self, forKey: .requires2fa)) == true {
            self = .needs2FA(pendingToken: pending)
            return
        }
        let access = try c.decode(String.self, forKey: .access)
        let refresh = try c.decode(String.self, forKey: .refresh)
        let user = try c.decode(User.self, forKey: .user)
        self = .success(access: access, refresh: refresh, user: user)
    }
}
