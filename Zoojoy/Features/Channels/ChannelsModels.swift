import Foundation

/// Telegram-style broadcast channel. Mirrors the RN `Channel` type in
/// `lib/api/channels.ts`. Decoded with the global `.convertFromSnakeCase`
/// strategy, so properties stay camelCase with no CodingKeys.
struct Channel: Codable, Identifiable, Equatable {
    let id: Int
    let title: String
    let slug: String
    var description: String = ""
    let avatarUrl: String?
    let coverUrl: String?
    var isVerified: Bool = false
    var subscribersCount: Int = 0
    var postsCount: Int = 0
    var isSubscribed: Bool = false
    var canPost: Bool = false
    /// Linked discussion-group id, when the owner has attached one.
    let discussionGroup: Int?
    let createdAt: Date?

    var avatarURL: URL? { avatarUrl.flatMap(URL.init(string:)) }
    var coverURL: URL? { coverUrl.flatMap(URL.init(string:)) }

    /// First letter, used as the avatar fallback glyph.
    var initial: String { String(title.prefix(1)).uppercased() }

    /// Public share URL, matching the RN info screen.
    var shareURL: String { "https://www.zoojoy.uz/channels/\(slug)/" }
}

/// A poll attached to a channel post. Mirrors RN `ChannelPoll`.
struct ChannelPoll: Codable, Equatable {
    let question: String
    let options: [Option]
    let totalVotes: Int
    let isQuiz: Bool
    let isAnonymous: Bool
    let multiChoice: Bool
    let correctOption: Int?
    var explanation: String = ""
    var myVotes: [Int] = []

    struct Option: Codable, Equatable, Identifiable {
        let index: Int
        let label: String
        let count: Int
        var id: Int { index }
    }

    var hasVoted: Bool { !myVotes.isEmpty }
}

/// A single broadcast in a channel feed. Mirrors RN `ChannelPost`.
struct ChannelPost: Codable, Identifiable, Equatable {
    let id: Int
    let channelId: Int
    var text: String = ""
    let imageUrl: String?
    let videoUrl: String?
    let audioUrl: String?
    let circleVideoUrl: String?
    var viewsCount: Int = 0
    var authorName: String = ""
    let createdAt: Date?
    let editedAt: Date?
    var poll: ChannelPoll? = nil

    var imageURL: URL? { imageUrl.flatMap(URL.init(string:)) }
    var videoURL: URL? { videoUrl.flatMap(URL.init(string:)) }
    var audioURL: URL? { audioUrl.flatMap(URL.init(string:)) }
    var circleVideoURL: URL? { circleVideoUrl.flatMap(URL.init(string:)) }

    var hasMedia: Bool {
        imageUrl != nil || videoUrl != nil || audioUrl != nil || circleVideoUrl != nil
    }
}

/// A channel subscriber row, as returned by `GET /channels/<slug>/subscribers/`.
/// The backend serializes each row with `UserPublicSerializer` and injects
/// `is_owner`; the owner is always returned first.
struct ChannelSubscriber: Codable, Identifiable, Equatable {
    let id: Int
    let username: String
    var displayName: String = ""
    let avatarUrl: String?
    var verifiedTier: String? = nil
    var emojiStatus: String? = nil
    var emojiStatusIcon: EmojiStatusIcon? = nil
    var profileRing: String? = nil
    var isOwner: Bool = false

    struct EmojiStatusIcon: Codable, Equatable {
        let id: Int?
        let slug: String?
        let name: String?
        let url: String?
        var iconURL: URL? { url.flatMap(URL.init(string:)) }
    }

    var avatarURL: URL? { avatarUrl.flatMap(URL.init(string:)) }
    var name: String { displayName.isEmpty ? username : displayName }
    var hasVerifiedTick: Bool {
        guard let tier = verifiedTier else { return false }
        return tier != "none" && !tier.isEmpty
    }
}

/// Result of toggling a subscription. Mirrors the RN `toggleSubscribe`
/// return shape.
struct SubscribeResult: Codable, Equatable {
    let isSubscribed: Bool
    let subscribersCount: Int
}

/// Result of linking / creating a discussion group.
struct LinkDiscussResult: Codable, Equatable {
    let discussionGroupId: Int
    let title: String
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
