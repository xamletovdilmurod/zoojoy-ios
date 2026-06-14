import Foundation

/// Chat domain models. Field names mirror the Django REST API
/// (`api.serializers.ChatMessageSerializer` / `ConversationSerializer`)
/// decoded through the app-wide `.convertFromSnakeCase` strategy, so the
/// snake_case JSON keys land on these camelCase properties automatically
/// — no CodingKeys.
///
/// The serialized message JSON (per ChatMessageSerializer.Meta.fields):
///   id, sender, text, image_url, image_upload_url, attachment_url,
///   attachment_name, attachment_size, voice_url, voice_duration,
///   circle_video_url, circle_duration, is_gif, sticker, tagged_sticker,
///   reactions, media_group_id, location_lat/lon/label,
///   location_live_until, location_updated_at, adoption_agreement,
///   adoption_request, reply_to, is_system, is_read, is_deleted,
///   edited_at, read_at, created_at
///
/// Note `image_url` is the LEGACY external-URL text field; an uploaded
/// photo arrives on `image_upload_url`. `displayImageURLString` folds the
/// two so callers don't have to care.

// MARK: - Sender / public user

/// The trimmed user card embedded in a message's `sender` and in a
/// conversation's `other_user`. A subset of the full UserPublicSerializer
/// — only the fields the chat UI reads — with everything optional so a
/// leaner payload never breaks decoding.
struct ChatUser: Codable, Identifiable, Equatable, Hashable {
    let id: Int
    var username: String? = nil
    var displayName: String? = nil
    var avatarUrl: String? = nil
    var profileRing: String? = nil
    var emojiStatus: String? = nil
    var emojiStatusIcon: EmojiStatusIcon? = nil
    var verifiedTier: String? = nil
    var isOnline: Bool? = nil
    var lastSeen: Date? = nil

    struct EmojiStatusIcon: Codable, Equatable, Hashable {
        let id: Int
        var slug: String? = nil
        var name: String? = nil
        let url: String
    }

    var name: String { displayName ?? username ?? "Пользователь" }
    var avatarURL: URL? { avatarUrl.flatMap(URL.init(string:)) }
    var emojiStatusIconURL: URL? {
        guard let s = emojiStatusIcon?.url else { return nil }
        return URL(string: s)
    }
}

// MARK: - Sticker

struct Sticker: Codable, Equatable, Hashable, Identifiable {
    let id: Int
    let url: String
    var altEmoji: String? = nil
    var packId: Int? = nil

    var imageURL: URL? { URL(string: url) }
}

struct StickerThumb: Codable, Equatable, Hashable, Identifiable {
    let id: Int
    let url: String
    var altEmoji: String? = nil
    var imageURL: URL? { URL(string: url) }
}

struct StickerPackPreview: Codable, Equatable, Identifiable {
    let id: Int
    let title: String
    let slug: String
    var coverEmoji: String? = nil
    var isOfficial: Bool? = nil
    var stickersCount: Int? = nil
    var thumbs: [StickerThumb] = []
}

struct StickerPackDetail: Codable, Equatable, Identifiable {
    let id: Int
    let title: String
    let slug: String
    var isOfficial: Bool? = nil
    var stickers: [StickerThumb] = []
}

// MARK: - Reaction

/// One aggregated reaction row: `{emoji, count, mine}`.
struct Reaction: Codable, Equatable, Hashable, Identifiable {
    let emoji: String
    var count: Int
    var mine: Bool

    var id: String { emoji }
}

/// `POST /chat/messages/{id}/react/` response shape.
struct ReactionResult: Decodable {
    let messageId: Int
    let reactions: [Reaction]
}

// MARK: - Adoption cards (system-message bubbles)

struct AdoptionAnimalRef: Codable, Equatable, Hashable {
    let id: Int
    var slug: String? = nil
    var title: String? = nil
}

struct ChatAdoptionAgreement: Codable, Equatable, Hashable {
    let id: Int
    var requestId: Int? = nil
    var rulesVersion: String? = nil
    var pdfUrl: String? = nil
    var animal: AdoptionAnimalRef? = nil
    var signedAt: Date? = nil
}

struct ChatAdoptionRequest: Codable, Equatable, Hashable {
    let id: Int
    var status: String? = nil
    var alreadySigned: Bool? = nil
    var animal: AdoptionAnimalRef? = nil
    var ownerUsername: String? = nil
    var createdAt: Date? = nil
}

// MARK: - Message

/// A single chat message. The discriminated "kind" is derived (matching
/// the RN screen's logic) rather than carried as a server field.
struct Message: Codable, Identifiable, Equatable {
    let id: Int
    var sender: ChatUser? = nil
    var text: String = ""

    // Media
    var imageUrl: String? = nil          // legacy external URL
    var imageUploadUrl: String? = nil    // uploaded photo (signed)
    var attachmentUrl: String? = nil
    var attachmentName: String? = nil
    var attachmentSize: Int? = nil
    var voiceUrl: String? = nil
    var voiceDuration: Int? = nil
    var circleVideoUrl: String? = nil
    var circleDuration: Int? = nil
    var isGif: Bool? = nil
    var sticker: Sticker? = nil
    var taggedSticker: StickerThumb? = nil
    var mediaGroupId: String? = nil

    // Location (DRF DecimalField → arrives as a JSON string)
    var locationLat: FlexibleDouble? = nil
    var locationLon: FlexibleDouble? = nil
    var locationLabel: String? = nil
    var locationLiveUntil: Date? = nil
    var locationUpdatedAt: Date? = nil

    // Adoption system bubbles
    var adoptionAgreement: ChatAdoptionAgreement? = nil
    var adoptionRequest: ChatAdoptionRequest? = nil

    // Meta
    var reactions: [Reaction] = []
    var replyTo: Int? = nil
    var isSystem: Bool? = nil
    var isRead: Bool? = nil
    var isDeleted: Bool? = nil
    var editedAt: Date? = nil
    var readAt: Date? = nil
    var createdAt: Date? = nil

    // Client-only optimistic fields — never decoded from the server.
    // Survives the optimistic→real swap so SwiftUI keeps a stable row.
    var clientId: String? = nil
    var sendState: SendState = .sent
    /// Local file URL for media the user just picked, shown while the
    /// upload is in flight (so their own photo doesn't flash a download
    /// placeholder).
    var localMediaURL: URL? = nil

    enum SendState: Equatable { case sent, sending, failed }

    // The server never sends these — keep them out of decode/encode.
    private enum CodingKeys: String, CodingKey {
        case id, sender, text, imageUrl, imageUploadUrl, attachmentUrl,
             attachmentName, attachmentSize, voiceUrl, voiceDuration,
             circleVideoUrl, circleDuration, isGif, sticker, taggedSticker,
             mediaGroupId, locationLat, locationLon, locationLabel,
             locationLiveUntil, locationUpdatedAt, adoptionAgreement,
             adoptionRequest, reactions, replyTo, isSystem, isRead,
             isDeleted, editedAt, readAt, createdAt
    }
}

// MARK: - Message derived helpers

extension Message {
    enum Kind { case text, image, voice, circle, file, location, sticker, system, adoption }

    /// Mirrors the RN discriminator order.
    var kind: Kind {
        if isSystem == true || adoptionAgreement != nil || adoptionRequest != nil { return .adoption }
        if sticker != nil { return .sticker }
        if circleVideoUrl != nil { return .circle }
        if voiceUrl != nil { return .voice }
        if displayImageURLString != nil { return .image }
        if attachmentUrl != nil { return .file }
        if locationLat != nil { return .location }
        return .text
    }

    /// Uploaded photo first, then the legacy external URL.
    var displayImageURLString: String? {
        if let u = imageUploadUrl, !u.isEmpty { return u }
        if let u = imageUrl, !u.isEmpty { return u }
        return nil
    }

    var displayImageURL: URL? { displayImageURLString.flatMap(URL.init(string:)) }
    var voiceURL: URL? { voiceUrl.flatMap(URL.init(string:)) }
    var circleVideoURL: URL? { circleVideoUrl.flatMap(URL.init(string:)) }
    var attachmentURL: URL? { attachmentUrl.flatMap(URL.init(string:)) }

    var isEdited: Bool { editedAt != nil }

    /// A stable identity for de-dupe + SwiftUI: a real (positive) server
    /// id once confirmed, else the optimistic client id.
    var stableKey: String { clientId ?? "srv-\(id)" }

    /// Short preview for the conversation list / reply quote.
    var previewText: String {
        if isDeleted == true { return "Сообщение удалено" }
        switch kind {
        case .sticker:  return "🐾 Стикер"
        case .image:    return text.isEmpty ? "📷 Фото" : text
        case .voice:    return "🎙 Голосовое сообщение"
        case .circle:   return "🎥 Кружок"
        case .file:     return "📎 " + (attachmentName ?? "Файл")
        case .location: return "📍 " + (locationLabel ?? "Локация")
        default:        return text
        }
    }
}

// MARK: - Conversation

struct Conversation: Codable, Identifiable, Equatable {
    let id: Int
    var otherUser: ChatUser? = nil
    var animal: AnimalAnchor? = nil
    var lastMessage: Message? = nil
    var unreadCount: Int = 0
    var isGroup: Bool = false
    var title: String? = nil
    var avatarUrl: String? = nil
    var participants: [ChatUser] = []
    var isRequest: Bool = false
    var requestInitiator: Int? = nil
    var pinnedMessage: Message? = nil
    var pinnedMessages: [Message] = []
    var isPinnedForMe: Bool = false
    var isSavedMessages: Bool = false
    var personalWallpaperUrl: String? = nil
    var globalWallpaperUrl: String? = nil
    var globalWallpaperCaption: String? = nil
    var globalWallpaperStatus: String? = nil
    var globalWallpaperProposedById: Int? = nil
    var createdById: Int? = nil
    var isSpam: Bool? = nil
    var createdAt: Date? = nil
    var updatedAt: Date? = nil

    struct AnimalAnchor: Codable, Equatable, Hashable {
        let id: Int
        var slug: String? = nil
        var title: String? = nil
        var ownerId: Int? = nil
        var status: String? = nil
    }

    var avatarURL: URL? {
        if isGroup { return avatarUrl.flatMap(URL.init(string:)) }
        return otherUser?.avatarURL
    }

    /// The row title: group title, or the peer's name.
    var displayTitle: String {
        if isSavedMessages { return "Сохранённые сообщения" }
        if isGroup { return title?.isEmpty == false ? title! : "Группа" }
        return otherUser?.name ?? "Чат"
    }

    /// One-line subtitle for the chat list.
    var subtitle: String {
        if let a = animal, let t = a.title, !t.isEmpty { return t }
        guard let last = lastMessage else { return "" }
        return last.previewText
    }
}

// MARK: - Presence

struct Presence: Codable, Equatable {
    let userId: Int
    var displayName: String? = nil
    var username: String? = nil
    var avatarUrl: String? = nil
    var isOnline: Bool = false
    var lastSeen: Date? = nil
    var isTyping: Bool = false
    var profileRing: String? = nil
    var emojiStatus: String? = nil
    var verifiedTier: String? = nil
}

// MARK: - Blocked user

struct ChatBlockedUser: Codable, Identifiable, Equatable {
    let id: Int
    var username: String? = nil
    var email: String? = nil
    var avatarUrl: String? = nil
    var blockedAt: Date? = nil
}

// MARK: - Saved contacts (group member picker)

struct SavedContact: Codable, Identifiable, Equatable {
    var nickname: String? = nil
    let user: ChatUser
    var id: Int { user.id }
}

// MARK: - FlexibleDouble

/// DRF serializes `DecimalField` (lat/lon) as a JSON *string*; a future
/// schema tweak might send a number. Decode either form gracefully.
struct FlexibleDouble: Codable, Equatable, Hashable {
    let value: Double

    init(_ value: Double) { self.value = value }

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let d = try? c.decode(Double.self) { value = d; return }
        if let s = try? c.decode(String.self), let d = Double(s) { value = d; return }
        throw DecodingError.dataCorruptedError(in: c, debugDescription: "Not a double: \(c)")
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(value)
    }
}
