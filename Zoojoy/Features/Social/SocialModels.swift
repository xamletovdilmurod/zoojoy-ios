import Foundation

/// Models for the Social domain — Notifications inbox, global search,
/// user search, and OTHER users' public profiles (app/u/[username]).
///
/// Decoded with the global `.convertFromSnakeCase` strategy, so every
/// property is camelCase with NO explicit CodingKeys. Enums implement a
/// tolerant `init(from:)` so an unknown server value never breaks the
/// whole payload. Dates decode to `Date` via the shared decoder.
///
/// Reuses the shared `User` / `Animal` / `Paginated<T>` and the Profile
/// domain's `EmojiStatusIcon` and Stories domain's `StoryKind` where the
/// RN payload matches — those are NOT redefined here.

// MARK: - Notifications

/// `type` discriminator on a notification row (RN `NotificationType`).
enum NotificationKind: String, Codable {
    case chat, application, system, broadcast

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = NotificationKind(rawValue: raw) ?? .system
    }

    /// SF Symbol for the inbox row icon chip (RN Feather `ICON` map).
    var symbol: String {
        switch self {
        case .chat:        return "message"
        case .application: return "briefcase"
        case .broadcast:   return "dot.radiowaves.left.and.right"
        case .system:      return "bell"
        }
    }
}

/// A single CTA button on a rich notification (RN `NotificationAction`).
/// `url` is either an internal deep-link (zoojoy://… or /…) or an https
/// URL. `primary` flips the visual style from outlined to coral-filled.
struct NotificationAction: Codable, Equatable, Identifiable {
    var label: String = ""
    var url: String = ""
    var primary: Bool? = nil

    var id: String { "\(label)|\(url)" }

    private enum CodingKeys: String, CodingKey { case label, url, primary }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        label = (try? c.decode(String.self, forKey: .label)) ?? ""
        url = (try? c.decode(String.self, forKey: .url)) ?? ""
        primary = (try? c.decodeIfPresent(Bool.self, forKey: .primary)) ?? nil
    }
}

/// Tolerant decode helpers shared by the Social models. Mirrors the
/// bulletproof pattern in `Core/Models/User.swift`.
enum SocialDecode {
    /// Decode an `id` that may arrive as an Int or numeric String; never
    /// fatal — yields 0 when absent/garbage.
    static func id<K: CodingKey>(_ c: KeyedDecodingContainer<K>, _ key: K) -> Int {
        if let i = try? c.decode(Int.self, forKey: key) { return i }
        if let s = try? c.decode(String.self, forKey: key), let i = Int(s) { return i }
        return 0
    }

    /// Decode an embedded array per-row, skipping any element that fails
    /// to decode rather than nuking the whole list when one row is bad —
    /// the same per-row tolerance `APIClient.requestListCached` gives the
    /// top-level list endpoints. Missing/garbage key yields `[]`.
    static func rows<T: Decodable, K: CodingKey>(_ c: KeyedDecodingContainer<K>, _ key: K) -> [T] {
        guard var unkeyed = try? c.nestedUnkeyedContainer(forKey: key) else { return [] }
        var out: [T] = []
        if let count = unkeyed.count { out.reserveCapacity(count) }
        while !unkeyed.isAtEnd {
            if let row = try? unkeyed.decode(T.self) {
                out.append(row)
            } else {
                // Skip the bad row: consume one element so the cursor advances.
                _ = try? unkeyed.decode(SocJSONValue.self)
            }
        }
        return out
    }

    /// Optional variant of `rows`: returns `nil` when the key is absent or
    /// explicitly `null` (so callers can distinguish "field omitted" from
    /// "present but empty"), otherwise the per-row-tolerant array.
    static func optRows<T: Decodable, K: CodingKey>(_ c: KeyedDecodingContainer<K>, _ key: K) -> [T]? {
        guard c.contains(key) else { return nil }
        if (try? c.decodeNil(forKey: key)) == true { return nil }
        return rows(c, key)
    }
}

/// One inbox row (RN `Notification`). `data` is a free-form bag the
/// backend fills per type — decoded leniently into `[String: JSONValue]`
/// so the routing logic can read e.g. `conversation_id`.
struct AppNotification: Codable, Identifiable, Equatable {
    let id: Int
    var type: NotificationKind = .system
    var title: String = ""
    var body: String = ""
    var data: [String: SocJSONValue] = [:]
    var imageUrl: String? = nil
    var actions: [NotificationAction]? = nil
    var isRead: Bool = false
    var createdAt: Date? = nil

    var imageURL: URL? {
        guard let imageUrl, !imageUrl.isEmpty else { return nil }
        return URL(string: imageUrl)
    }

    /// First CTA, rendered as a small pill on the list row.
    var firstAction: NotificationAction? { actions?.first }

    /// A row is "rich" (opens the detail screen) when it has a hero
    /// image and/or CTA buttons — mirrors the RN `open()` branch.
    var isRich: Bool {
        (imageUrl?.isEmpty == false) || (actions?.isEmpty == false)
    }

    /// `data.conversation_id` for chat-type rows that route to a chat.
    var conversationId: Int? {
        if case let .int(v)? = data["conversation_id"] { return v }
        if case let .string(s)? = data["conversation_id"], let v = Int(s) { return v }
        return nil
    }

    private enum CodingKeys: String, CodingKey {
        case id, type, title, body, data, imageUrl, actions, isRead, createdAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = SocialDecode.id(c, .id)
        type = (try? c.decode(NotificationKind.self, forKey: .type)) ?? .system
        title = (try? c.decode(String.self, forKey: .title)) ?? ""
        body = (try? c.decode(String.self, forKey: .body)) ?? ""
        data = (try? c.decode([String: SocJSONValue].self, forKey: .data)) ?? [:]
        imageUrl = (try? c.decodeIfPresent(String.self, forKey: .imageUrl)) ?? nil
        actions = (try? c.decodeIfPresent([NotificationAction].self, forKey: .actions)) ?? nil
        isRead = (try? c.decode(Bool.self, forKey: .isRead)) ?? false
        createdAt = (try? c.decodeIfPresent(Date.self, forKey: .createdAt)) ?? nil
    }
}

/// `GET /notifications/` page shape — bespoke `{ results, page,
/// per_page, total, unread_count, has_more }`, NOT DRF `Paginated`.
struct NotificationPage: Codable, Equatable {
    var results: [AppNotification] = []
    var page: Int = 1
    var perPage: Int = 20
    var total: Int = 0
    var unreadCount: Int = 0
    var hasMore: Bool = false

    init() {}

    private enum CodingKeys: String, CodingKey {
        case results, page, perPage, total, unreadCount, hasMore
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        results = SocialDecode.rows(c, .results)
        page = (try? c.decode(Int.self, forKey: .page)) ?? 1
        perPage = (try? c.decode(Int.self, forKey: .perPage)) ?? 20
        total = (try? c.decode(Int.self, forKey: .total)) ?? 0
        unreadCount = (try? c.decode(Int.self, forKey: .unreadCount)) ?? 0
        hasMore = (try? c.decode(Bool.self, forKey: .hasMore)) ?? false
    }
}

struct MarkReadResult: Codable, Equatable {
    var markedRead: Int = 0

    private enum CodingKeys: String, CodingKey { case markedRead }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        markedRead = (try? c.decode(Int.self, forKey: .markedRead)) ?? 0
    }
}

struct UnreadCount: Codable, Equatable {
    var count: Int = 0

    private enum CodingKeys: String, CodingKey { case count }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        count = (try? c.decode(Int.self, forKey: .count)) ?? 0
    }
}

// MARK: - Global search (/search/)

/// One shelter hit in global search. A lean subset of the RN `Shelter`
/// — only the fields the result row renders. (The full Shelter shape
/// lives in the cross-domain Shelters payload.)
struct SocShelterHit: Codable, Identifiable, Equatable {
    let id: Int
    var slug: String = ""
    var name: String = ""
    var city: String = ""
    var logoUrl: String? = nil

    var logoURL: URL? { logoUrl.flatMap(URL.init(string:)) }

    private enum CodingKeys: String, CodingKey { case id, slug, name, city, logoUrl }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = SocialDecode.id(c, .id)
        slug = (try? c.decode(String.self, forKey: .slug)) ?? ""
        name = (try? c.decode(String.self, forKey: .name)) ?? ""
        city = (try? c.decode(String.self, forKey: .city)) ?? ""
        logoUrl = (try? c.decodeIfPresent(String.self, forKey: .logoUrl)) ?? nil
    }
}

/// One directory-card hit in global search (RN `DirectoryCard` subset).
struct SocDirectoryHit: Codable, Identifiable, Equatable {
    let id: Int
    var slug: String = ""
    var category: String = ""
    var name: String = ""
    var city: String = ""
    var logoUrl: String? = nil

    var logoURL: URL? { logoUrl.flatMap(URL.init(string:)) }

    private enum CodingKeys: String, CodingKey { case id, slug, category, name, city, logoUrl }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = SocialDecode.id(c, .id)
        slug = (try? c.decode(String.self, forKey: .slug)) ?? ""
        category = (try? c.decode(String.self, forKey: .category)) ?? ""
        name = (try? c.decode(String.self, forKey: .name)) ?? ""
        city = (try? c.decode(String.self, forKey: .city)) ?? ""
        logoUrl = (try? c.decodeIfPresent(String.self, forKey: .logoUrl)) ?? nil
    }
}

/// `GET /search/?q=&city=` response — two grouped buckets.
struct SearchResults: Codable, Equatable {
    var shelters: [SocShelterHit] = []
    var listings: [SocDirectoryHit] = []

    var isEmpty: Bool { shelters.isEmpty && listings.isEmpty }

    init() {}

    private enum CodingKeys: String, CodingKey { case shelters, listings }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        shelters = SocialDecode.rows(c, .shelters)
        listings = SocialDecode.rows(c, .listings)
    }
}

// MARK: - Public users (/users/, /users/<username>/)

/// A user's own channel summary on their public profile (RN
/// `PublicUser.channels[]`).
struct PublicChannelSummary: Codable, Identifiable, Equatable {
    let id: Int
    var title: String = ""
    var slug: String = ""
    var avatarUrl: String? = nil
    var isVerified: Bool = false
    var subscribersCount: Int = 0

    var avatarURL: URL? { avatarUrl.flatMap(URL.init(string:)) }

    private enum CodingKeys: String, CodingKey {
        case id, title, slug, avatarUrl, isVerified, subscribersCount
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = SocialDecode.id(c, .id)
        title = (try? c.decode(String.self, forKey: .title)) ?? ""
        slug = (try? c.decode(String.self, forKey: .slug)) ?? ""
        avatarUrl = (try? c.decodeIfPresent(String.self, forKey: .avatarUrl)) ?? nil
        isVerified = (try? c.decode(Bool.self, forKey: .isVerified)) ?? false
        subscribersCount = (try? c.decode(Int.self, forKey: .subscribersCount)) ?? 0
    }
}

/// A live (unexpired) story shown in the profile STORIES carousel
/// (RN `PublicUser.stories[]`). Reuses the Stories domain `StoryKind`.
struct SocProfileStory: Codable, Identifiable, Equatable {
    let id: Int
    var kind: StoryKind = .update
    var thumbUrl: String? = nil
    var isVideo: Bool = false
    var caption: String = ""
    var createdAt: Date? = nil
    var expiresAt: Date? = nil

    var thumbURL: URL? { thumbUrl.flatMap(URL.init(string:)) }

    private enum CodingKeys: String, CodingKey {
        case id, kind, thumbUrl, isVideo, caption, createdAt, expiresAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = SocialDecode.id(c, .id)
        kind = (try? c.decode(StoryKind.self, forKey: .kind)) ?? .update
        thumbUrl = (try? c.decodeIfPresent(String.self, forKey: .thumbUrl)) ?? nil
        isVideo = (try? c.decode(Bool.self, forKey: .isVideo)) ?? false
        caption = (try? c.decode(String.self, forKey: .caption)) ?? ""
        createdAt = (try? c.decodeIfPresent(Date.self, forKey: .createdAt)) ?? nil
        expiresAt = (try? c.decodeIfPresent(Date.self, forKey: .expiresAt)) ?? nil
    }
}

/// An archived (expired) story in the profile ARCHIVE strip. The RN
/// payload ships the full Story object; we keep only the fields the
/// thumb strip renders — opening the viewer is cross-domain.
struct SocArchiveStory: Codable, Identifiable, Equatable {
    let id: Int
    var kind: StoryKind = .update
    var thumbUrl: String? = nil
    var isVideo: Bool = false
    var caption: String = ""
    var createdAt: Date? = nil

    var thumbURL: URL? { thumbUrl.flatMap(URL.init(string:)) }

    private enum CodingKeys: String, CodingKey {
        case id, kind, thumbUrl, isVideo, caption, createdAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = SocialDecode.id(c, .id)
        kind = (try? c.decode(StoryKind.self, forKey: .kind)) ?? .update
        thumbUrl = (try? c.decodeIfPresent(String.self, forKey: .thumbUrl)) ?? nil
        isVideo = (try? c.decode(Bool.self, forKey: .isVideo)) ?? false
        caption = (try? c.decode(String.self, forKey: .caption)) ?? ""
        createdAt = (try? c.decodeIfPresent(Date.self, forKey: .createdAt)) ?? nil
    }
}

/// Public verification tier (RN `verified_tier`). Tolerant so a future
/// server tier never breaks decoding.
enum VerifiedTier: String, Codable, Equatable {
    case none, verified, sharp, premium, developer, ceo

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = VerifiedTier(rawValue: raw) ?? .none
    }

    var hasTick: Bool { self != .none }
}

/// Another user's public profile (RN `PublicUser` / `fetchPublicProfile`
/// + `searchUsers`). The Profile domain owns the CURRENT user's own
/// profile (`MeDetail`); this is the OTHER-user public shape.
struct PublicProfile: Codable, Identifiable, Equatable {
    let id: Int
    var username: String = ""
    var displayName: String = ""
    var bio: String = ""
    var city: String = ""
    var avatarUrl: String? = nil
    var customTitle: String = ""
    var verifiedTier: VerifiedTier = .none
    var profileRing: String = "none"
    var emojiStatus: String = ""
    var profileBackgroundColor: String? = nil
    var profileBackgroundText: String? = nil
    var isOnline: Bool = false
    var dateJoined: Date? = nil
    var lastSeen: Date? = nil
    var referralsCount: Int = 0
    var listingsCount: Int = 0
    var channels: [PublicChannelSummary] = []
    var stories: [SocProfileStory]? = nil
    var pastStories: [SocArchiveStory]? = nil
    var isMutedByMe: Bool? = nil
    var isSavedByMe: Bool? = nil
    var isBlockedByMe: Bool? = nil
    var emojiStatusIcon: EmojiStatusIcon? = nil

    var avatarURL: URL? { avatarUrl.flatMap(URL.init(string:)) }

    var initials: String {
        let source = displayName.isEmpty ? username : displayName
        let parts = source.split(separator: " ").prefix(2)
        let letters = parts.compactMap { $0.first }.map { String($0).uppercased() }
        return letters.isEmpty ? "?" : letters.joined()
    }

    /// Public share URL for the share/copy-link actions.
    var shareURL: URL? {
        URL(string: "https://www.zoojoy.uz/accounts/user/\(username)/")
    }

    private enum CodingKeys: String, CodingKey {
        case id, username, displayName, bio, city, avatarUrl, customTitle
        case verifiedTier, profileRing, emojiStatus
        case profileBackgroundColor, profileBackgroundText
        case isOnline, dateJoined, lastSeen, referralsCount, listingsCount
        case channels, stories, pastStories
        case isMutedByMe, isSavedByMe, isBlockedByMe, emojiStatusIcon
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = SocialDecode.id(c, .id)
        username = (try? c.decode(String.self, forKey: .username)) ?? ""
        displayName = (try? c.decode(String.self, forKey: .displayName)) ?? ""
        bio = (try? c.decode(String.self, forKey: .bio)) ?? ""
        city = (try? c.decode(String.self, forKey: .city)) ?? ""
        avatarUrl = (try? c.decodeIfPresent(String.self, forKey: .avatarUrl)) ?? nil
        customTitle = (try? c.decode(String.self, forKey: .customTitle)) ?? ""
        verifiedTier = (try? c.decode(VerifiedTier.self, forKey: .verifiedTier)) ?? .none
        profileRing = (try? c.decode(String.self, forKey: .profileRing)) ?? "none"
        emojiStatus = (try? c.decode(String.self, forKey: .emojiStatus)) ?? ""
        profileBackgroundColor = (try? c.decodeIfPresent(String.self, forKey: .profileBackgroundColor)) ?? nil
        profileBackgroundText = (try? c.decodeIfPresent(String.self, forKey: .profileBackgroundText)) ?? nil
        isOnline = (try? c.decode(Bool.self, forKey: .isOnline)) ?? false
        dateJoined = (try? c.decodeIfPresent(Date.self, forKey: .dateJoined)) ?? nil
        lastSeen = (try? c.decodeIfPresent(Date.self, forKey: .lastSeen)) ?? nil
        referralsCount = (try? c.decode(Int.self, forKey: .referralsCount)) ?? 0
        listingsCount = (try? c.decode(Int.self, forKey: .listingsCount)) ?? 0
        channels = SocialDecode.rows(c, .channels)
        stories = SocialDecode.optRows(c, .stories)
        pastStories = SocialDecode.optRows(c, .pastStories)
        isMutedByMe = (try? c.decodeIfPresent(Bool.self, forKey: .isMutedByMe)) ?? nil
        isSavedByMe = (try? c.decodeIfPresent(Bool.self, forKey: .isSavedByMe)) ?? nil
        isBlockedByMe = (try? c.decodeIfPresent(Bool.self, forKey: .isBlockedByMe)) ?? nil
        emojiStatusIcon = (try? c.decodeIfPresent(EmojiStatusIcon.self, forKey: .emojiStatusIcon)) ?? nil
    }
}

struct ToggleMuteResult: Codable, Equatable {
    var muted: Bool = false

    private enum CodingKeys: String, CodingKey { case muted }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        muted = (try? c.decode(Bool.self, forKey: .muted)) ?? false
    }
}

struct SaveContactResult: Codable, Equatable {
    var saved: Bool = false
    var nickname: String = ""

    private enum CodingKeys: String, CodingKey { case saved, nickname }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        saved = (try? c.decode(Bool.self, forKey: .saved)) ?? false
        nickname = (try? c.decode(String.self, forKey: .nickname)) ?? ""
    }
}

// MARK: - Lenient JSON bag for notification `data`

/// Minimal JSON value used to decode the free-form `data` dictionary on
/// a notification without committing to a fixed schema.
enum SocJSONValue: Codable, Equatable {
    case string(String)
    case int(Int)
    case double(Double)
    case bool(Bool)
    case null
    case array([SocJSONValue])
    case object([String: SocJSONValue])

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null; return }
        if let v = try? c.decode(Bool.self) { self = .bool(v); return }
        if let v = try? c.decode(Int.self) { self = .int(v); return }
        if let v = try? c.decode(Double.self) { self = .double(v); return }
        if let v = try? c.decode(String.self) { self = .string(v); return }
        if let v = try? c.decode([SocJSONValue].self) { self = .array(v); return }
        if let v = try? c.decode([String: SocJSONValue].self) { self = .object(v); return }
        self = .null
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .string(let v): try c.encode(v)
        case .int(let v):    try c.encode(v)
        case .double(let v): try c.encode(v)
        case .bool(let v):   try c.encode(v)
        case .null:          try c.encodeNil()
        case .array(let v):  try c.encode(v)
        case .object(let v): try c.encode(v)
        }
    }
}
