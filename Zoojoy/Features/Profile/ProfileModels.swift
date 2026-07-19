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
    var isModerator: Bool? = nil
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
    var requestsCount: Int? = nil

    /// Display name with the same fallback chain the shared `User` uses.
    var name: String { displayName ?? fullName ?? username ?? "Профиль" }

    /// Effective premium access. Staff and superusers already receive every
    /// premium capability server-side (profile decorations via the is_staff
    /// bypass, the top reaction cap, …), so they count as premium for every UI
    /// gate — otherwise they see the "Откройте Premium" acquisition card while
    /// already owning the perks.
    var hasPremiumFeatures: Bool {
        isPremiumActive == true || isStaff == true || isSuperuser == true
    }

    var avatarURL: URL? { avatarUrl.flatMap(URL.init(string:)) }

    var initials: String {
        let source = (displayName ?? email ?? "?").trimmingCharacters(in: .whitespaces)
        let parts = source.split(separator: " ").prefix(2)
        let letters = parts.compactMap { $0.first }.map { String($0).uppercased() }
        return letters.isEmpty ? "?" : letters.joined()
    }

    private enum CodingKeys: String, CodingKey {
        case id, email, username, fullName, displayName, avatarUrl
        case isStaff, isSuperuser, isModerator, city, bio, phone, isVerified, has2fa
        case role, referralCode, backupEmail
        case premiumUntil, isPremiumActive, verifiedTier
        case emojiStatus, emojiStatusIcon
        case profileBackgroundColor, profileBackgroundText
        case dmPrivacy, profileRing
        case pawsBalance, pawsTier
        case referralsCount, listingsCount, requestsCount
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = ProfileDecode.id(c, .id)
        email = (try? c.decodeIfPresent(String.self, forKey: .email)) ?? nil
        username = (try? c.decodeIfPresent(String.self, forKey: .username)) ?? nil
        fullName = (try? c.decodeIfPresent(String.self, forKey: .fullName)) ?? nil
        displayName = (try? c.decodeIfPresent(String.self, forKey: .displayName)) ?? nil
        avatarUrl = (try? c.decodeIfPresent(String.self, forKey: .avatarUrl)) ?? nil
        isStaff = (try? c.decodeIfPresent(Bool.self, forKey: .isStaff)) ?? nil
        isSuperuser = (try? c.decodeIfPresent(Bool.self, forKey: .isSuperuser)) ?? nil
        isModerator = (try? c.decodeIfPresent(Bool.self, forKey: .isModerator)) ?? nil
        city = (try? c.decodeIfPresent(String.self, forKey: .city)) ?? nil
        bio = (try? c.decodeIfPresent(String.self, forKey: .bio)) ?? nil
        phone = (try? c.decodeIfPresent(String.self, forKey: .phone)) ?? nil
        isVerified = (try? c.decodeIfPresent(Bool.self, forKey: .isVerified)) ?? nil
        has2fa = (try? c.decodeIfPresent(Bool.self, forKey: .has2fa)) ?? nil
        role = (try? c.decodeIfPresent(String.self, forKey: .role)) ?? nil
        referralCode = (try? c.decodeIfPresent(String.self, forKey: .referralCode)) ?? nil
        backupEmail = (try? c.decodeIfPresent(String.self, forKey: .backupEmail)) ?? nil
        premiumUntil = (try? c.decodeIfPresent(Date.self, forKey: .premiumUntil)) ?? nil
        isPremiumActive = (try? c.decodeIfPresent(Bool.self, forKey: .isPremiumActive)) ?? nil
        verifiedTier = (try? c.decodeIfPresent(String.self, forKey: .verifiedTier)) ?? nil
        emojiStatus = (try? c.decodeIfPresent(String.self, forKey: .emojiStatus)) ?? nil
        emojiStatusIcon = (try? c.decodeIfPresent(EmojiStatusIcon.self, forKey: .emojiStatusIcon)) ?? nil
        profileBackgroundColor = (try? c.decodeIfPresent(String.self, forKey: .profileBackgroundColor)) ?? nil
        profileBackgroundText = (try? c.decodeIfPresent(String.self, forKey: .profileBackgroundText)) ?? nil
        dmPrivacy = (try? c.decodeIfPresent(String.self, forKey: .dmPrivacy)) ?? nil
        profileRing = (try? c.decodeIfPresent(String.self, forKey: .profileRing)) ?? nil
        pawsBalance = (try? c.decodeIfPresent(Int.self, forKey: .pawsBalance)) ?? nil
        pawsTier = (try? c.decodeIfPresent(PawsTier.self, forKey: .pawsTier)) ?? nil
        referralsCount = (try? c.decodeIfPresent(Int.self, forKey: .referralsCount)) ?? nil
        listingsCount = (try? c.decodeIfPresent(Int.self, forKey: .listingsCount)) ?? nil
        requestsCount = (try? c.decodeIfPresent(Int.self, forKey: .requestsCount)) ?? nil
    }
}

// MARK: - Emoji status icon

struct EmojiStatusIcon: Codable, Identifiable, Equatable {
    let id: Int
    var slug: String = ""
    var name: String = ""
    var url: String = ""

    var imageURL: URL? { URL(string: url) }

    private enum CodingKeys: String, CodingKey { case id, slug, name, url }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = ProfileDecode.id(c, .id)
        slug = (try? c.decode(String.self, forKey: .slug)) ?? ""
        name = (try? c.decode(String.self, forKey: .name)) ?? ""
        url = (try? c.decode(String.self, forKey: .url)) ?? ""
    }
}

/// Tolerant decode helpers shared by the Profile models. Mirrors the
/// bulletproof pattern in `Core/Models/User.swift`.
enum ProfileDecode {
    /// Decode an `id` that may arrive as an Int or numeric String; never
    /// fatal — yields 0 when absent/garbage.
    static func id<K: CodingKey>(_ c: KeyedDecodingContainer<K>, _ key: K) -> Int {
        if let i = try? c.decode(Int.self, forKey: key) { return i }
        if let s = try? c.decode(String.self, forKey: key), let i = Int(s) { return i }
        return 0
    }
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
    var delta: Int = 0
    var reason: String = ""
    var reasonLabel: String = ""
    var note: String = ""
    /// Non-optional so the `pawsRelative` formatter stays simple; falls
    /// back to "now" when the field is missing/unparseable rather than
    /// failing the whole award row.
    var createdAt: Date = Date()

    // The server (paws/api.py _AwardSer) emits the award on the wire as
    // `kind` (the reason enum), `amount` (the signed delta), and
    // `description` (the human reason label) — NOT delta/reason/reasonLabel.
    // Decoding the wrong keys is why history rows showed an empty title and
    // "+0"; map to the real keys here. `note` is admin-only (not serialized).
    private enum CodingKeys: String, CodingKey {
        case id
        case amount
        case kind
        case descriptionLabel = "description"
        case createdAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = ProfileDecode.id(c, .id)
        delta = (try? c.decode(Int.self, forKey: .amount)) ?? 0
        reason = (try? c.decode(String.self, forKey: .kind)) ?? ""
        reasonLabel = (try? c.decode(String.self, forKey: .descriptionLabel)) ?? ""
        note = ""
        createdAt = (try? c.decode(Date.self, forKey: .createdAt)) ?? Date()
    }

    // Custom decode keys mean Encodable can't be synthesised; provide a
    // matching encoder (PawsMe is Codable) that round-trips to the same wire
    // keys. The cache stores raw response bytes, so this isn't on the hot path.
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(delta, forKey: .amount)
        try c.encode(reason, forKey: .kind)
        try c.encode(reasonLabel, forKey: .descriptionLabel)
        try c.encode(createdAt, forKey: .createdAt)
    }
}

struct PawsMe: Codable, Equatable {
    var balance: Int = 0
    var lifetimeEarned: Int = 0
    var tier: PawsTier = .newcomer
    var recent: [PawsAward] = []

    private enum CodingKeys: String, CodingKey {
        case balance, lifetimeEarned, tier, recent
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        balance = (try? c.decode(Int.self, forKey: .balance)) ?? 0
        lifetimeEarned = (try? c.decode(Int.self, forKey: .lifetimeEarned)) ?? 0
        tier = (try? c.decode(PawsTier.self, forKey: .tier)) ?? .newcomer
        recent = (try? c.decode([PawsAward].self, forKey: .recent)) ?? []
    }
}

/// `GET /paws/me/history/` page shape — note this is the bespoke
/// `{ page, page_size, total, results }` wrapper, NOT DRF `Paginated`.
struct PawsHistory: Codable, Equatable {
    var page: Int = 1
    var pageSize: Int = 20
    var total: Int = 0
    var results: [PawsAward] = []

    private enum CodingKeys: String, CodingKey {
        case page, pageSize, total, results
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        page = (try? c.decode(Int.self, forKey: .page)) ?? 1
        pageSize = (try? c.decode(Int.self, forKey: .pageSize)) ?? 20
        total = (try? c.decode(Int.self, forKey: .total)) ?? 0
        results = (try? c.decode([PawsAward].self, forKey: .results)) ?? []
    }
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
    var tier: TierKey = .verified
    var url: String = ""
    var version: Int = 0
    var labelRu: String = ""
    var labelUz: String = ""

    private enum CodingKeys: String, CodingKey {
        case tier, url, version, labelRu, labelUz
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        tier = (try? c.decode(TierKey.self, forKey: .tier)) ?? .verified
        url = (try? c.decode(String.self, forKey: .url)) ?? ""
        version = (try? c.decode(Int.self, forKey: .version)) ?? 0
        labelRu = (try? c.decode(String.self, forKey: .labelRu)) ?? ""
        labelUz = (try? c.decode(String.self, forKey: .labelUz)) ?? ""
    }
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
    var isTrusted: Bool = false
    var canTerminate: Bool = false

    private enum CodingKeys: String, CodingKey {
        case id, source, deviceLabel, ipAddress, firstSeen, lastSeen
        case durationSeconds, requestCount, isCurrent, isPrimary, isTrusted, canTerminate
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = ProfileDecode.id(c, .id)
        source = (try? c.decode(String.self, forKey: .source)) ?? "mobile"
        deviceLabel = (try? c.decode(String.self, forKey: .deviceLabel)) ?? ""
        ipAddress = (try? c.decodeIfPresent(String.self, forKey: .ipAddress)) ?? nil
        firstSeen = (try? c.decodeIfPresent(Date.self, forKey: .firstSeen)) ?? nil
        lastSeen = (try? c.decodeIfPresent(Date.self, forKey: .lastSeen)) ?? nil
        durationSeconds = (try? c.decode(Int.self, forKey: .durationSeconds)) ?? 0
        requestCount = (try? c.decode(Int.self, forKey: .requestCount)) ?? 0
        isCurrent = (try? c.decode(Bool.self, forKey: .isCurrent)) ?? false
        isPrimary = (try? c.decode(Bool.self, forKey: .isPrimary)) ?? false
        isTrusted = (try? c.decode(Bool.self, forKey: .isTrusted)) ?? false
        canTerminate = (try? c.decode(Bool.self, forKey: .canTerminate)) ?? false
    }
}

// MARK: - Blocked users

struct BlockedUser: Codable, Identifiable, Equatable {
    let id: Int
    var username: String = ""
    var email: String? = nil
    var avatarUrl: String? = nil
    var blockedAt: Date? = nil

    private enum CodingKeys: String, CodingKey {
        case id, username, email, avatarUrl, blockedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = ProfileDecode.id(c, .id)
        username = (try? c.decode(String.self, forKey: .username)) ?? ""
        email = (try? c.decodeIfPresent(String.self, forKey: .email)) ?? nil
        avatarUrl = (try? c.decodeIfPresent(String.self, forKey: .avatarUrl)) ?? nil
        blockedAt = (try? c.decodeIfPresent(Date.self, forKey: .blockedAt)) ?? nil
    }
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

    private enum CodingKeys: String, CodingKey {
        case status, id, reason, decisionNote, createdAt, reviewedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        status = (try? c.decodeIfPresent(PremiumRequestStatus.self, forKey: .status)) ?? nil
        id = (try? c.decodeIfPresent(Int.self, forKey: .id)) ?? nil
        reason = (try? c.decodeIfPresent(String.self, forKey: .reason)) ?? nil
        decisionNote = (try? c.decodeIfPresent(String.self, forKey: .decisionNote)) ?? nil
        createdAt = (try? c.decodeIfPresent(Date.self, forKey: .createdAt)) ?? nil
        reviewedAt = (try? c.decodeIfPresent(Date.self, forKey: .reviewedAt)) ?? nil
    }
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

        private enum CodingKeys: String, CodingKey { case id }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = ProfileDecode.id(c, .id)
        }
    }

    var imageURL: URL? { image.flatMap(URL.init(string:)) }

    private enum CodingKeys: String, CodingKey {
        case id, text, image, isFromStaff, createdAt, sender
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = ProfileDecode.id(c, .id)
        text = (try? c.decodeIfPresent(String.self, forKey: .text)) ?? nil
        image = (try? c.decodeIfPresent(String.self, forKey: .image)) ?? nil
        isFromStaff = (try? c.decode(Bool.self, forKey: .isFromStaff)) ?? false
        createdAt = (try? c.decodeIfPresent(Date.self, forKey: .createdAt)) ?? nil
        sender = (try? c.decodeIfPresent(Sender.self, forKey: .sender)) ?? nil
    }
}
