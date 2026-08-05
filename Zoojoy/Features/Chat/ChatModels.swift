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
    var isMutedByMe: Bool? = nil
    var lastSeen: Date? = nil

    struct EmojiStatusIcon: Codable, Equatable, Hashable {
        let id: Int
        var slug: String? = nil
        var name: String? = nil
        var url: String = ""

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = ChatDecode.intID(c, .id)
            slug = try? c.decodeIfPresent(String.self, forKey: .slug)
            name = try? c.decodeIfPresent(String.self, forKey: .name)
            url = ChatDecode.string(c, .url) ?? ""
        }
    }

    init(id: Int,
         username: String? = nil,
         displayName: String? = nil,
         avatarUrl: String? = nil,
         profileRing: String? = nil,
         emojiStatus: String? = nil,
         emojiStatusIcon: EmojiStatusIcon? = nil,
         verifiedTier: String? = nil,
         isOnline: Bool? = nil,
         isMutedByMe: Bool? = nil,
         lastSeen: Date? = nil) {
        self.id = id
        self.username = username
        self.displayName = displayName
        self.avatarUrl = avatarUrl
        self.profileRing = profileRing
        self.emojiStatus = emojiStatus
        self.emojiStatusIcon = emojiStatusIcon
        self.verifiedTier = verifiedTier
        self.isOnline = isOnline
        self.isMutedByMe = isMutedByMe
        self.lastSeen = lastSeen
    }

    private enum CodingKeys: String, CodingKey {
        case id, username, displayName, avatarUrl, profileRing, emojiStatus,
             emojiStatusIcon, verifiedTier, isOnline, isMutedByMe, lastSeen
    }

    /// Bulletproof decode: only `id` is required (and even that is
    /// tolerant of Int-or-String); every other field soft-decodes to nil
    /// so a leaner / differently-typed payload never blanks the row.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id              = ChatDecode.intID(c, .id)
        username        = ChatDecode.string(c, .username)
        displayName     = ChatDecode.string(c, .displayName)
        avatarUrl       = ChatDecode.string(c, .avatarUrl)
        profileRing     = ChatDecode.string(c, .profileRing)
        emojiStatus     = ChatDecode.string(c, .emojiStatus)
        emojiStatusIcon = try? c.decodeIfPresent(EmojiStatusIcon.self, forKey: .emojiStatusIcon)
        verifiedTier    = ChatDecode.string(c, .verifiedTier)
        isOnline        = ChatDecode.bool(c, .isOnline)
        isMutedByMe     = ChatDecode.bool(c, .isMutedByMe)
        lastSeen        = try? c.decodeIfPresent(Date.self, forKey: .lastSeen)
    }

    @MainActor var name: String { displayName ?? username ?? t("chatDetail.composerUserFallback", "Пользователь") }
    var avatarURL: URL? { avatarUrl.flatMap(URL.init(string:)) }
    var emojiStatusIconURL: URL? {
        guard let s = emojiStatusIcon?.url, !s.isEmpty else { return nil }
        return URL(string: s)
    }
}

// MARK: - Defensive decode helpers

/// Shared tolerant readers so chat models never throw on a single field.
/// Mirrors the bulletproof pattern in Core/Models/User.swift.
enum ChatDecode {
    /// id tolerant of Int or numeric String; 0 if absent/unparseable.
    static func intID<K: CodingKey>(_ c: KeyedDecodingContainer<K>, _ key: K) -> Int {
        if let i = try? c.decode(Int.self, forKey: key) { return i }
        if let s = try? c.decode(String.self, forKey: key), let i = Int(s) { return i }
        if let d = try? c.decode(Double.self, forKey: key) { return Int(d) }
        return 0
    }

    static func string<K: CodingKey>(_ c: KeyedDecodingContainer<K>, _ key: K) -> String? {
        if let s = try? c.decodeIfPresent(String.self, forKey: key) { return s }
        if let i = try? c.decodeIfPresent(Int.self, forKey: key) { return String(i) }
        if let d = try? c.decodeIfPresent(Double.self, forKey: key) { return String(d) }
        return nil
    }

    static func bool<K: CodingKey>(_ c: KeyedDecodingContainer<K>, _ key: K) -> Bool? {
        if let b = try? c.decodeIfPresent(Bool.self, forKey: key) { return b }
        if let i = try? c.decodeIfPresent(Int.self, forKey: key) { return i != 0 }
        return nil
    }

    static func int<K: CodingKey>(_ c: KeyedDecodingContainer<K>, _ key: K) -> Int? {
        if let i = try? c.decodeIfPresent(Int.self, forKey: key) { return i }
        if let s = try? c.decodeIfPresent(String.self, forKey: key), let i = Int(s) { return i }
        if let d = try? c.decodeIfPresent(Double.self, forKey: key) { return Int(d) }
        return nil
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

/// Moderator-uploaded animated emoji (GET /emojis/ → [{emoji, url}]): a
/// unicode emoji paired with an animated GIF/WebP so the picker can show it
/// playing and the chat can render a lone matching emoji large + animated.
struct AnimatedEmoji: Codable, Equatable, Hashable, Identifiable {
    let emoji: String
    let url: String
    var id: String { emoji }
    var gifURL: URL? { URL(string: url) }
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

    init(emoji: String, count: Int, mine: Bool) {
        self.emoji = emoji; self.count = count; self.mine = mine
    }

    private enum CodingKeys: String, CodingKey { case emoji, count, mine }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        emoji = ChatDecode.string(c, .emoji) ?? ""
        count = ChatDecode.int(c, .count) ?? 0
        mine  = ChatDecode.bool(c, .mine) ?? false
    }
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
/// Original author of a forwarded message (Telegram "Forwarded from").
struct ForwardedFrom: Codable, Equatable {
    var id: Int = 0
    var username: String = ""
    var displayName: String = ""
    var avatarUrl: String? = nil
    var name: String { displayName.isEmpty ? (username.isEmpty ? "" : username) : displayName }

    private enum CodingKeys: String, CodingKey { case id, username, displayName, avatarUrl }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = ChatDecode.intID(c, .id)
        username = ChatDecode.string(c, .username) ?? ""
        displayName = ChatDecode.string(c, .displayName) ?? ""
        avatarUrl = ChatDecode.string(c, .avatarUrl)
    }
}

struct Message: Codable, Identifiable, Equatable {
    let id: Int
    var sender: ChatUser? = nil
    var text: String = ""
    var forwardedFrom: ForwardedFrom? = nil

    // Media
    var imageUrl: String? = nil          // legacy external URL
    var imageUploadUrl: String? = nil    // uploaded photo (signed)
    var attachmentUrl: String? = nil
    var attachmentName: String? = nil
    var attachmentSize: Int? = nil
    var voiceUrl: String? = nil
    var voiceDuration: Int? = nil
    var circleVideoUrl: String? = nil
    var circlePosterUrl: String? = nil
    var circleDuration: Int? = nil
    var isGif: Bool? = nil
    var sticker: Sticker? = nil
    var taggedSticker: StickerThumb? = nil
    var mediaGroupId: String? = nil
    /// Tile position inside its album, 0-based. The server stamps it only when
    /// a whole multi-file send arrives as ONE request; a phone posts one file
    /// per request, so every part it creates comes back at 0 and the client is
    /// the authority on order. The pick index is stamped locally at send time
    /// and carried across the optimistic→confirmed swap, which is what stops
    /// the mosaic re-tiling into upload-completion order as parts land.
    var mediaGroupIndex: Int? = nil
    /// Every part of a multi-file send, in tile order, head included. The
    /// read endpoints and the socket return an album FOLDED — one object for
    /// the whole group — so a client that ignores this key sees only the
    /// group's head and loses the rest of the album on every refetch.
    /// Transient: `albumFlattened` expands it back into the per-part rows the
    /// thread stores and renders (re-folded locally by `mediaGroupId`).
    var album: [Message]? = nil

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
    /// Bytes-sent fraction (0…1) for an in-flight media upload, written
    /// back onto the optimistic row as the upload streams so the bubble
    /// can fill a Telegram-style "dot fillings" ring. Nil for everything
    /// that isn't an in-flight media send.
    var uploadProgress: Double? = nil

    enum SendState: Equatable { case sent, sending, failed }

    init(id: Int,
         sender: ChatUser? = nil,
         text: String = "",
         createdAt: Date? = nil,
         clientId: String? = nil,
         sendState: SendState = .sent) {
        self.id = id
        self.sender = sender
        self.text = text
        self.createdAt = createdAt
        self.clientId = clientId
        self.sendState = sendState
    }

    // The server never sends the client-only fields — keep them out of decode/encode.
    private enum CodingKeys: String, CodingKey {
        case id, sender, text, imageUrl, imageUploadUrl, attachmentUrl,
             attachmentName, attachmentSize, voiceUrl, voiceDuration,
             circleVideoUrl, circlePosterUrl, circleDuration, isGif, sticker, taggedSticker,
             mediaGroupId, mediaGroupIndex, album, locationLat, locationLon, locationLabel,
             locationLiveUntil, locationUpdatedAt, adoptionAgreement,
             adoptionRequest, reactions, replyTo, isSystem, isRead,
             isDeleted, editedAt, readAt, createdAt, clientId, forwardedFrom
    }

    /// Bulletproof decode: only `id` is required (tolerant of Int-or-String).
    /// Every other field soft-decodes — one bad/missing/odd-typed field can
    /// never throw and blank the whole message (and, with per-row decoding,
    /// the whole conversation).
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id               = ChatDecode.intID(c, .id)
        sender           = try? c.decodeIfPresent(ChatUser.self, forKey: .sender)
        text             = ChatDecode.string(c, .text) ?? ""
        imageUrl         = ChatDecode.string(c, .imageUrl)
        imageUploadUrl   = ChatDecode.string(c, .imageUploadUrl)
        attachmentUrl    = ChatDecode.string(c, .attachmentUrl)
        attachmentName   = ChatDecode.string(c, .attachmentName)
        attachmentSize   = ChatDecode.int(c, .attachmentSize)
        voiceUrl         = ChatDecode.string(c, .voiceUrl)
        voiceDuration    = ChatDecode.int(c, .voiceDuration)
        circleVideoUrl   = ChatDecode.string(c, .circleVideoUrl)
        circlePosterUrl  = ChatDecode.string(c, .circlePosterUrl)
        circleDuration   = ChatDecode.int(c, .circleDuration)
        isGif            = ChatDecode.bool(c, .isGif)
        sticker          = try? c.decodeIfPresent(Sticker.self, forKey: .sticker)
        taggedSticker    = try? c.decodeIfPresent(StickerThumb.self, forKey: .taggedSticker)
        mediaGroupId     = ChatDecode.string(c, .mediaGroupId)
        mediaGroupIndex  = ChatDecode.int(c, .mediaGroupIndex)
        album            = (try? c.decodeIfPresent([Message].self, forKey: .album)) ?? nil
        locationLat      = try? c.decodeIfPresent(FlexibleDouble.self, forKey: .locationLat)
        locationLon      = try? c.decodeIfPresent(FlexibleDouble.self, forKey: .locationLon)
        locationLabel    = ChatDecode.string(c, .locationLabel)
        locationLiveUntil = try? c.decodeIfPresent(Date.self, forKey: .locationLiveUntil)
        locationUpdatedAt = try? c.decodeIfPresent(Date.self, forKey: .locationUpdatedAt)
        adoptionAgreement = try? c.decodeIfPresent(ChatAdoptionAgreement.self, forKey: .adoptionAgreement)
        adoptionRequest   = try? c.decodeIfPresent(ChatAdoptionRequest.self, forKey: .adoptionRequest)
        reactions        = ((try? c.decodeIfPresent([Reaction].self, forKey: .reactions)) ?? nil) ?? []
        replyTo          = ChatDecode.int(c, .replyTo)
        isSystem         = ChatDecode.bool(c, .isSystem)
        isRead           = ChatDecode.bool(c, .isRead)
        isDeleted        = ChatDecode.bool(c, .isDeleted)
        editedAt         = try? c.decodeIfPresent(Date.self, forKey: .editedAt)
        readAt           = try? c.decodeIfPresent(Date.self, forKey: .readAt)
        createdAt        = try? c.decodeIfPresent(Date.self, forKey: .createdAt)
        // Server now echoes the client-minted id (set on send), so the live
        // socket / HTTP echo collapses onto its optimistic twin instead of
        // appending a duplicate bubble. CRITICAL: the backend column defaults
        // to "" so existing messages serialize client_id="" — treat empty as
        // nil, otherwise every old message shares stableKey "" and the merge
        // de-dupe + ForEach .id collapse the whole thread to a single row.
        clientId         = ChatDecode.string(c, .clientId).flatMap { $0.isEmpty ? nil : $0 }
        forwardedFrom    = try? c.decodeIfPresent(ForwardedFrom.self, forKey: .forwardedFrom)
    }
}

// MARK: - Album folding (server sends a multi-file send as ONE object)

extension Message {
    /// This row without its nested parts — what actually gets stored.
    private var albumStripped: Message {
        guard album != nil else { return self }
        var m = self
        m.album = nil
        return m
    }

    /// A folded album expanded back into its parts (tile order). A plain
    /// message expands to itself. The thread keeps ONE row per file — that's
    /// what carries each part's own id, client_id, reactions and local file,
    /// and what `albumRows` re-folds into the mosaic.
    ///
    /// The head's `media_group_id` and each part's array position are stamped
    /// onto the parts when the payload leaves them off: without a group id the
    /// mosaic would immediately split back into one-by-one bubbles, and
    /// without an index the tile order would fall back to whatever order the
    /// uploads finished in.
    var albumFlattened: [Message] {
        guard let parts = album, parts.count > 1 else { return [albumStripped] }
        let group = mediaGroupId ?? parts.compactMap(\.mediaGroupId).first
        // The array's own order IS tile order. Its positions are used unless
        // the parts already carry a full set of distinct indices of their own
        // (a folded shape whose members all sit at the column default of 0
        // would otherwise order the mosaic arbitrarily).
        let given = parts.map { $0.mediaGroupIndex ?? -1 }
        let trustGiven = !given.contains(-1) && Set(given).count == parts.count
        return parts.enumerated().map { i, part in
            var m = part.albumStripped
            if m.mediaGroupId == nil { m.mediaGroupId = group }
            if !trustGiven { m.mediaGroupIndex = i }
            return m
        }
    }

    /// The part of a folded album belonging to `clientId`. A send that the
    /// server answers idempotently (an outbox replay of an album member)
    /// comes back as the whole group folded onto its HEAD, so confirming a
    /// non-head member against the head would bind the bubble to the wrong
    /// server id. Falls back to the head when nothing matches.
    func albumPart(matching clientId: String) -> Message {
        guard let parts = album, parts.count > 1 else { return albumStripped }
        return (parts.first { $0.clientId == clientId } ?? parts[0]).albumStripped
    }
}

extension Array where Element == Message {
    /// Expand every folded album in a fetched page into its loose parts.
    var albumsExpanded: [Message] { flatMap(\.albumFlattened) }

    /// The parts of one album in TILE order — the order the files were picked
    /// in, not the order their uploads happened to finish.
    ///
    /// `media_group_index` only orders the group when the parts actually carry
    /// different ones: a locally-stamped batch does, and so does a multi-file
    /// send the server split itself. One-request-per-file (what a phone does)
    /// leaves every part at the column default of 0, and then the only order
    /// that exists is creation order — server `created_at` then row id, which
    /// is upload order and, because uploads are serialized, pick order.
    var albumOrdered: [Message] {
        let indices = map { $0.mediaGroupIndex ?? 0 }
        if Set(indices).count == count {
            return sorted { ($0.mediaGroupIndex ?? 0) < ($1.mediaGroupIndex ?? 0) }
        }
        return sorted {
            let ca = $0.createdAt ?? .distantPast, cb = $1.createdAt ?? .distantPast
            return ca != cb ? ca < cb : $0.id < $1.id
        }
    }
}

// MARK: - Message derived helpers

extension Message {
    enum Kind { case text, image, video, voice, circle, file, location, sticker, system, adoption }

    /// Mirrors the RN discriminator order. A video rides the generic
    /// `attachment` field (the backend has no video field), so an attachment
    /// whose extension/mime sniffs as video renders as an inline video bubble
    /// distinct from the round circle.
    var kind: Kind {
        if isSystem == true || adoptionAgreement != nil || adoptionRequest != nil { return .adoption }
        if sticker != nil { return .sticker }
        if circleVideoUrl != nil { return .circle }
        if voiceUrl != nil { return .voice }
        if displayImageURLString != nil { return .image }
        if attachmentUrl != nil { return isVideoAttachment ? .video : .file }
        if locationLat != nil { return .location }
        return .text
    }

    /// True when the attachment looks like a playable video (by extension on
    /// the URL or the attachment name) — mirrors RN `isVideoAttachment`.
    var isVideoAttachment: Bool {
        let exts: Set<String> = ["mp4", "m4v", "mov", "webm", "avi", "mkv", "3gp"]
        if let name = attachmentName,
           exts.contains((name as NSString).pathExtension.lowercased()) { return true }
        if let url = attachmentURL,
           exts.contains(url.pathExtension.lowercased()) { return true }
        return false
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
    var circlePosterURL: URL? { circlePosterUrl.flatMap(URL.init(string:)) }
    var attachmentURL: URL? { attachmentUrl.flatMap(URL.init(string:)) }

    var isEdited: Bool { editedAt != nil }

    /// A stable identity for de-dupe + SwiftUI: a real (positive) server
    /// id once confirmed, else the optimistic client id.
    var stableKey: String {
        if let c = clientId, !c.isEmpty { return c }
        return "srv-\(id)"
    }

    /// Short preview for the conversation list / reply quote.
    @MainActor var previewText: String {
        if isDeleted == true { return t("chatList.deleted", "Сообщение удалено") }
        switch kind {
        case .sticker:  return t("chatDetail.previewSticker", "🐾 Стикер")
        case .image:    return text.isEmpty ? t("chatDetail.previewPhoto", "📷 Фото") : text
        case .video:    return text.isEmpty ? t("chatDetail.previewVideo", "📹 Видео") : text
        case .voice:    return t("chatDetail.previewVoice", "🎙 Голосовое сообщение")
        case .circle:   return t("chatDetail.previewCircle", "🎥 Кружок")
        case .file:     return "📎 " + (attachmentName ?? t("chatDetail.fileLabel", "Файл"))
        case .location: return "📍 " + (locationLabel ?? t("attachment.location", "Локация"))
        default:        return text
        }
    }
}

// MARK: - Conversation

struct Conversation: Codable, Identifiable, Equatable, Hashable {
    let id: Int
    var otherUser: ChatUser? = nil
    var animal: AnimalAnchor? = nil
    var lastMessage: Message? = nil
    var unreadCount: Int = 0
    var isGroup: Bool = false
    /// Staff-only group channel for the Работа mini-app.
    var isStaffChannel: Bool = false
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
    /// Telegram "restrict saving" — when true the server refuses to forward
    /// this chat's messages and the app hides the Forward action.
    var forwardingDisabled: Bool = false
    var createdAt: Date? = nil
    var updatedAt: Date? = nil

    struct AnimalAnchor: Codable, Equatable, Hashable {
        let id: Int
        var slug: String? = nil
        var title: String? = nil
        var ownerId: Int? = nil
        var status: String? = nil

        private enum CodingKeys: String, CodingKey { case id, slug, title, ownerId, status }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id      = ChatDecode.intID(c, .id)
            slug    = ChatDecode.string(c, .slug)
            title   = ChatDecode.string(c, .title)
            ownerId = ChatDecode.int(c, .ownerId)
            status  = ChatDecode.string(c, .status)
        }
    }

    init(id: Int) { self.id = id }

    private enum CodingKeys: String, CodingKey {
        case id, otherUser, animal, lastMessage, unreadCount, isGroup, isStaffChannel, title,
             avatarUrl, participants, isRequest, requestInitiator, pinnedMessage,
             pinnedMessages, isPinnedForMe, isSavedMessages, personalWallpaperUrl,
             globalWallpaperUrl, globalWallpaperCaption, globalWallpaperStatus,
             globalWallpaperProposedById, createdById, isSpam, forwardingDisabled,
             createdAt, updatedAt
    }

    /// Bulletproof decode: only `id` is required (tolerant of Int-or-String).
    /// Every other field soft-decodes so a single odd field never blanks the
    /// row — and, decoded per-row, never blanks the whole chat list.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id                = ChatDecode.intID(c, .id)
        otherUser         = try? c.decodeIfPresent(ChatUser.self, forKey: .otherUser)
        animal            = try? c.decodeIfPresent(AnimalAnchor.self, forKey: .animal)
        lastMessage       = try? c.decodeIfPresent(Message.self, forKey: .lastMessage)
        unreadCount       = ChatDecode.int(c, .unreadCount) ?? 0
        isGroup           = ChatDecode.bool(c, .isGroup) ?? false
        isStaffChannel    = ChatDecode.bool(c, .isStaffChannel) ?? false
        title             = ChatDecode.string(c, .title)
        avatarUrl         = ChatDecode.string(c, .avatarUrl)
        participants      = ((try? c.decodeIfPresent([ChatUser].self, forKey: .participants)) ?? nil) ?? []
        isRequest         = ChatDecode.bool(c, .isRequest) ?? false
        requestInitiator  = ChatDecode.int(c, .requestInitiator)
        pinnedMessage     = try? c.decodeIfPresent(Message.self, forKey: .pinnedMessage)
        pinnedMessages    = ((try? c.decodeIfPresent([Message].self, forKey: .pinnedMessages)) ?? nil) ?? []
        isPinnedForMe     = ChatDecode.bool(c, .isPinnedForMe) ?? false
        isSavedMessages   = ChatDecode.bool(c, .isSavedMessages) ?? false
        personalWallpaperUrl   = ChatDecode.string(c, .personalWallpaperUrl)
        globalWallpaperUrl     = ChatDecode.string(c, .globalWallpaperUrl)
        globalWallpaperCaption = ChatDecode.string(c, .globalWallpaperCaption)
        globalWallpaperStatus  = ChatDecode.string(c, .globalWallpaperStatus)
        globalWallpaperProposedById = ChatDecode.int(c, .globalWallpaperProposedById)
        createdById       = ChatDecode.int(c, .createdById)
        isSpam            = ChatDecode.bool(c, .isSpam)
        forwardingDisabled = ChatDecode.bool(c, .forwardingDisabled) ?? false
        createdAt         = try? c.decodeIfPresent(Date.self, forKey: .createdAt)
        updatedAt         = try? c.decodeIfPresent(Date.self, forKey: .updatedAt)
    }

    /// Identity-only hashing so a `Conversation` can be a navigation value
    /// (it embeds `Message`, which isn't Hashable). `Equatable` stays
    /// synthesized (full-field) so `@Published` change-detection still
    /// fires when the title / pins / last message mutate.
    func hash(into hasher: inout Hasher) { hasher.combine(id) }

    var avatarURL: URL? {
        if isGroup { return avatarUrl.flatMap(URL.init(string:)) }
        return otherUser?.avatarURL
    }

    /// The row title: group title, or the peer's name.
    @MainActor var displayTitle: String {
        if isSavedMessages { return t("chatList.savedTitle", "Сохранённые сообщения") }
        if isGroup { return title?.isEmpty == false ? title! : t("chatDetail.groupFallback", "Группа") }
        return otherUser?.name ?? t("tabs.chat", "Чат")
    }

    /// One-line subtitle for the chat list.
    @MainActor var subtitle: String {
        if let a = animal, let animalTitle = a.title, !animalTitle.isEmpty { return animalTitle }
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

// MARK: - Tolerant list envelope

/// Decodes a list endpoint that may arrive either as a bare JSON array
/// `[ … ]` OR wrapped in DRF's PageNumberPagination envelope
/// `{count, next, previous, results: [ … ]}`. Mirrors the RN
/// `data.results ?? data` shim.
///
/// Crucially, rows are decoded ONE AT A TIME: a single malformed row is
/// skipped instead of failing the entire payload — so one bad chat can
/// never blank the whole list. (`Conversation`/`Message` are already
/// bulletproof per-field, so a skip here is only the last-resort guard.)
struct TolerantList<Element: Decodable>: Decodable {
    let items: [Element]

    private enum Envelope: String, CodingKey { case results }

    init(from decoder: Decoder) throws {
        // Bare array first.
        if var unkeyed = try? decoder.unkeyedContainer() {
            self.items = TolerantList.drain(&unkeyed)
            return
        }
        // Paginated envelope: { results: [ … ] }.
        if let keyed = try? decoder.container(keyedBy: Envelope.self),
           var unkeyed = try? keyed.nestedUnkeyedContainer(forKey: .results) {
            self.items = TolerantList.drain(&unkeyed)
            return
        }
        self.items = []
    }

    private static func drain(_ unkeyed: inout UnkeyedDecodingContainer) -> [Element] {
        var out: [Element] = []
        if let n = unkeyed.count { out.reserveCapacity(n) }
        while !unkeyed.isAtEnd {
            if let row = try? unkeyed.decode(Element.self) {
                out.append(row)
            } else {
                // Skip the malformed element so the rest still decodes.
                _ = try? unkeyed.decode(AnyJunk.self)
            }
        }
        return out
    }

    /// Consumes exactly one value of unknown shape to advance the cursor
    /// past a row that failed to decode as `Element`.
    private struct AnyJunk: Decodable {
        init(from decoder: Decoder) throws {
            _ = try? decoder.singleValueContainer()
        }
    }
}
