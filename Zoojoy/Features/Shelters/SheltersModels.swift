import Foundation

/// Public shelter card + detail. Mirrors the RN `Shelter` interface in
/// `lib/api/shelters.ts`. The global decoder applies `.convertFromSnakeCase`,
/// so the camelCase `CodingKeys` line up with the snake_case payload. A
/// hand-written `init(from:)` decodes every field defensively — only
/// `id`/`slug` are required, and the decimal coordinate/rating fields
/// accept a number OR a numeric string (DRF emits `DecimalField` as a
/// JSON string), so a leaner or odd payload never blanks a row.
struct Shelter: Codable, Identifiable, Equatable, Hashable {
    let id: Int
    let slug: String
    var name: String = ""
    var nameEn: String = ""
    var nameUz: String = ""
    var city: String = ""
    var address: String = ""
    var description: String = ""
    var descriptionEn: String = ""
    var descriptionUz: String = ""
    var servicesRu: [String] = []
    var servicesEn: [String] = []
    var servicesUz: [String] = []
    var rating: Double? = nil
    var phone: String = ""
    var telegramUrl: String = ""
    var instagramUrl: String = ""
    var facebook: String = ""
    var website: String = ""
    var logoUrl: String? = nil
    var coverImageUrl: String? = nil
    var animalsCount: Int = 0
    var isVerified: Bool = false
    /// Geo coords for the shelters map. nil when the address hasn't been
    /// geocoded yet — those rows are skipped on the map.
    var latitude: Double? = nil
    var longitude: Double? = nil
    /// Top 12 active animals — surfaced on the Posts grid. Present only on
    /// detail responses.
    var recentAnimals: [ShelterAnimal]? = nil
    /// Top 12 unexpired stories tied to this shelter's animals.
    var recentStories: [ShelterStory]? = nil
    var storiesCount: Int? = nil
    /// Username of the shelter's owner/admin — used by the "Написать
    /// приюту" pill to open a direct DM. May be absent.
    var adminUsername: String? = nil

    var logoURL: URL? { logoUrl.flatMap(URL.init(string:)) }
    var coverURL: URL? { coverImageUrl.flatMap(URL.init(string:)) }
    var initial: String { String(name.prefix(1)).uppercased() }

    /// True when the shelter has a usable map coordinate.
    var hasCoordinate: Bool { latitude != nil && longitude != nil }

    func hash(into hasher: inout Hasher) { hasher.combine(id) }

    private enum CodingKeys: String, CodingKey {
        case id, slug, name, nameEn, nameUz, city, address
        case description, descriptionEn, descriptionUz
        case servicesRu, servicesEn, servicesUz
        case rating, phone, telegramUrl, instagramUrl, facebook, website
        case logoUrl, coverImageUrl, animalsCount, isVerified
        case latitude, longitude
        case recentAnimals, recentStories, storiesCount, adminUsername
    }

    /// Defensive, field-by-field decode. Only `id`/`slug` are required.
    /// `rating`, `latitude`, `longitude` are Django `DecimalField`s that
    /// DRF serializes as JSON STRINGS ("0.0", "41.387348") by default —
    /// a plain `Double?` decode throws a type mismatch on them, which
    /// (because the list decoder drops any row that throws) blanks the
    /// whole shelters screen. `softDouble` accepts a number OR a numeric
    /// string so every real row survives.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        slug = try c.decode(String.self, forKey: .slug)

        func str(_ k: CodingKeys) -> String { (try? c.decode(String.self, forKey: k)) ?? "" }
        func strList(_ k: CodingKeys) -> [String] { (try? c.decode([String].self, forKey: k)) ?? [] }

        name = str(.name)
        nameEn = str(.nameEn)
        nameUz = str(.nameUz)
        city = str(.city)
        address = str(.address)
        description = str(.description)
        descriptionEn = str(.descriptionEn)
        descriptionUz = str(.descriptionUz)
        servicesRu = strList(.servicesRu)
        servicesEn = strList(.servicesEn)
        servicesUz = strList(.servicesUz)
        rating = Shelter.softDouble(c, .rating)
        phone = str(.phone)
        telegramUrl = str(.telegramUrl)
        instagramUrl = str(.instagramUrl)
        facebook = str(.facebook)
        website = str(.website)
        logoUrl = try? c.decodeIfPresent(String.self, forKey: .logoUrl)
        coverImageUrl = try? c.decodeIfPresent(String.self, forKey: .coverImageUrl)
        animalsCount = (try? c.decode(Int.self, forKey: .animalsCount)) ?? 0
        isVerified = (try? c.decode(Bool.self, forKey: .isVerified)) ?? false
        latitude = Shelter.softDouble(c, .latitude)
        longitude = Shelter.softDouble(c, .longitude)
        recentAnimals = try? c.decodeIfPresent([ShelterAnimal].self, forKey: .recentAnimals)
        recentStories = try? c.decodeIfPresent([ShelterStory].self, forKey: .recentStories)
        storiesCount = try? c.decodeIfPresent(Int.self, forKey: .storiesCount)
        adminUsername = try? c.decodeIfPresent(String.self, forKey: .adminUsername)
    }

    /// A `Double?` that tolerates a JSON number, a numeric string, or null.
    private static func softDouble(_ c: KeyedDecodingContainer<CodingKeys>, _ k: CodingKeys) -> Double? {
        if let d = try? c.decode(Double.self, forKey: k) { return d }
        if let s = try? c.decode(String.self, forKey: k) { return Double(s) }
        return nil
    }
}

/// A single active animal as embedded on the shelter detail's
/// `recent_animals` array. Mirrors RN `ShelterAnimal`.
struct ShelterAnimal: Codable, Identifiable, Equatable {
    let id: Int
    let slug: String
    var title: String = ""
    var species: String = ""
    var primaryImageUrl: String? = nil

    var imageURL: URL? { primaryImageUrl.flatMap(URL.init(string:)) }
}

enum ShelterStoryKind: String, Codable {
    case update, adoption, memory, help
    init(from decoder: Decoder) throws {
        let raw = (try? decoder.singleValueContainer().decode(String.self)) ?? ""
        self = ShelterStoryKind(rawValue: raw) ?? .update
    }
}

/// A story tile as embedded on the shelter detail's `recent_stories`
/// array. Mirrors RN `ShelterStory`.
struct ShelterStory: Codable, Identifiable, Equatable {
    let id: Int
    var author: Author = .init()
    var kind: ShelterStoryKind = .update
    var imageUrl: String? = nil
    var videoUrl: String? = nil
    var caption: String = ""
    var animal: AnimalRef? = nil
    var viewsCount: Int = 0
    var secondsLeft: Int = 0
    var createdAt: Date? = nil
    var expiresAt: Date? = nil

    struct Author: Codable, Equatable {
        var id: Int = 0
        var username: String = ""
        var displayName: String = ""
        var avatarUrl: String? = nil
        var name: String { displayName.isEmpty ? username : displayName }
    }

    struct AnimalRef: Codable, Equatable {
        let id: Int
        var slug: String = ""
        var title: String = ""
    }

    /// Image preview, falling back to the video poster URL.
    var previewURL: URL? { (imageUrl ?? videoUrl).flatMap(URL.init(string:)) }
    var isVideo: Bool { videoUrl != nil && imageUrl == nil }
}

// MARK: - Shelter dashboard

/// `GET /shelter/me/dashboard/` payload. Mirrors RN `ShelterDashboard`.
struct ShelterDashboard: Codable, Equatable {
    var shelter: Profile = .init(id: 0)
    var stats: Stats = .init()
    var recentAnimals: [DashboardAnimal] = []
    /// Optional 30-day analytics block. The backend may omit it.
    var analytics: Analytics? = nil

    struct Profile: Codable, Equatable {
        let id: Int
        var slug: String = ""
        var name: String = ""
        var city: String = ""
        var isVerified: Bool = false
        var logoUrl: String = ""
        var coverUrl: String = ""
        var description: String = ""
        var phone: String = ""
        var telegram: String = ""
        var instagram: String = ""
        var website: String = ""
        var address: String = ""

        var logoURL: URL? { logoUrl.isEmpty ? nil : URL(string: logoUrl) }
        var coverURL: URL? { coverUrl.isEmpty ? nil : URL(string: coverUrl) }
    }

    struct Stats: Codable, Equatable {
        var activeAnimals: Int = 0
        var totalAnimals: Int = 0
        var chatsCount: Int = 0
    }

    struct DashboardAnimal: Codable, Identifiable, Equatable {
        let id: Int
        let slug: String
        var title: String = ""
        var status: String = ""
        var species: String = ""
        var primaryImageUrl: String = ""
        var imageURL: URL? { primaryImageUrl.isEmpty ? nil : URL(string: primaryImageUrl) }
    }

    struct Analytics: Codable, Equatable {
        var views30d: Int = 0
        var adoptionRequests30d: Int = 0
        var approved30d: Int = 0
        var activeListings: Int = 0
        var stories30d: Int = 0
        var chatsOpen: Int = 0
    }
}

// MARK: - Shelter team (members)

enum ShelterMemberRole: String, Codable {
    case manager, volunteer
    init(from decoder: Decoder) throws {
        let raw = (try? decoder.singleValueContainer().decode(String.self)) ?? ""
        self = ShelterMemberRole(rawValue: raw) ?? .volunteer
    }
    var label: String {
        switch self {
        case .manager: return "Менеджер"
        case .volunteer: return "Волонтёр"
        }
    }
}

/// A shelter team member. Mirrors RN `ShelterMember`.
struct ShelterMember: Codable, Identifiable, Equatable {
    let id: Int
    var userId: Int = 0
    var username: String = ""
    var displayName: String = ""
    var avatarUrl: String = ""
    var role: ShelterMemberRole = .volunteer
    var canPostStories: Bool = false
    var canManageAnimals: Bool = false
    var canManageChats: Bool = false
    var createdAt: Date? = nil

    var avatarURL: URL? { avatarUrl.isEmpty ? nil : URL(string: avatarUrl) }
    var name: String { displayName.isEmpty ? username : displayName }
}

// MARK: - Donations

enum DonationStatus: String, Codable {
    case pending, received, refunded, cancelled, other
    init(from decoder: Decoder) throws {
        let raw = (try? decoder.singleValueContainer().decode(String.self)) ?? ""
        self = DonationStatus(rawValue: raw) ?? .other
    }
}

/// A single donation row. Mirrors RN `ShelterDonation`. `amount` arrives
/// as a DRF decimal string.
struct Donation: Codable, Identifiable, Equatable {
    let id: Int
    var shelter: Int = 0
    var amount: String = "0"
    var currency: String = "UZS"
    var message: String = ""
    var isAnonymous: Bool = false
    var status: DonationStatus = .pending
    var externalRef: String = ""
    var createdAt: Date? = nil
    var donorId: Int? = nil
    var donorDisplayName: String? = nil
    var donorNamePublic: String = ""

    var amountValue: Double { Double(amount) ?? 0 }

    /// Donor label respecting anonymity — staff still sees the real
    /// identity in `donorDisplayName`, but anonymous donors display
    /// "Аноним" per the RN screen.
    var donorLabel: String {
        if isAnonymous { return "Аноним" }
        if let n = donorDisplayName, !n.isEmpty { return n }
        if !donorNamePublic.isEmpty { return donorNamePublic }
        return "Гость"
    }
}

/// `GET /shelter/me/donations/` payload. Mirrors RN `ShelterDonationsResponse`.
struct ShelterDonationsResponse: Codable, Equatable {
    var shelter: ShelterRef = .init()
    var donations: [Donation] = []

    struct ShelterRef: Codable, Equatable {
        var id: Int = 0
        var slug: String = ""
        var name: String = ""
        var donationGoalUzs: Int = 0
    }
}

// MARK: - Donation tiers

/// A preset donation amount surfaced as a "tip-jar" button. The RN
/// screen offers a free-form amount field; these mirror the same
/// pre-fill amounts wired into the QR url.
struct DonationTier: Identifiable, Equatable {
    let amount: Int
    var id: Int { amount }
    var label: String { "\(rubFormat(Double(amount))) сум" }

    static let presets: [DonationTier] = [
        .init(amount: 20_000),
        .init(amount: 50_000),
        .init(amount: 100_000),
        .init(amount: 250_000),
    ]
}

// MARK: - Shelter adoption requests (staff queue)

enum ShelterRequestStatus: String, Codable {
    case pending, approved, declined, signed, revoked, cancelled
    case underReview = "under_review"
    case infoRequired = "info_required"

    init(from decoder: Decoder) throws {
        let raw = (try? decoder.singleValueContainer().decode(String.self)) ?? ""
        self = ShelterRequestStatus(rawValue: raw) ?? .pending
    }

    /// Short label for the row pill (STATUS_LABEL in RN).
    var label: String {
        switch self {
        case .pending: return "Новая"
        case .underReview: return "На рассмотрении"
        case .infoRequired: return "Нужна инфо"
        case .approved: return "Одобрена"
        case .declined: return "Отклонена"
        case .signed: return "Завершена"
        case .revoked: return "Отозвана"
        case .cancelled: return "Отменена"
        }
    }
}

enum ShelterDocumentStatus: String, Codable {
    case pending, approved, rejected
    init(from decoder: Decoder) throws {
        let raw = (try? decoder.singleValueContainer().decode(String.self)) ?? ""
        self = ShelterDocumentStatus(rawValue: raw) ?? .pending
    }
    var label: String {
        switch self {
        case .pending: return "На рассмотрении"
        case .approved: return "Одобрен"
        case .rejected: return "Отклонён"
        }
    }
}

struct ShelterRequestDocument: Codable, Identifiable, Equatable {
    let id: Int
    var documentType: String = ""
    var documentTypeDisplay: String? = nil
    var file: String = ""
    var status: ShelterDocumentStatus = .pending
    var reviewerNote: String = ""
    var createdAt: Date? = nil

    var typeLabel: String {
        (documentTypeDisplay?.isEmpty == false ? documentTypeDisplay! : documentType)
    }
}

struct ShelterRequestParty: Codable, Identifiable, Equatable {
    let id: Int
    var username: String = ""
    var displayName: String = ""
    var avatarUrl: String? = nil
    var verifiedTier: String? = nil
    var dateJoined: Date? = nil
    var pawsBalance: Int? = nil

    var avatarURL: URL? { avatarUrl.flatMap(URL.init(string:)) }
    var name: String { displayName.isEmpty ? username : displayName }
}

struct ShelterRequestAnimal: Codable, Equatable {
    let id: Int
    var slug: String = ""
    var title: String = ""
    var species: String = ""
    var primaryImageUrl: String? = nil
    var imageURL: URL? { primaryImageUrl.flatMap(URL.init(string:)) }

    var speciesLabel: String {
        switch species {
        case "cat": return "Кошка"
        case "dog": return "Собака"
        default: return "Питомец"
        }
    }
}

/// A row in the shelter adoption-request triage queue. Mirrors the RN
/// `AdoptionRequest` superset used by the shelter queue, decoded
/// tolerantly so consumer-side fields it doesn't need don't break it.
struct ShelterRequest: Codable, Identifiable, Equatable {
    let id: Int
    var animal: ShelterRequestAnimal = .init(id: 0)
    var requester: ShelterRequestParty = .init(id: 0)
    var status: ShelterRequestStatus = .pending
    var introMessage: String = ""
    var ownerReplyNote: String = ""
    var createdAt: Date? = nil
    var ownerRepliedAt: Date? = nil
    var signedAt: Date? = nil
    var revokedAt: Date? = nil
    var updatedAt: Date? = nil
    var lastActionAt: Date? = nil
    var priority: Int? = nil
    var assignedTo: ShelterRequestParty? = nil
    var documents: [ShelterRequestDocument]? = nil

    /// Most-recent action timestamp, mirroring RN `lastActionAt()`.
    var sortDate: Date {
        lastActionAt ?? updatedAt ?? signedAt ?? revokedAt
            ?? ownerRepliedAt ?? createdAt ?? .distantPast
    }

    var isPriority: Bool { (priority ?? 0) > 0 }
}

// MARK: - Curator requests

enum CuratorReason: String, Codable {
    case difficultCase = "difficult_case"
    case postAdoption = "post_adoption"
    case dispute
    case other
    init(from decoder: Decoder) throws {
        let raw = (try? decoder.singleValueContainer().decode(String.self)) ?? ""
        self = CuratorReason(rawValue: raw) ?? .other
    }
    var label: String {
        switch self {
        case .difficultCase: return "Сложный случай"
        case .postAdoption: return "После усыновления"
        case .dispute: return "Спорная ситуация"
        case .other: return "Другое"
        }
    }
}

enum CuratorStatus: String, Codable {
    case open, assigned, resolved, closed
    init(from decoder: Decoder) throws {
        let raw = (try? decoder.singleValueContainer().decode(String.self)) ?? ""
        self = CuratorStatus(rawValue: raw) ?? .open
    }
    var label: String {
        switch self {
        case .open: return "Открыто"
        case .assigned: return "Назначено"
        case .resolved: return "Решено"
        case .closed: return "Закрыто"
        }
    }
}

struct CuratorParty: Codable, Identifiable, Equatable {
    let id: Int
    var username: String = ""
    var displayName: String = ""
    var avatarUrl: String? = nil
    var verifiedTier: String? = nil

    var avatarURL: URL? { avatarUrl.flatMap(URL.init(string:)) }
    var name: String { displayName.isEmpty ? username : displayName }
}

struct CuratorShelterSummary: Codable, Equatable {
    let id: Int
    var slug: String? = nil
    var name: String = ""
}

struct CuratorAnimalSummary: Codable, Equatable {
    let id: Int
    var slug: String = ""
    var title: String = ""
    var species: String = ""
    var primaryImageUrl: String? = nil
    var imageURL: URL? { primaryImageUrl.flatMap(URL.init(string:)) }
}

/// A curator request. Mirrors RN `CuratorRequest`. `animal` is a slug
/// (DRF SlugRelatedField), the resolved detail lives in `animalDetail`.
struct CuratorRequest: Codable, Identifiable, Equatable {
    let id: Int
    var requester: CuratorParty = .init(id: 0)
    var shelter: Int? = nil
    var shelterDetail: CuratorShelterSummary? = nil
    var animal: String? = nil
    var animalDetail: CuratorAnimalSummary? = nil
    var reason: CuratorReason = .other
    var reasonLabel: String = ""
    var description: String = ""
    var status: CuratorStatus = .open
    var statusLabel: String = ""
    var assignedTo: CuratorParty? = nil
    var resolutionNote: String = ""
    var createdAt: Date? = nil
    var resolvedAt: Date? = nil
}

// MARK: - Conversation rows (shelter inbox)

/// A conversation row in the shelter staff inbox. The backend serializes
/// each with the same ConversationSerializer the personal chat list uses;
/// this captures just the fields the shelter screens render. Decoded
/// tolerantly so unmodeled fields are ignored.
struct ShelterConversation: Codable, Identifiable, Equatable {
    let id: Int
    var isGroup: Bool = false
    var title: String? = nil
    var avatarUrl: String? = nil
    var unreadCount: Int = 0
    var updatedAt: Date? = nil
    var otherUser: OtherUser? = nil
    var lastMessage: LastMessage? = nil
    var animal: AnimalRef? = nil

    struct OtherUser: Codable, Equatable {
        var id: Int = 0
        var username: String = ""
        var displayName: String = ""
        var avatarUrl: String? = nil
        var avatarURL: URL? { avatarUrl.flatMap(URL.init(string:)) }
    }

    struct LastMessage: Codable, Equatable {
        var text: String = ""
        var isDeleted: Bool = false
        var createdAt: Date? = nil
    }

    struct AnimalRef: Codable, Equatable {
        var id: Int = 0
        var slug: String = ""
        var title: String = ""
    }

    var name: String {
        if isGroup { return title?.isEmpty == false ? title! : "Групповой чат" }
        let n = otherUser?.displayName ?? ""
        return n.isEmpty ? "Без имени" : n
    }

    var avatarURL: URL? {
        if isGroup { return avatarUrl.flatMap(URL.init(string:)) }
        return otherUser?.avatarURL
    }

    var stamp: Date? { lastMessage?.createdAt ?? updatedAt }
}
