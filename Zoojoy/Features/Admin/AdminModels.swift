import Foundation

/// Models for the staff Admin panel. Ports the RN `lib/api/admin.ts`,
/// `support.ts`, `reports.ts`, `stickers.ts` (management half) and
/// `emojis.ts` type shapes one-for-one.
///
/// Every type decodes through the global `.convertFromSnakeCase`
/// strategy on `APIClient.decoder`, so properties stay camelCase with
/// NO snake_case `CodingKeys`. Enums decode tolerantly so a new server
/// value never breaks the whole payload. Dates land as `Date`.
///
/// Naming: the Chat domain already owns `Sticker`, `StickerThumb`,
/// `StickerPackPreview`, `StickerPackDetail`. To avoid a redefinition,
/// the management-side sticker types here are prefixed `Admin*`.

// MARK: - Small shared people refs

/// A lightweight user reference embedded in admin rows
/// (`{id, username, display_name, avatar_url}`). Fields are optional so
/// the leaner shapes (reports' `responded_by` is just `{id, display_name}`)
/// reuse the same struct.
struct AdminUserRef: Codable, Equatable, Hashable, Identifiable {
    let id: Int
    var username: String? = nil
    var displayName: String? = nil
    var avatarUrl: String? = nil
    var email: String? = nil
    var isStaff: Bool? = nil

    var name: String { displayName ?? username ?? "Пользователь" }
    var initial: String { String(name.first ?? "?").uppercased() }
    var avatarURL: URL? { avatarUrl.flatMap(URL.init(string:)) }
}

// MARK: - Dashboard stats

/// `GET /admin/stats/`.
struct AdminStats: Codable, Equatable {
    var pendingReports: Int = 0
    var spamConvos: Int = 0
    var bannedUsers: Int = 0
    var totalReports: Int = 0
}

// MARK: - Reports (moderation queue)

enum AdminReportStatus: String, Codable, CaseIterable {
    case pending, reviewed, actionTaken = "action_taken", dismissed

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = AdminReportStatus(rawValue: raw) ?? .pending
    }

    var label: String {
        switch self {
        case .pending: return "Ожидает"
        case .reviewed: return "Проверено"
        case .actionTaken: return "Бан"
        case .dismissed: return "Отклонено"
        }
    }
}

/// `GET /admin/reports/` row.
struct AdminReport: Codable, Equatable, Identifiable {
    let id: Int
    var reporter: AdminUserRef
    var contentType: Int? = nil
    var objectId: Int? = nil
    var reason: String = ""
    var description: String = ""
    var status: AdminReportStatus = .pending
    var adminResponse: String = ""
    var respondedBy: AdminUserRef? = nil
    var createdAt: Date? = nil
    var updatedAt: Date? = nil
}

/// The actions the admin can take on a report. `ban_*` carries an
/// hour count; the rest are terminal verdicts.
enum AdminReportAction: String {
    case dismiss, review
    case ban1 = "ban_1", ban6 = "ban_6", ban24 = "ban_24"
    case ban72 = "ban_72", ban168 = "ban_168", ban720 = "ban_720"

    var isBan: Bool { rawValue.hasPrefix("ban_") }
}

// MARK: - Users management

/// `GET /admin/users/` row.
struct AdminUser: Codable, Equatable, Identifiable {
    let id: Int
    var email: String = ""
    var username: String = ""
    var displayName: String = ""
    var avatarUrl: String? = nil
    var city: String? = nil
    var isStaff: Bool = false
    var isSuperuser: Bool = false
    var bannedUntil: Date? = nil
    var emailVerified: Bool = false
    var dateJoined: Date? = nil

    var avatarURL: URL? { avatarUrl.flatMap(URL.init(string:)) }
    var initial: String { String((displayName.first ?? username.first) ?? "?").uppercased() }
    var isBanned: Bool {
        guard let until = bannedUntil else { return false }
        return until > Date()
    }
}

/// Role names accepted by `POST /admin/users/<id>/role/`.
enum AdminRole: String, CaseIterable {
    case user, moderator, admin

    var short: String {
        switch self {
        case .user: return "Юзер"
        case .moderator: return "Модер"
        case .admin: return "Админ"
        }
    }
}

// MARK: - Chat monitor

/// `GET /admin/chat/` row. `lastMessage` is the full rich message shape
/// (text + every media kind) so the monitor can preview media inline.
struct AdminConvo: Decodable, Equatable, Identifiable {
    let id: Int
    var participants: [AdminUserRef] = []
    var lastMessage: AdminConvoMessage? = nil
    var messageCount: Int = 0
    var isSpam: Bool = false
    var createdAt: Date? = nil
    var updatedAt: Date? = nil
}

/// The rich last-message preview shape returned in the chat monitor.
/// Mirrors the RN `LastMessagePreview` fields.
struct AdminConvoMessage: Decodable, Equatable {
    var id: Int? = nil
    var sender: AdminUserRef? = nil
    var text: String? = nil
    var imageUploadUrl: String? = nil
    var imageUrl: String? = nil
    var attachmentUrl: String? = nil
    var attachmentName: String? = nil
    var voiceUrl: String? = nil
    var voiceDuration: Int? = nil
    var circleVideoUrl: String? = nil
    var sticker: AdminConvoSticker? = nil
    var locationLat: Double? = nil
    var locationLon: Double? = nil
    var locationLabel: String? = nil
    var locationLiveUntil: Date? = nil
    /// adoption_agreement / adoption_request arrive as either a bool or
    /// an object depending on the serializer — decoded to a presence flag.
    var hasAdoptionAgreement: Bool = false
    var hasAdoptionRequest: Bool = false
    var createdAt: Date? = nil

    struct AdminConvoSticker: Codable, Equatable {
        var url: String? = nil
        var altEmoji: String? = nil
    }

    var imageThumbURL: URL? { (imageUploadUrl ?? imageUrl).flatMap(URL.init(string:)) }
    var stickerURL: URL? { sticker?.url.flatMap(URL.init(string:)) }

    private enum CodingKeys: String, CodingKey {
        case id, sender, text
        case imageUploadUrl, imageUrl, attachmentUrl, attachmentName
        case voiceUrl, voiceDuration, circleVideoUrl, sticker
        case locationLat, locationLon, locationLabel, locationLiveUntil
        case adoptionAgreement, adoptionRequest, createdAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(Int.self, forKey: .id)
        sender = try c.decodeIfPresent(AdminUserRef.self, forKey: .sender)
        text = try c.decodeIfPresent(String.self, forKey: .text)
        imageUploadUrl = try c.decodeIfPresent(String.self, forKey: .imageUploadUrl)
        imageUrl = try c.decodeIfPresent(String.self, forKey: .imageUrl)
        attachmentUrl = try c.decodeIfPresent(String.self, forKey: .attachmentUrl)
        attachmentName = try c.decodeIfPresent(String.self, forKey: .attachmentName)
        voiceUrl = try c.decodeIfPresent(String.self, forKey: .voiceUrl)
        voiceDuration = try c.decodeIfPresent(Int.self, forKey: .voiceDuration)
        circleVideoUrl = try c.decodeIfPresent(String.self, forKey: .circleVideoUrl)
        sticker = try c.decodeIfPresent(AdminConvoSticker.self, forKey: .sticker)
        locationLat = try c.decodeIfPresent(Double.self, forKey: .locationLat)
        locationLon = try c.decodeIfPresent(Double.self, forKey: .locationLon)
        locationLabel = try c.decodeIfPresent(String.self, forKey: .locationLabel)
        locationLiveUntil = try c.decodeIfPresent(Date.self, forKey: .locationLiveUntil)
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt)
        hasAdoptionAgreement = Self.presence(c, .adoptionAgreement)
        hasAdoptionRequest = Self.presence(c, .adoptionRequest)
    }

    /// True when the key is present and non-null — whether it decodes as
    /// a bool `true`, or any object/dictionary.
    private static func presence(_ c: KeyedDecodingContainer<CodingKeys>, _ key: CodingKeys) -> Bool {
        if let b = try? c.decodeIfPresent(Bool.self, forKey: key) { return b }
        if (try? c.decodeNil(forKey: key)) == false, c.contains(key) { return true }
        return false
    }
}

// MARK: - Support threads (admin side)

/// `GET /admin/support/threads/` row.
struct AdminSupportThread: Codable, Equatable, Identifiable {
    let id: Int
    var user: AdminUserRef
    var isResolved: Bool = false
    var createdAt: Date? = nil
    var updatedAt: Date? = nil
    var lastMessage: String? = nil
    var unreadCount: Int = 0
}

/// One message inside a support thread.
struct AdminSupportMessage: Codable, Equatable, Identifiable {
    let id: Int
    var sender: AdminUserRef
    var text: String = ""
    var isRead: Bool = false
    var createdAt: Date? = nil
    var deviceLabel: String? = nil
}

/// A device session row attached to a support thread.
struct AdminSupportSession: Codable, Equatable, Identifiable {
    let id: Int
    var deviceLabel: String = ""
    var ipAddress: String = ""
    var firstSeen: Date? = nil
    var lastSeen: Date? = nil
    var durationSeconds: Int = 0
}

/// `GET /admin/support/threads/<id>/` detail bundle.
struct AdminSupportThreadDetail: Codable, Equatable {
    struct ThreadMeta: Codable, Equatable {
        let id: Int
        var user: AdminUserRef
        var isResolved: Bool = false
        var createdAt: Date? = nil
        var updatedAt: Date? = nil
    }
    var thread: ThreadMeta
    var messages: [AdminSupportMessage] = []
    var sessions: [AdminSupportSession] = []
}

// MARK: - Broadcast

/// `POST /admin/broadcast/` response.
struct BroadcastResult: Codable, Equatable {
    var sentTo: Int = 0
    var inboxRows: Int = 0
}

// MARK: - Premium requests (admin view)

enum AdminPremiumStatus: String, Codable, CaseIterable {
    case pending, approved, rejected

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = AdminPremiumStatus(rawValue: raw) ?? .pending
    }

    var chipLabel: String {
        switch self {
        case .pending: return "Ожидают"
        case .approved: return "Одобрены"
        case .rejected: return "Отклонены"
        }
    }
    var badge: String {
        switch self {
        case .pending: return "ОЖИДАЕТ"
        case .approved: return "ОДОБРЕНО"
        case .rejected: return "ОТКЛОНЕНО"
        }
    }
}

/// `GET /admin/premium-requests/` row.
struct AdminPremiumRequest: Codable, Equatable, Identifiable {
    let id: Int
    var user: AdminUserRef
    var reason: String = ""
    var status: AdminPremiumStatus = .pending
    var decisionNote: String = ""
    var createdAt: Date? = nil
    var reviewedAt: Date? = nil
}

// MARK: - Site settings

/// The SiteSettings singleton, editable per-section in the settings
/// screen. All-optional so a backend field add/remove never breaks
/// decoding; the form falls back to "" on nil.
struct SiteSettings: Codable, Equatable {
    var telegramUrl: String? = nil
    var instagramUrl: String? = nil
    var facebookUrl: String? = nil
    var whatsappUrl: String? = nil
    var youtubeUrl: String? = nil
    var tiktokUrl: String? = nil
    var contactEmail: String? = nil
    var contactPhone: String? = nil
    var bannerEnabled: Bool? = nil
    var bannerTextRu: String? = nil
    var bannerTextEn: String? = nil
    var bannerTextUz: String? = nil
    var heroTitleRu: String? = nil
    var heroTitleEn: String? = nil
    var heroTitleUz: String? = nil
    var heroDescRu: String? = nil
    var heroDescEn: String? = nil
    var heroDescUz: String? = nil
    var footerTaglineRu: String? = nil
    var footerTaglineEn: String? = nil
    var footerTaglineUz: String? = nil
    var adoptionRulesVersion: String? = nil
    var adoptionRulesRu: String? = nil
    var adoptionRulesEn: String? = nil
    var adoptionRulesUz: String? = nil
    var mobileLatestVersion: String? = nil
    var mobileMinVersion: String? = nil
    var mobileChangelogRu: String? = nil
    var mobileChangelogEn: String? = nil
    var mobileChangelogUz: String? = nil
    var mobileStoreUrlIos: String? = nil
    var mobileStoreUrlAndroid: String? = nil
}

// MARK: - Content flags (AI / heuristic)

/// `GET /admin/content-flags/` row.
struct ContentFlag: Codable, Equatable, Identifiable {
    let id: Int
    var user: AdminUserRef
    var matchedRule: String = ""
    var matchedRuleLabel: String = ""
    var matchedTerm: String = ""
    var attemptedTitle: String = ""
    var attemptedText: String = ""
    var attemptedImageUrl: String? = nil
    var wasBlocked: Bool = false
    var reviewed: Bool = false
    var createdAt: Date? = nil

    var attemptedImageURL: URL? { attemptedImageUrl.flatMap(URL.init(string:)) }
}

/// Moderator verdict on a content flag — feeds the moderation training
/// loop (`ModerationFeedback.Verdict` on the backend). The "Блок верный"
/// / "Не блокировать" buttons map to these.
enum FlagVerdict: String {
    case confirmBlock = "confirm_block"
    case falsePositive = "false_positive"

    var label: String {
        switch self {
        case .confirmBlock: return "Блок верный"
        case .falsePositive: return "Не блокировать"
        }
    }
}

// MARK: - Sticker management (admin)

/// One sticker thumbnail in a managed pack. Named `AdminStickerThumb`
/// to avoid clashing with Chat's `StickerThumb`.
struct AdminStickerThumb: Codable, Equatable, Identifiable {
    let id: Int
    var url: String = ""
    var altEmoji: String? = nil

    var imageURL: URL? { URL(string: url) }
}

/// A managed sticker pack preview (`GET /stickers/packs/`).
struct AdminStickerPack: Codable, Equatable, Identifiable {
    let id: Int
    var title: String = ""
    var slug: String = ""
    var coverEmoji: String? = nil
    var isOfficial: Bool? = nil
    var stickersCount: Int? = nil
    var thumbs: [AdminStickerThumb] = []

    var coverURL: URL? { thumbs.first?.imageURL }
}

/// Full managed pack detail (`GET /stickers/packs/<slug>/`).
struct AdminStickerPackDetail: Codable, Equatable, Identifiable {
    let id: Int
    var title: String = ""
    var slug: String = ""
    var isOfficial: Bool? = nil
    var stickers: [AdminStickerThumb] = []
}

// MARK: - Animated emojis (moderator-uploaded)

/// `GET /emojis/` row — a moderator-uploaded animated emoji.
struct AdminEmoji: Codable, Equatable, Identifiable {
    var emoji: String = ""
    var url: String = ""

    var id: String { emoji }
    var imageURL: URL? { URL(string: url) }
}
