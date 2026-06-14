import Foundation

/// Models for the Profile / Settings / Paws / Premium / Saved domain.
/// Decoded with the global `.convertFromSnakeCase` strategy, so every
/// property is camelCase with NO explicit CodingKeys. Enums implement a
/// tolerant `init(from:)` so an unknown server value never breaks the
/// whole payload. Dates decode to `Date` via the shared decoder.
///
/// The shared `User` (Core/Models/User.swift) is the lean login/me shape
/// the rest of the app reuses. `MeDetail` here is the FULL `/users/me/`
/// payload the Profile screens need (bio, city, premium, paws, 2FA, …),
/// mirroring the RN `User` interface in `lib/stores/authStore.ts`.

// MARK: - /users/me/ (full profile)

struct MeDetail: Codable, Identifiable, Equatable {
    let id: Int
    var email: String? = nil
    var username: String? = nil
    var fullName: String? = nil
    var displayName: String? = nil
    var avatarUrl: String? = nil
    var isStaff: Bool? = nil
    var isSuperuser: Bool? = nil
    var city: String? = nil
    var bio: String? = nil
    var phone: String? = nil
    var isVerified: Bool? = nil
    var has2fa: Bool? = nil
    var role: String? = nil
    var referralCode: String? = nil
    var backupEmail: String? = nil

    var premiumUntil: Date? = nil
    var isPremiumActive: Bool? = nil
    var verifiedTier: String? = nil

    var emojiStatus: String? = nil
    var emojiStatusIcon: EmojiStatusIcon? = nil

    var profileBackgroundColor: String? = nil
    var profileBackgroundText: String? = nil

    var dmPrivacy: String? = nil
    var profileRing: String? = nil

    var pawsBalance: Int? = nil
    var pawsTier: PawsTier? = nil

    var referralsCount: Int? = nil
    var listingsCount: Int? = nil

    /// Display name with the same fallback chain the shared `User` uses.
    var name: String { displayName ?? fullName ?? username ?? "Профиль" }

    var avatarURL: URL? { avatarUrl.flatMap(URL.init(string:)) }

    var initials: String {
        let source = (displayName ?? email ?? "?").trimmingCharacters(in: .whitespaces)
        let parts = source.split(separator: " ").prefix(2)
        let letters = parts.compactMap { $0.first }.map { String($0).uppercased() }
        return letters.isEmpty ? "?" : letters.joined()
    }
}

// MARK: - Emoji status icon

struct EmojiStatusIcon: Codable, Identifiable, Equatable {
    let id: Int
    let slug: String
    let name: String
    let url: String

    var imageURL: URL? { URL(string: url) }
}

// MARK: - Paws (gamification)

enum PawsTier: String, Codable, CaseIterable {
    case newcomer, bronze, silver, gold, platinum

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = PawsTier(rawValue: raw) ?? .newcomer
    }

    var label: String {
        switch self {
        case .newcomer: return "Новичок"
        case .bronze:   return "Бронза"
        case .silver:   return "Серебро"
        case .gold:     return "Золото"
        case .platinum: return "Платина"
        }
    }
}

struct PawsAward: Codable, Identifiable, Equatable {
    let id: Int
    let delta: Int
    let reason: String
    let reasonLabel: String
    let note: String
    let createdAt: Date
}

struct PawsMe: Codable, Equatable {
    let balance: Int
    let lifetimeEarned: Int
    let tier: PawsTier
    let recent: [PawsAward]
}

/// `GET /paws/me/history/` page shape — note this is the bespoke
/// `{ page, page_size, total, results }` wrapper, NOT DRF `Paginated`.
struct PawsHistory: Codable, Equatable {
    let page: Int
    let pageSize: Int
    let total: Int
    let results: [PawsAward]
}

// MARK: - Tier badges

enum TierKey: String, Codable {
    case verified, premium, developer, ceo

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = TierKey(rawValue: raw) ?? .verified
    }
}

struct TierBadge: Codable, Equatable {
    let tier: TierKey
    let url: String
    let version: Int
    let labelRu: String
    let labelUz: String
}

// MARK: - Devices (active sessions)

struct Device: Codable, Identifiable, Equatable {
    let id: Int
    var source: String = "mobile"        // "web" | "mobile"
    var deviceLabel: String = ""
    var ipAddress: String? = nil
    var firstSeen: Date? = nil
    var lastSeen: Date? = nil
    var durationSeconds: Int = 0
    var requestCount: Int = 0
    var isCurrent: Bool = false
    var isPrimary: Bool = false
}

// MARK: - Blocked users

struct BlockedUser: Codable, Identifiable, Equatable {
    let id: Int
    var username: String = ""
    var email: String? = nil
    var avatarUrl: String? = nil
    var blockedAt: Date? = nil
}

// MARK: - Premium request

enum PremiumRequestStatus: String, Codable {
    case pending, approved, rejected

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = PremiumRequestStatus(rawValue: raw) ?? .pending
    }
}

struct PremiumRequest: Codable, Equatable {
    var status: PremiumRequestStatus? = nil
    var id: Int? = nil
    var reason: String? = nil
    var decisionNote: String? = nil
    var createdAt: Date? = nil
    var reviewedAt: Date? = nil
}

// MARK: - Support chat

struct SupportMessage: Codable, Identifiable, Equatable {
    let id: Int
    var text: String? = nil
    var image: String? = nil
    var isFromStaff: Bool = false
    var createdAt: Date? = nil
    var sender: Sender? = nil

    struct Sender: Codable, Equatable {
        let id: Int
    }

    var imageURL: URL? { image.flatMap(URL.init(string:)) }
}
