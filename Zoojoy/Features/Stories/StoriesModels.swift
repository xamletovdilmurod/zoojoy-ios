import Foundation

/// 24-hour ephemeral stories. Mirrors the RN `lib/api/stories.ts`
/// types one-for-one, decoded via the global `.convertFromSnakeCase`
/// strategy — so every property here is camelCase with no manual
/// CodingKeys, dates land as `Date`, and enums tolerate unknown
/// server values through a custom `init(from:)`.

/// What the story is "about". Drives the ring gradient on the rail.
enum StoryKind: String, Codable {
    case update, adoption, memory, help

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = StoryKind(rawValue: raw) ?? .update
    }
}

/// The story's author, as embedded in each story object.
struct StoryAuthor: Codable, Identifiable, Equatable {
    let id: Int
    let username: String
    let displayName: String
    let avatarUrl: String?
    var verifiedTier: String? = nil

    var avatarURL: URL? { avatarUrl.flatMap(URL.init(string:)) }
    /// Name shown on the rail / viewer chrome.
    var name: String { displayName.isEmpty ? username : displayName }
    /// Single-letter fallback for the avatar placeholder.
    var initial: String { String(name.first ?? "?").uppercased() }
}

/// One emoji reaction bucket attached to a story.
struct StoryReaction: Codable, Equatable {
    let emoji: String
    let count: Int
    let mine: Bool
}

/// An optional poll attached to a story.
struct StoryPoll: Codable, Equatable {
    let question: String
    let options: [Option]
    let totalVotes: Int
    /// Index the requesting user voted for, or -1 if not voted.
    let myVote: Int

    struct Option: Codable, Equatable, Identifiable {
        let index: Int
        let label: String
        let count: Int
        var id: Int { index }
    }
}

/// The animal a story is anchored to, when present.
struct StoryAnimalRef: Codable, Equatable {
    let id: Int
    let slug: String
    let title: String
}

/// A single ephemeral story — one frame (or carousel / video) by one
/// author. Maps to `stories.Story` on the backend.
struct Story: Codable, Identifiable, Equatable {
    let id: Int
    let author: StoryAuthor
    let kind: StoryKind
    let imageUrl: String?
    /// Full ordered list of frames for a multi-photo (carousel) story.
    /// Primary `imageUrl` is always `imageUrls[0]`. Empty for videos.
    var imageUrls: [String] = []
    let videoUrl: String?
    var caption: String = ""
    var animal: StoryAnimalRef? = nil
    var reactions: [StoryReaction] = []
    var viewsCount: Int = 0
    var secondsLeft: Int = 0
    var poll: StoryPoll? = nil
    /// True when the requesting user has already viewed this story.
    /// Drives the Instagram-style ring tint on the rail.
    var seenByMe: Bool? = nil
    let createdAt: Date
    let expiresAt: Date

    var videoURL: URL? { videoUrl.flatMap(URL.init(string:)) }
    var primaryImageURL: URL? { imageUrl.flatMap(URL.init(string:)) }

    /// Ordered frame URLs for the viewer. Falls back to `imageUrl`
    /// for the single-photo case so older payloads keep working.
    var frameURLs: [URL] {
        let raw = imageUrls.isEmpty ? (imageUrl.map { [$0] } ?? []) : imageUrls
        return raw.compactMap(URL.init(string:))
    }

    var isVideo: Bool { videoUrl?.isEmpty == false }
}

/// Per-author bundle as the rail / viewer renders it. Built client-
/// side from the flat `GET /stories/` feed by `StoriesAPI.bundle`.
struct StoryBundle: Identifiable, Equatable {
    let author: StoryAuthor
    /// Oldest → newest, so progress bars play chronologically.
    var stories: [Story]
    /// True iff every story in the bundle is seen by the viewer.
    /// Drives the muted "all seen" ring tint.
    var allSeen: Bool

    var id: Int { author.id }
    /// The newest story — drives the ring's kind gradient.
    var primary: Story? { stories.last }
}

// MARK: - Story viewers ("Кто посмотрел" sheet)

/// One row in the owner-only viewers sheet.
struct StoryViewer: Codable, Identifiable, Equatable {
    let id: Int
    let username: String
    let displayName: String
    let avatarUrl: String?
    let viewedAt: Date
    /// Latest emoji this viewer reacted with — nil if they only viewed.
    var reaction: String? = nil

    var avatarURL: URL? { avatarUrl.flatMap(URL.init(string:)) }
    var name: String { displayName.isEmpty ? username : displayName }
}

/// One emoji bucket in the viewers sheet, with a small avatar pile.
struct StoryReactionBucket: Codable, Equatable, Identifiable {
    let emoji: String
    let count: Int
    /// First few avatar URLs of users who reacted with this emoji.
    var avatars: [String] = []
    var id: String { emoji }
}

/// Owner-only `GET /stories/<id>/viewers/` response.
struct StoryViewersResponse: Codable, Equatable {
    let storyId: Int
    let viewsCount: Int
    /// Distinct users who reacted at least once.
    var reactionsCount: Int = 0
    var reactions: [StoryReactionBucket] = []
    /// Activity heatmap oldest → newest bucket (length ≤ 8).
    var sparkline: [Int] = []
    var sparklineBucketHours: Int = 1
    var viewers: [StoryViewer] = []
}
