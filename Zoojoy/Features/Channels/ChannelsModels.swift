import Foundation

/// Telegram-style broadcast channel. Mirrors the RN `Channel` type in
/// `lib/api/channels.ts`. Decoded with the global `.convertFromSnakeCase`
/// strategy, so properties stay camelCase with no CodingKeys.
struct Channel: Codable, Identifiable, Equatable {
    let id: Int
    var title: String = ""
    var slug: String = ""
    var description: String = ""
    var avatarUrl: String? = nil
    var coverUrl: String? = nil
    var isVerified: Bool = false
    var subscribersCount: Int = 0
    var postsCount: Int = 0
    var isSubscribed: Bool = false
    var canPost: Bool = false
    /// Linked discussion-group id, when the owner has attached one.
    var discussionGroup: Int? = nil
    var createdAt: Date? = nil

    var avatarURL: URL? { avatarUrl.flatMap(URL.init(string:)) }
    var coverURL: URL? { coverUrl.flatMap(URL.init(string:)) }

    /// First letter, used as the avatar fallback glyph.
    var initial: String { String(title.prefix(1)).uppercased() }

    /// Public share URL, matching the RN info screen.
    var shareURL: String { "https://www.zoojoy.uz/channels/\(slug)/" }

    private enum CodingKeys: String, CodingKey {
        case id, title, slug, description, avatarUrl, coverUrl
        case isVerified, subscribersCount, postsCount, isSubscribed, canPost
        case discussionGroup, createdAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = ChannelsDecode.id(c, .id)
        title = (try? c.decode(String.self, forKey: .title)) ?? ""
        slug = (try? c.decode(String.self, forKey: .slug)) ?? ""
        description = (try? c.decode(String.self, forKey: .description)) ?? ""
        avatarUrl = (try? c.decodeIfPresent(String.self, forKey: .avatarUrl)) ?? nil
        coverUrl = (try? c.decodeIfPresent(String.self, forKey: .coverUrl)) ?? nil
        isVerified = (try? c.decode(Bool.self, forKey: .isVerified)) ?? false
        subscribersCount = (try? c.decode(Int.self, forKey: .subscribersCount)) ?? 0
        postsCount = (try? c.decode(Int.self, forKey: .postsCount)) ?? 0
        isSubscribed = (try? c.decode(Bool.self, forKey: .isSubscribed)) ?? false
        canPost = (try? c.decode(Bool.self, forKey: .canPost)) ?? false
        discussionGroup = (try? c.decodeIfPresent(Int.self, forKey: .discussionGroup)) ?? nil
        createdAt = (try? c.decodeIfPresent(Date.self, forKey: .createdAt)) ?? nil
    }
}

/// Tolerant decode helpers shared by the Channels models. Mirrors the
/// bulletproof pattern in `Core/Models/User.swift`: a single field
/// arriving in an unexpected type must never fail the whole row.
enum ChannelsDecode {
    /// Decode an `id` that may arrive as an Int or a numeric String;
    /// never fatal — yields 0 when absent/garbage.
    static func id<K: CodingKey>(_ c: KeyedDecodingContainer<K>, _ key: K) -> Int {
        if let i = try? c.decode(Int.self, forKey: key) { return i }
        if let s = try? c.decode(String.self, forKey: key), let i = Int(s) { return i }
        return 0
    }
}

/// A poll attached to a channel post. Mirrors RN `ChannelPoll`.
struct ChannelPoll: Codable, Equatable {
    var question: String = ""
    var options: [Option] = []
    var totalVotes: Int = 0
    var isQuiz: Bool = false
    var isAnonymous: Bool = false
    var multiChoice: Bool = false
    var correctOption: Int? = nil
    var explanation: String = ""
    var myVotes: [Int] = []

    struct Option: Codable, Equatable, Identifiable {
        var index: Int = 0
        var label: String = ""
        var count: Int = 0
        var id: Int { index }

        private enum CodingKeys: String, CodingKey { case index, label, count }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            index = (try? c.decode(Int.self, forKey: .index)) ?? 0
            label = (try? c.decode(String.self, forKey: .label)) ?? ""
            count = (try? c.decode(Int.self, forKey: .count)) ?? 0
        }
    }

    var hasVoted: Bool { !myVotes.isEmpty }

    private enum CodingKeys: String, CodingKey {
        case question, options, totalVotes, isQuiz, isAnonymous
        case multiChoice, correctOption, explanation, myVotes
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        question = (try? c.decode(String.self, forKey: .question)) ?? ""
        options = (try? c.decode([Option].self, forKey: .options)) ?? []
        totalVotes = (try? c.decode(Int.self, forKey: .totalVotes)) ?? 0
        isQuiz = (try? c.decode(Bool.self, forKey: .isQuiz)) ?? false
        isAnonymous = (try? c.decode(Bool.self, forKey: .isAnonymous)) ?? false
        multiChoice = (try? c.decode(Bool.self, forKey: .multiChoice)) ?? false
        correctOption = (try? c.decodeIfPresent(Int.self, forKey: .correctOption)) ?? nil
        explanation = (try? c.decode(String.self, forKey: .explanation)) ?? ""
        myVotes = (try? c.decode([Int].self, forKey: .myVotes)) ?? []
    }
}

/// A single broadcast in a channel feed. Mirrors RN `ChannelPost`.
struct ChannelPost: Codable, Identifiable, Equatable {
    let id: Int
    var channelId: Int = 0
    var text: String = ""
    var imageUrl: String? = nil
    var videoUrl: String? = nil
    var audioUrl: String? = nil
    var circleVideoUrl: String? = nil
    var viewsCount: Int = 0
    var authorName: String = ""
    var createdAt: Date? = nil
    var editedAt: Date? = nil
    var poll: ChannelPoll? = nil

    var imageURL: URL? { imageUrl.flatMap(URL.init(string:)) }
    var videoURL: URL? { videoUrl.flatMap(URL.init(string:)) }
    var audioURL: URL? { audioUrl.flatMap(URL.init(string:)) }
    var circleVideoURL: URL? { circleVideoUrl.flatMap(URL.init(string:)) }

    var hasMedia: Bool {
        imageUrl != nil || videoUrl != nil || audioUrl != nil || circleVideoUrl != nil
    }

    private enum CodingKeys: String, CodingKey {
        case id, channelId, text, imageUrl, videoUrl, audioUrl, circleVideoUrl
        case viewsCount, authorName, createdAt, editedAt, poll
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = ChannelsDecode.id(c, .id)
        channelId = (try? c.decode(Int.self, forKey: .channelId)) ?? 0
        text = (try? c.decode(String.self, forKey: .text)) ?? ""
        imageUrl = (try? c.decodeIfPresent(String.self, forKey: .imageUrl)) ?? nil
        videoUrl = (try? c.decodeIfPresent(String.self, forKey: .videoUrl)) ?? nil
        audioUrl = (try? c.decodeIfPresent(String.self, forKey: .audioUrl)) ?? nil
        circleVideoUrl = (try? c.decodeIfPresent(String.self, forKey: .circleVideoUrl)) ?? nil
        viewsCount = (try? c.decode(Int.self, forKey: .viewsCount)) ?? 0
        authorName = (try? c.decode(String.self, forKey: .authorName)) ?? ""
        createdAt = (try? c.decodeIfPresent(Date.self, forKey: .createdAt)) ?? nil
        editedAt = (try? c.decodeIfPresent(Date.self, forKey: .editedAt)) ?? nil
        poll = (try? c.decodeIfPresent(ChannelPoll.self, forKey: .poll)) ?? nil
    }
}

/// A channel subscriber row, as returned by `GET /channels/<slug>/subscribers/`.
/// The backend serializes each row with `UserPublicSerializer` and injects
/// `is_owner`; the owner is always returned first.
struct ChannelSubscriber: Codable, Identifiable, Equatable {
    let id: Int
    var username: String = ""
    var displayName: String = ""
    var avatarUrl: String? = nil
    var verifiedTier: String? = nil
    var emojiStatus: String? = nil
    var emojiStatusIcon: EmojiStatusIcon? = nil
    var profileRing: String? = nil
    var isOwner: Bool = false

    struct EmojiStatusIcon: Codable, Equatable {
        var id: Int? = nil
        var slug: String? = nil
        var name: String? = nil
        var url: String? = nil
        var iconURL: URL? { url.flatMap(URL.init(string:)) }

        private enum CodingKeys: String, CodingKey { case id, slug, name, url }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = (try? c.decodeIfPresent(Int.self, forKey: .id)) ?? nil
            slug = (try? c.decodeIfPresent(String.self, forKey: .slug)) ?? nil
            name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? nil
            url = (try? c.decodeIfPresent(String.self, forKey: .url)) ?? nil
        }
    }

    var avatarURL: URL? { avatarUrl.flatMap(URL.init(string:)) }
    var name: String { displayName.isEmpty ? username : displayName }
    var hasVerifiedTick: Bool {
        guard let tier = verifiedTier else { return false }
        return tier != "none" && !tier.isEmpty
    }

    private enum CodingKeys: String, CodingKey {
        case id, username, displayName, avatarUrl, verifiedTier
        case emojiStatus, emojiStatusIcon, profileRing, isOwner
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = ChannelsDecode.id(c, .id)
        username = (try? c.decode(String.self, forKey: .username)) ?? ""
        displayName = (try? c.decode(String.self, forKey: .displayName)) ?? ""
        avatarUrl = (try? c.decodeIfPresent(String.self, forKey: .avatarUrl)) ?? nil
        verifiedTier = (try? c.decodeIfPresent(String.self, forKey: .verifiedTier)) ?? nil
        emojiStatus = (try? c.decodeIfPresent(String.self, forKey: .emojiStatus)) ?? nil
        emojiStatusIcon = (try? c.decodeIfPresent(EmojiStatusIcon.self, forKey: .emojiStatusIcon)) ?? nil
        profileRing = (try? c.decodeIfPresent(String.self, forKey: .profileRing)) ?? nil
        isOwner = (try? c.decode(Bool.self, forKey: .isOwner)) ?? false
    }
}

/// Result of toggling a subscription. Mirrors the RN `toggleSubscribe`
/// return shape.
struct SubscribeResult: Codable, Equatable {
    var isSubscribed: Bool = false
    var subscribersCount: Int = 0

    private enum CodingKeys: String, CodingKey { case isSubscribed, subscribersCount }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        isSubscribed = (try? c.decode(Bool.self, forKey: .isSubscribed)) ?? false
        subscribersCount = (try? c.decode(Int.self, forKey: .subscribersCount)) ?? 0
    }
}

/// Result of linking / creating a discussion group.
struct LinkDiscussResult: Codable, Equatable {
    var discussionGroupId: Int = 0
    var title: String = ""

    private enum CodingKeys: String, CodingKey { case discussionGroupId, title }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        discussionGroupId = (try? c.decode(Int.self, forKey: .discussionGroupId)) ?? 0
        title = (try? c.decode(String.self, forKey: .title)) ?? ""
    }
}

/// A locally-encoded media file ready for multipart upload (cover,
/// avatar, post image/video/audio/circle).
struct ChannelUploadFile {
    var field: String
    var data: Data
    var filename: String
    var mime: String

    var multipart: APIClient.MultipartFile {
        .init(field: field, filename: filename, mime: mime, data: data)
    }
}

/// Poll payload sent when composing a post. Mirrors RN `ChannelPollPayload`.
struct ChannelPollPayload {
    var question: String
    var options: [String]
    var isQuiz: Bool = false
    var multiChoice: Bool = false
    var isAnonymous: Bool = true
    var correctOption: Int? = nil
    var explanation: String = ""

    var isValid: Bool {
        !question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && options.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.count >= 2
    }
}
