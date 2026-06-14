import Foundation

/// 24-hour ephemeral stories. Mirrors the RN `lib/api/stories.ts`
/// types one-for-one, decoded via the global `.convertFromSnakeCase`
/// strategy — so every property here is camelCase with no manual
/// CodingKeys, dates land as `Date`, and enums tolerate unknown
/// server values.
///
/// DECODING CONTRACT (mirrors Core/Models/User.swift): every model the
/// rail / viewer touches has a hand-written `init(from:)` that can NEVER
/// throw on a single field. A `keyNotFound` / type-mismatch on one
/// property must never collapse the whole feed — a thrown decode here
/// would surface as "не удалось обработать ответ сервера" and blank the
/// rail. So: ids are Int-or-String tolerant, every other field is
/// soft-decoded with `try?` and a sane default.

/// Decode an `id`-style field that the server may send as Int or as a
/// numeric String. Yields 0 when absent/garbage — never throws.
private func storyDecodeID<K: CodingKey>(_ c: KeyedDecodingContainer<K>, _ key: K) -> Int {
    if let i = try? c.decodeIfPresent(Int.self, forKey: key) { return i }
    if let s = try? c.decodeIfPresent(String.self, forKey: key), let i = Int(s) { return i }
    return 0
}

/// Decode a string field tolerantly — String, or a coerced number,
/// else `nil`. Never throws.
private func storyDecodeStr<K: CodingKey>(_ c: KeyedDecodingContainer<K>, _ key: K) -> String? {
    if let s = try? c.decodeIfPresent(String.self, forKey: key) { return s }
    if let i = try? c.decodeIfPresent(Int.self, forKey: key) { return String(i) }
    if let d = try? c.decodeIfPresent(Double.self, forKey: key) { return String(d) }
    return nil
}

/// What the story is "about". Drives the ring gradient on the rail.
enum StoryKind: String, Codable {
    case update, adoption, memory, help

    init(from decoder: Decoder) throws {
        let raw = (try? decoder.singleValueContainer().decode(String.self)) ?? ""
        self = StoryKind(rawValue: raw) ?? .update
    }
}

/// The story's author, as embedded in each story object.
struct StoryAuthor: Codable, Identifiable, Equatable {
    var id: Int = 0
    var username: String = ""
    var displayName: String = ""
    var avatarUrl: String? = nil
    var verifiedTier: String? = nil

    var avatarURL: URL? { avatarUrl.flatMap(URL.init(string:)) }
    /// Name shown on the rail / viewer chrome.
    var name: String { displayName.isEmpty ? (username.isEmpty ? "Пользователь" : username) : displayName }
    /// Single-letter fallback for the avatar placeholder.
    var initial: String { String(name.first ?? "?").uppercased() }

    init() {}

    private enum CodingKeys: String, CodingKey {
        case id, username, displayName, avatarUrl, verifiedTier
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = storyDecodeID(c, .id)
        username = storyDecodeStr(c, .username) ?? ""
        displayName = storyDecodeStr(c, .displayName) ?? ""
        avatarUrl = storyDecodeStr(c, .avatarUrl)
        verifiedTier = storyDecodeStr(c, .verifiedTier)
    }
}

/// One emoji reaction bucket attached to a story.
struct StoryReaction: Codable, Equatable {
    var emoji: String = ""
    var count: Int = 0
    var mine: Bool = false

    private enum CodingKeys: String, CodingKey { case emoji, count, mine }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        emoji = storyDecodeStr(c, .emoji) ?? ""
        count = (try? c.decodeIfPresent(Int.self, forKey: .count)) ?? 0
        mine = (try? c.decodeIfPresent(Bool.self, forKey: .mine)) ?? false
    }
}

/// An optional poll attached to a story.
struct StoryPoll: Codable, Equatable {
    var question: String = ""
    var options: [Option] = []
    var totalVotes: Int = 0
    /// Index the requesting user voted for, or -1 if not voted.
    var myVote: Int = -1

    private enum CodingKeys: String, CodingKey {
        case question, options, totalVotes, myVote
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        question = storyDecodeStr(c, .question) ?? ""
        options = (try? c.decodeIfPresent([Option].self, forKey: .options)) ?? []
        totalVotes = (try? c.decodeIfPresent(Int.self, forKey: .totalVotes)) ?? 0
        myVote = (try? c.decodeIfPresent(Int.self, forKey: .myVote)) ?? -1
    }

    struct Option: Codable, Equatable, Identifiable {
        var index: Int = 0
        var label: String = ""
        var count: Int = 0
        var id: Int { index }

        private enum CodingKeys: String, CodingKey { case index, label, count }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            index = (try? c.decodeIfPresent(Int.self, forKey: .index)) ?? 0
            label = storyDecodeStr(c, .label) ?? ""
            count = (try? c.decodeIfPresent(Int.self, forKey: .count)) ?? 0
        }
    }
}

/// The animal a story is anchored to, when present.
struct StoryAnimalRef: Codable, Equatable {
    var id: Int = 0
    var slug: String = ""
    var title: String = ""

    private enum CodingKeys: String, CodingKey { case id, slug, title }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = storyDecodeID(c, .id)
        slug = storyDecodeStr(c, .slug) ?? ""
        title = storyDecodeStr(c, .title) ?? ""
    }
}

/// A single ephemeral story — one frame (or carousel / video) by one
/// author. Maps to `stories.Story` on the backend.
struct Story: Codable, Identifiable, Equatable {
    var id: Int = 0
    var author: StoryAuthor = StoryAuthor()
    var kind: StoryKind = .update
    var imageUrl: String? = nil
    /// Full ordered list of frames for a multi-photo (carousel) story.
    /// Primary `imageUrl` is always `imageUrls[0]`. Empty for videos.
    var imageUrls: [String] = []
    var videoUrl: String? = nil
    var caption: String = ""
    var animal: StoryAnimalRef? = nil
    var reactions: [StoryReaction] = []
    var viewsCount: Int = 0
    var secondsLeft: Int = 0
    var poll: StoryPoll? = nil
    /// True when the requesting user has already viewed this story.
    /// Drives the Instagram-style ring tint on the rail.
    var seenByMe: Bool? = nil
    var createdAt: Date = .distantPast
    var expiresAt: Date = .distantPast

    var videoURL: URL? { videoUrl.flatMap(URL.init(string:)) }
    var primaryImageURL: URL? { imageUrl.flatMap(URL.init(string:)) }

    /// Ordered frame URLs for the viewer. Falls back to `imageUrl`
    /// for the single-photo case so older payloads keep working.
    var frameURLs: [URL] {
        let raw = imageUrls.isEmpty ? (imageUrl.map { [$0] } ?? []) : imageUrls
        return raw.compactMap(URL.init(string:))
    }

    var isVideo: Bool { videoUrl?.isEmpty == false }

    private enum CodingKeys: String, CodingKey {
        case id, author, kind, imageUrl, imageUrls, videoUrl, caption,
             animal, reactions, viewsCount, secondsLeft, poll, seenByMe,
             createdAt, expiresAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = storyDecodeID(c, .id)
        // author / kind have their own non-throwing decoders, but a
        // wholly-missing key would still throw from decode(_:) — fall
        // back to an empty author / .update so the row still renders.
        author = (try? c.decodeIfPresent(StoryAuthor.self, forKey: .author)) ?? StoryAuthor()
        kind = (try? c.decodeIfPresent(StoryKind.self, forKey: .kind)) ?? .update
        imageUrl = storyDecodeStr(c, .imageUrl)
        imageUrls = (try? c.decodeIfPresent([String].self, forKey: .imageUrls)) ?? []
        videoUrl = storyDecodeStr(c, .videoUrl)
        caption = storyDecodeStr(c, .caption) ?? ""
        animal = (try? c.decodeIfPresent(StoryAnimalRef.self, forKey: .animal)) ?? nil
        reactions = (try? c.decodeIfPresent([StoryReaction].self, forKey: .reactions)) ?? []
        viewsCount = (try? c.decodeIfPresent(Int.self, forKey: .viewsCount)) ?? 0
        secondsLeft = (try? c.decodeIfPresent(Int.self, forKey: .secondsLeft)) ?? 0
        poll = (try? c.decodeIfPresent(StoryPoll.self, forKey: .poll)) ?? nil
        seenByMe = (try? c.decodeIfPresent(Bool.self, forKey: .seenByMe)) ?? nil
        // Dates already decode non-throwing to .distantPast via the
        // shared custom strategy when present; guard the missing-key case.
        createdAt = (try? c.decodeIfPresent(Date.self, forKey: .createdAt)) ?? .distantPast
        expiresAt = (try? c.decodeIfPresent(Date.self, forKey: .expiresAt)) ?? .distantPast
    }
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
    var id: Int = 0
    var username: String = ""
    var displayName: String = ""
    var avatarUrl: String? = nil
    var viewedAt: Date = .distantPast
    /// Latest emoji this viewer reacted with — nil if they only viewed.
    var reaction: String? = nil

    var avatarURL: URL? { avatarUrl.flatMap(URL.init(string:)) }
    var name: String { displayName.isEmpty ? (username.isEmpty ? "Пользователь" : username) : displayName }

    private enum CodingKeys: String, CodingKey {
        case id, username, displayName, avatarUrl, viewedAt, reaction
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = storyDecodeID(c, .id)
        username = storyDecodeStr(c, .username) ?? ""
        displayName = storyDecodeStr(c, .displayName) ?? ""
        avatarUrl = storyDecodeStr(c, .avatarUrl)
        viewedAt = (try? c.decodeIfPresent(Date.self, forKey: .viewedAt)) ?? .distantPast
        reaction = storyDecodeStr(c, .reaction)
    }
}

/// One emoji bucket in the viewers sheet, with a small avatar pile.
struct StoryReactionBucket: Codable, Equatable, Identifiable {
    var emoji: String = ""
    var count: Int = 0
    /// First few avatar URLs of users who reacted with this emoji.
    var avatars: [String] = []
    var id: String { emoji }

    private enum CodingKeys: String, CodingKey { case emoji, count, avatars }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        emoji = storyDecodeStr(c, .emoji) ?? ""
        count = (try? c.decodeIfPresent(Int.self, forKey: .count)) ?? 0
        avatars = (try? c.decodeIfPresent([String].self, forKey: .avatars)) ?? []
    }
}

/// Owner-only `GET /stories/<id>/viewers/` response.
struct StoryViewersResponse: Codable, Equatable {
    var storyId: Int = 0
    var viewsCount: Int = 0
    /// Distinct users who reacted at least once.
    var reactionsCount: Int = 0
    var reactions: [StoryReactionBucket] = []
    /// Activity heatmap oldest → newest bucket (length ≤ 8).
    var sparkline: [Int] = []
    var sparklineBucketHours: Int = 1
    var viewers: [StoryViewer] = []

    private enum CodingKeys: String, CodingKey {
        case storyId, viewsCount, reactionsCount, reactions,
             sparkline, sparklineBucketHours, viewers
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        storyId = storyDecodeID(c, .storyId)
        viewsCount = (try? c.decodeIfPresent(Int.self, forKey: .viewsCount)) ?? 0
        reactionsCount = (try? c.decodeIfPresent(Int.self, forKey: .reactionsCount)) ?? 0
        reactions = (try? c.decodeIfPresent([StoryReactionBucket].self, forKey: .reactions)) ?? []
        sparkline = (try? c.decodeIfPresent([Int].self, forKey: .sparkline)) ?? []
        sparklineBucketHours = (try? c.decodeIfPresent(Int.self, forKey: .sparklineBucketHours)) ?? 1
        viewers = (try? c.decodeIfPresent([StoryViewer].self, forKey: .viewers)) ?? []
    }
}
