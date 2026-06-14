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

    init(id: Int = 0, username: String? = nil, displayName: String? = nil,
         avatarUrl: String? = nil, email: String? = nil, isStaff: Bool? = nil) {
        self.id = id
        self.username = username
        self.displayName = displayName
        self.avatarUrl = avatarUrl
        self.email = email
        self.isStaff = isStaff
    }

    private enum CodingKeys: String, CodingKey {
        case id, username, displayName, avatarUrl, email, isStaff
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = AdminDecode.id(c, .id)
        username = (try? c.decodeIfPresent(String.self, forKey: .username)) ?? nil
        displayName = (try? c.decodeIfPresent(String.self, forKey: .displayName)) ?? nil
        avatarUrl = (try? c.decodeIfPresent(String.self, forKey: .avatarUrl)) ?? nil
        email = (try? c.decodeIfPresent(String.self, forKey: .email)) ?? nil
        isStaff = (try? c.decodeIfPresent(Bool.self, forKey: .isStaff)) ?? nil
    }
}

/// Tolerant decode helpers shared by the Admin models. Mirrors the
/// bulletproof pattern in `Core/Models/User.swift`.
enum AdminDecode {
    /// Decode an `id` that may arrive as an Int or numeric String; never
    /// fatal — yields 0 when absent/garbage.
    static func id<K: CodingKey>(_ c: KeyedDecodingContainer<K>, _ key: K) -> Int {
        if let i = try? c.decode(Int.self, forKey: key) { return i }
        if let s = try? c.decode(String.self, forKey: key), let i = Int(s) { return i }
        return 0
    }
}

// MARK: - Dashboard stats

/// `GET /admin/stats/`.
struct AdminStats: Codable, Equatable {
    var pendingReports: Int = 0
    var spamConvos: Int = 0
    var bannedUsers: Int = 0
    var totalReports: Int = 0

    init() {}

    private enum CodingKeys: String, CodingKey {
        case pendingReports, spamConvos, bannedUsers, totalReports
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        pendingReports = (try? c.decode(Int.self, forKey: .pendingReports)) ?? 0
        spamConvos = (try? c.decode(Int.self, forKey: .spamConvos)) ?? 0
        bannedUsers = (try? c.decode(Int.self, forKey: .bannedUsers)) ?? 0
        totalReports = (try? c.decode(Int.self, forKey: .totalReports)) ?? 0
    }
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
    var reporter: AdminUserRef = AdminUserRef()
    var contentType: Int? = nil
    var objectId: Int? = nil
    var reason: String = ""
    var description: String = ""
    var status: AdminReportStatus = .pending
    var adminResponse: String = ""
    var respondedBy: AdminUserRef? = nil
    var createdAt: Date? = nil
    var updatedAt: Date? = nil

    private enum CodingKeys: String, CodingKey {
        case id, reporter, contentType, objectId, reason, description
        case status, adminResponse, respondedBy, createdAt, updatedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = AdminDecode.id(c, .id)
        reporter = (try? c.decode(AdminUserRef.self, forKey: .reporter)) ?? AdminUserRef()
        contentType = (try? c.decodeIfPresent(Int.self, forKey: .contentType)) ?? nil
        objectId = (try? c.decodeIfPresent(Int.self, forKey: .objectId)) ?? nil
        reason = (try? c.decode(String.self, forKey: .reason)) ?? ""
        description = (try? c.decode(String.self, forKey: .description)) ?? ""
        status = (try? c.decode(AdminReportStatus.self, forKey: .status)) ?? .pending
        adminResponse = (try? c.decode(String.self, forKey: .adminResponse)) ?? ""
        respondedBy = (try? c.decodeIfPresent(AdminUserRef.self, forKey: .respondedBy)) ?? nil
        createdAt = (try? c.decodeIfPresent(Date.self, forKey: .createdAt)) ?? nil
        updatedAt = (try? c.decodeIfPresent(Date.self, forKey: .updatedAt)) ?? nil
    }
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

    private enum CodingKeys: String, CodingKey {
        case id, email, username, displayName, avatarUrl, city
        case isStaff, isSuperuser, bannedUntil, emailVerified, dateJoined
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = AdminDecode.id(c, .id)
        email = (try? c.decode(String.self, forKey: .email)) ?? ""
        username = (try? c.decode(String.self, forKey: .username)) ?? ""
        displayName = (try? c.decode(String.self, forKey: .displayName)) ?? ""
        avatarUrl = (try? c.decodeIfPresent(String.self, forKey: .avatarUrl)) ?? nil
        city = (try? c.decodeIfPresent(String.self, forKey: .city)) ?? nil
        isStaff = (try? c.decode(Bool.self, forKey: .isStaff)) ?? false
        isSuperuser = (try? c.decode(Bool.self, forKey: .isSuperuser)) ?? false
        bannedUntil = (try? c.decodeIfPresent(Date.self, forKey: .bannedUntil)) ?? nil
        emailVerified = (try? c.decode(Bool.self, forKey: .emailVerified)) ?? false
        dateJoined = (try? c.decodeIfPresent(Date.self, forKey: .dateJoined)) ?? nil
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

    private enum CodingKeys: String, CodingKey {
        case id, participants, lastMessage, messageCount, isSpam, createdAt, updatedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = AdminDecode.id(c, .id)
        participants = (try? c.decode([AdminUserRef].self, forKey: .participants)) ?? []
        lastMessage = (try? c.decodeIfPresent(AdminConvoMessage.self, forKey: .lastMessage)) ?? nil
        messageCount = (try? c.decode(Int.self, forKey: .messageCount)) ?? 0
        isSpam = (try? c.decode(Bool.self, forKey: .isSpam)) ?? false
        createdAt = (try? c.decodeIfPresent(Date.self, forKey: .createdAt)) ?? nil
        updatedAt = (try? c.decodeIfPresent(Date.self, forKey: .updatedAt)) ?? nil
    }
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
        id = (try? c.decodeIfPresent(Int.self, forKey: .id)) ?? nil
        sender = (try? c.decodeIfPresent(AdminUserRef.self, forKey: .sender)) ?? nil
        text = (try? c.decodeIfPresent(String.self, forKey: .text)) ?? nil
        imageUploadUrl = (try? c.decodeIfPresent(String.self, forKey: .imageUploadUrl)) ?? nil
        imageUrl = (try? c.decodeIfPresent(String.self, forKey: .imageUrl)) ?? nil
        attachmentUrl = (try? c.decodeIfPresent(String.self, forKey: .attachmentUrl)) ?? nil
        attachmentName = (try? c.decodeIfPresent(String.self, forKey: .attachmentName)) ?? nil
        voiceUrl = (try? c.decodeIfPresent(String.self, forKey: .voiceUrl)) ?? nil
        voiceDuration = (try? c.decodeIfPresent(Int.self, forKey: .voiceDuration)) ?? nil
        circleVideoUrl = (try? c.decodeIfPresent(String.self, forKey: .circleVideoUrl)) ?? nil
        sticker = (try? c.decodeIfPresent(AdminConvoSticker.self, forKey: .sticker)) ?? nil
        locationLat = (try? c.decodeIfPresent(Double.self, forKey: .locationLat)) ?? nil
        locationLon = (try? c.decodeIfPresent(Double.self, forKey: .locationLon)) ?? nil
        locationLabel = (try? c.decodeIfPresent(String.self, forKey: .locationLabel)) ?? nil
        locationLiveUntil = (try? c.decodeIfPresent(Date.self, forKey: .locationLiveUntil)) ?? nil
        createdAt = (try? c.decodeIfPresent(Date.self, forKey: .createdAt)) ?? nil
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
    var user: AdminUserRef = AdminUserRef()
    var isResolved: Bool = false
    var createdAt: Date? = nil
    var updatedAt: Date? = nil
    var lastMessage: String? = nil
    var unreadCount: Int = 0

    private enum CodingKeys: String, CodingKey {
        case id, user, isResolved, createdAt, updatedAt, lastMessage, unreadCount
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = AdminDecode.id(c, .id)
        user = (try? c.decode(AdminUserRef.self, forKey: .user)) ?? AdminUserRef()
        isResolved = (try? c.decode(Bool.self, forKey: .isResolved)) ?? false
        createdAt = (try? c.decodeIfPresent(Date.self, forKey: .createdAt)) ?? nil
        updatedAt = (try? c.decodeIfPresent(Date.self, forKey: .updatedAt)) ?? nil
        lastMessage = (try? c.decodeIfPresent(String.self, forKey: .lastMessage)) ?? nil
        unreadCount = (try? c.decode(Int.self, forKey: .unreadCount)) ?? 0
    }
}

/// One message inside a support thread.
struct AdminSupportMessage: Codable, Equatable, Identifiable {
    let id: Int
    var sender: AdminUserRef = AdminUserRef()
    var text: String = ""
    var isRead: Bool = false
    var createdAt: Date? = nil
    var deviceLabel: String? = nil

    private enum CodingKeys: String, CodingKey {
        case id, sender, text, isRead, createdAt, deviceLabel
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = AdminDecode.id(c, .id)
        sender = (try? c.decode(AdminUserRef.self, forKey: .sender)) ?? AdminUserRef()
        text = (try? c.decode(String.self, forKey: .text)) ?? ""
        isRead = (try? c.decode(Bool.self, forKey: .isRead)) ?? false
        createdAt = (try? c.decodeIfPresent(Date.self, forKey: .createdAt)) ?? nil
        deviceLabel = (try? c.decodeIfPresent(String.self, forKey: .deviceLabel)) ?? nil
    }
}

/// A device session row attached to a support thread.
struct AdminSupportSession: Codable, Equatable, Identifiable {
    let id: Int
    var deviceLabel: String = ""
    var ipAddress: String = ""
    var firstSeen: Date? = nil
    var lastSeen: Date? = nil
    var durationSeconds: Int = 0

    private enum CodingKeys: String, CodingKey {
        case id, deviceLabel, ipAddress, firstSeen, lastSeen, durationSeconds
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = AdminDecode.id(c, .id)
        deviceLabel = (try? c.decode(String.self, forKey: .deviceLabel)) ?? ""
        ipAddress = (try? c.decode(String.self, forKey: .ipAddress)) ?? ""
        firstSeen = (try? c.decodeIfPresent(Date.self, forKey: .firstSeen)) ?? nil
        lastSeen = (try? c.decodeIfPresent(Date.self, forKey: .lastSeen)) ?? nil
        durationSeconds = (try? c.decode(Int.self, forKey: .durationSeconds)) ?? 0
    }
}

/// `GET /admin/support/threads/<id>/` detail bundle.
struct AdminSupportThreadDetail: Codable, Equatable {
    struct ThreadMeta: Codable, Equatable {
        let id: Int
        var user: AdminUserRef = AdminUserRef()
        var isResolved: Bool = false
        var createdAt: Date? = nil
        var updatedAt: Date? = nil

        init(id: Int = 0) { self.id = id }

        private enum CodingKeys: String, CodingKey {
            case id, user, isResolved, createdAt, updatedAt
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = AdminDecode.id(c, .id)
            user = (try? c.decode(AdminUserRef.self, forKey: .user)) ?? AdminUserRef()
            isResolved = (try? c.decode(Bool.self, forKey: .isResolved)) ?? false
            createdAt = (try? c.decodeIfPresent(Date.self, forKey: .createdAt)) ?? nil
            updatedAt = (try? c.decodeIfPresent(Date.self, forKey: .updatedAt)) ?? nil
        }
    }
    var thread: ThreadMeta = ThreadMeta()
    var messages: [AdminSupportMessage] = []
    var sessions: [AdminSupportSession] = []

    private enum CodingKeys: String, CodingKey { case thread, messages, sessions }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        thread = (try? c.decode(ThreadMeta.self, forKey: .thread)) ?? ThreadMeta()
        messages = (try? c.decode([AdminSupportMessage].self, forKey: .messages)) ?? []
        sessions = (try? c.decode([AdminSupportSession].self, forKey: .sessions)) ?? []
    }
}

// MARK: - Broadcast

/// `POST /admin/broadcast/` response.
struct BroadcastResult: Codable, Equatable {
    var sentTo: Int = 0
    var inboxRows: Int = 0

    private enum CodingKeys: String, CodingKey { case sentTo, inboxRows }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sentTo = (try? c.decode(Int.self, forKey: .sentTo)) ?? 0
        inboxRows = (try? c.decode(Int.self, forKey: .inboxRows)) ?? 0
    }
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
    var user: AdminUserRef = AdminUserRef()
    var reason: String = ""
    var status: AdminPremiumStatus = .pending
    var decisionNote: String = ""
    var createdAt: Date? = nil
    var reviewedAt: Date? = nil

    private enum CodingKeys: String, CodingKey {
        case id, user, reason, status, decisionNote, createdAt, reviewedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = AdminDecode.id(c, .id)
        user = (try? c.decode(AdminUserRef.self, forKey: .user)) ?? AdminUserRef()
        reason = (try? c.decode(String.self, forKey: .reason)) ?? ""
        status = (try? c.decode(AdminPremiumStatus.self, forKey: .status)) ?? .pending
        decisionNote = (try? c.decode(String.self, forKey: .decisionNote)) ?? ""
        createdAt = (try? c.decodeIfPresent(Date.self, forKey: .createdAt)) ?? nil
        reviewedAt = (try? c.decodeIfPresent(Date.self, forKey: .reviewedAt)) ?? nil
    }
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

    init() {}

    private enum CodingKeys: String, CodingKey {
        case telegramUrl, instagramUrl, facebookUrl, whatsappUrl, youtubeUrl, tiktokUrl
        case contactEmail, contactPhone
        case bannerEnabled, bannerTextRu, bannerTextEn, bannerTextUz
        case heroTitleRu, heroTitleEn, heroTitleUz
        case heroDescRu, heroDescEn, heroDescUz
        case footerTaglineRu, footerTaglineEn, footerTaglineUz
        case adoptionRulesVersion, adoptionRulesRu, adoptionRulesEn, adoptionRulesUz
        case mobileLatestVersion, mobileMinVersion
        case mobileChangelogRu, mobileChangelogEn, mobileChangelogUz
        case mobileStoreUrlIos, mobileStoreUrlAndroid
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func s(_ k: CodingKeys) -> String? { (try? c.decodeIfPresent(String.self, forKey: k)) ?? nil }
        telegramUrl = s(.telegramUrl)
        instagramUrl = s(.instagramUrl)
        facebookUrl = s(.facebookUrl)
        whatsappUrl = s(.whatsappUrl)
        youtubeUrl = s(.youtubeUrl)
        tiktokUrl = s(.tiktokUrl)
        contactEmail = s(.contactEmail)
        contactPhone = s(.contactPhone)
        bannerEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .bannerEnabled)) ?? nil
        bannerTextRu = s(.bannerTextRu)
        bannerTextEn = s(.bannerTextEn)
        bannerTextUz = s(.bannerTextUz)
        heroTitleRu = s(.heroTitleRu)
        heroTitleEn = s(.heroTitleEn)
        heroTitleUz = s(.heroTitleUz)
        heroDescRu = s(.heroDescRu)
        heroDescEn = s(.heroDescEn)
        heroDescUz = s(.heroDescUz)
        footerTaglineRu = s(.footerTaglineRu)
        footerTaglineEn = s(.footerTaglineEn)
        footerTaglineUz = s(.footerTaglineUz)
        adoptionRulesVersion = s(.adoptionRulesVersion)
        adoptionRulesRu = s(.adoptionRulesRu)
        adoptionRulesEn = s(.adoptionRulesEn)
        adoptionRulesUz = s(.adoptionRulesUz)
        mobileLatestVersion = s(.mobileLatestVersion)
        mobileMinVersion = s(.mobileMinVersion)
        mobileChangelogRu = s(.mobileChangelogRu)
        mobileChangelogEn = s(.mobileChangelogEn)
        mobileChangelogUz = s(.mobileChangelogUz)
        mobileStoreUrlIos = s(.mobileStoreUrlIos)
        mobileStoreUrlAndroid = s(.mobileStoreUrlAndroid)
    }
}

// MARK: - Content flags (AI / heuristic)

/// `GET /admin/content-flags/` row.
struct ContentFlag: Codable, Equatable, Identifiable {
    let id: Int
    var user: AdminUserRef = AdminUserRef()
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

    private enum CodingKeys: String, CodingKey {
        case id, user, matchedRule, matchedRuleLabel, matchedTerm
        case attemptedTitle, attemptedText, attemptedImageUrl
        case wasBlocked, reviewed, createdAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = AdminDecode.id(c, .id)
        user = (try? c.decode(AdminUserRef.self, forKey: .user)) ?? AdminUserRef()
        matchedRule = (try? c.decode(String.self, forKey: .matchedRule)) ?? ""
        matchedRuleLabel = (try? c.decode(String.self, forKey: .matchedRuleLabel)) ?? ""
        matchedTerm = (try? c.decode(String.self, forKey: .matchedTerm)) ?? ""
        attemptedTitle = (try? c.decode(String.self, forKey: .attemptedTitle)) ?? ""
        attemptedText = (try? c.decode(String.self, forKey: .attemptedText)) ?? ""
        attemptedImageUrl = (try? c.decodeIfPresent(String.self, forKey: .attemptedImageUrl)) ?? nil
        wasBlocked = (try? c.decode(Bool.self, forKey: .wasBlocked)) ?? false
        reviewed = (try? c.decode(Bool.self, forKey: .reviewed)) ?? false
        createdAt = (try? c.decodeIfPresent(Date.self, forKey: .createdAt)) ?? nil
    }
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

    private enum CodingKeys: String, CodingKey { case id, url, altEmoji }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = AdminDecode.id(c, .id)
        url = (try? c.decode(String.self, forKey: .url)) ?? ""
        altEmoji = (try? c.decodeIfPresent(String.self, forKey: .altEmoji)) ?? nil
    }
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

    private enum CodingKeys: String, CodingKey {
        case id, title, slug, coverEmoji, isOfficial, stickersCount, thumbs
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = AdminDecode.id(c, .id)
        title = (try? c.decode(String.self, forKey: .title)) ?? ""
        slug = (try? c.decode(String.self, forKey: .slug)) ?? ""
        coverEmoji = (try? c.decodeIfPresent(String.self, forKey: .coverEmoji)) ?? nil
        isOfficial = (try? c.decodeIfPresent(Bool.self, forKey: .isOfficial)) ?? nil
        stickersCount = (try? c.decodeIfPresent(Int.self, forKey: .stickersCount)) ?? nil
        thumbs = (try? c.decode([AdminStickerThumb].self, forKey: .thumbs)) ?? []
    }
}

/// Full managed pack detail (`GET /stickers/packs/<slug>/`).
struct AdminStickerPackDetail: Codable, Equatable, Identifiable {
    let id: Int
    var title: String = ""
    var slug: String = ""
    var isOfficial: Bool? = nil
    var stickers: [AdminStickerThumb] = []

    private enum CodingKeys: String, CodingKey {
        case id, title, slug, isOfficial, stickers
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = AdminDecode.id(c, .id)
        title = (try? c.decode(String.self, forKey: .title)) ?? ""
        slug = (try? c.decode(String.self, forKey: .slug)) ?? ""
        isOfficial = (try? c.decodeIfPresent(Bool.self, forKey: .isOfficial)) ?? nil
        stickers = (try? c.decode([AdminStickerThumb].self, forKey: .stickers)) ?? []
    }
}

// MARK: - Animated emojis (moderator-uploaded)

/// `GET /emojis/` row — a moderator-uploaded animated emoji.
struct AdminEmoji: Codable, Equatable, Identifiable {
    var emoji: String = ""
    var url: String = ""

    var id: String { emoji }
    var imageURL: URL? { URL(string: url) }

    private enum CodingKeys: String, CodingKey { case emoji, url }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        emoji = (try? c.decode(String.self, forKey: .emoji)) ?? ""
        url = (try? c.decode(String.self, forKey: .url)) ?? ""
    }
}
