import Foundation

/// All network calls for the Stories domain. Mirrors the RN
/// `lib/api/stories.ts` module one-for-one. Bodies encode with the
/// global `.convertToSnakeCase` strategy, so `Encodable` payloads stay
/// camelCase. The multipart create posts hit the MAIN host
/// (`useUploadHost: false`) to match the RN raw-`fetch` path.
enum StoriesAPI {
    private static var api: APIClient { .shared }

    // MARK: - Feed

    /// Stable cache key for the flat stories feed — shared by the rail,
    /// the standalone username viewer, and the cold-start read.
    static let feedCacheKey = "stories.feed"

    /// `GET /stories/` — flat feed, chronological newest-first. Persists
    /// the raw bytes under `feedCacheKey` so the rail can paint instantly
    /// from cache on next launch (cache-then-fresh, mirrors RN react-query).
    static func listStories() async throws -> [Story] {
        try await api.requestListCached("stories/", cacheKey: feedCacheKey)
    }

    /// Synchronously-readable cached feed for instant first paint. Returns
    /// nil when nothing is cached yet (cold launch).
    static func cachedStories() -> [Story]? {
        ResponseCache.shared.list(for: feedCacheKey)
    }

    /// Splice an updated story (fresh poll counts / reactions) back into the
    /// cached feed so the rail and any other cache-backed surface reflect it
    /// without a refetch — mirrors RN's `mergeStoryIntoCaches`. No-op when
    /// the story isn't in the cached feed.
    static func mergeIntoCache(_ updated: Story) {
        guard var rows = cachedStories() else { return }
        guard let idx = rows.firstIndex(where: { $0.id == updated.id }) else { return }
        rows[idx] = updated
        persist(rows)
    }

    /// Drop a deleted story from the cached feed so the rail stops showing
    /// it on next read. Mirrors the RN cache invalidation after delete.
    static func removeFromCache(storyId: Int) {
        guard var rows = cachedStories() else { return }
        let before = rows.count
        rows.removeAll { $0.id == storyId }
        if rows.count != before { persist(rows) }
    }

    /// Re-encode the rows in the SAME wire shape the cache decoder reads:
    /// snake_case keys + ISO8601-with-fractional-seconds dates. A plain
    /// JSONEncoder would emit camelCase keys and numeric dates, and the
    /// shared decoder's custom date strategy (which only parses ISO strings)
    /// would collapse every timestamp to .distantPast — corrupting the rail's
    /// recency sort. Matching the server shape makes the round-trip lossless.
    private static let cacheEncoder: JSONEncoder = {
        let e = JSONEncoder()
        e.keyEncodingStrategy = .convertToSnakeCase
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        e.dateEncodingStrategy = .custom { date, encoder in
            var c = encoder.singleValueContainer()
            try c.encode(iso.string(from: date))
        }
        return e
    }()

    /// Re-encode the rows the same shape `decodeList` reads (a bare array)
    /// and persist them under the feed key.
    private static func persist(_ rows: [Story]) {
        guard let data = try? cacheEncoder.encode(rows) else { return }
        ResponseCache.shared.store(data, for: feedCacheKey)
    }

    /// Group the flat feed by author into per-author bundles, mirroring
    /// the RN `bundleByAuthor`. Each bundle's stories are ordered oldest
    /// → newest; bundles with at least one unseen story sort above the
    /// fully-seen ones, recency winning inside each group.
    static func bundle(_ stories: [Story]) -> [StoryBundle] {
        var order: [Int] = []
        var byAuthor: [Int: StoryBundle] = [:]
        // Collapse duplicate rows from the same upload (a single post that the
        // backend / a retried upload stored more than once): one story per
        // distinct (author + media + caption) so it shows as ONE segment, not
        // three. Also dedupes the exact same story id appearing twice.
        var seenIds = Set<Int>()
        var seenSig = Set<String>()
        for s in stories {
            if s.id != 0 {
                if !seenIds.insert(s.id).inserted { continue }
            }
            let media = s.videoUrl ?? s.imageUrl ?? s.imageUrls.first ?? ""
            if !media.isEmpty {
                let sig = "\(s.author.id)|\(media)|\(s.caption)"
                if !seenSig.insert(sig).inserted { continue }
            }
            if var b = byAuthor[s.author.id] {
                b.stories.append(s)
                byAuthor[s.author.id] = b
            } else {
                order.append(s.author.id)
                byAuthor[s.author.id] = StoryBundle(author: s.author, stories: [s], allSeen: false)
            }
        }
        var bundles: [StoryBundle] = order.compactMap { byAuthor[$0] }
        for i in bundles.indices {
            // Flat feed is newest-first; reverse so the bundle plays
            // chronologically. all_seen iff EVERY story is seen.
            bundles[i].stories.reverse()
            bundles[i].allSeen = !bundles[i].stories.isEmpty
                && bundles[i].stories.allSatisfy { $0.seenByMe == true }
        }
        // Unseen bundles first; within each group, newest story wins.
        return bundles.sorted { a, b in
            if a.allSeen != b.allSeen { return !a.allSeen }
            let aT = a.stories.last?.createdAt ?? .distantPast
            let bT = b.stories.last?.createdAt ?? .distantPast
            return aT > bT
        }
    }

    // MARK: - Create / upload

    /// One image/video payload for a story upload.
    struct UploadMedia {
        var data: Data
        var filename: String
        var mime: String
    }

    struct NewStory {
        var media: UploadMedia
        var isVideo: Bool
        var kind: StoryKind = .update
        var caption: String? = nil
        var animalId: Int? = nil
        /// Extra image frames for a multi-photo carousel (up to 4).
        /// Ignored for video stories.
        var extraImages: [UploadMedia] = []
        var pollQuestion: String? = nil
        var pollOptions: [String]? = nil
        /// How long the story stays active: 24 (default) or 48.
        var durationHours: Int? = nil
    }

    /// `POST /stories/` (multipart). Mirrors RN `postStory`. The primary
    /// file is sent as `image` or `video`; extra carousel frames go in
    /// repeated `image_extra` fields. `onProgress` forwards the bytes-sent
    /// fraction (0…1) so the rail's optimistic uploading cell can fill its
    /// ring while the body streams.
    @discardableResult
    static func postStory(_ s: NewStory,
                          onProgress: (@Sendable (Double) -> Void)? = nil) async throws -> Story {
        var fields: [String: String] = ["kind": s.kind.rawValue]
        if let caption = s.caption, !caption.isEmpty { fields["caption"] = caption }
        if let animalId = s.animalId { fields["animal_id"] = String(animalId) }
        if let hours = s.durationHours { fields["duration_hours"] = String(hours) }
        if let q = s.pollQuestion, let opts = s.pollOptions, opts.count >= 2,
           let json = try? JSONSerialization.data(withJSONObject: opts),
           let str = String(data: json, encoding: .utf8) {
            fields["poll_question"] = q
            fields["poll_options"] = str
        }

        var files: [APIClient.MultipartFile] = [
            APIClient.MultipartFile(
                field: s.isVideo ? "video" : "image",
                filename: s.media.filename,
                mime: s.media.mime,
                data: s.media.data
            )
        ]
        if !s.isVideo {
            for extra in s.extraImages.prefix(4) {
                files.append(APIClient.MultipartFile(
                    field: "image_extra",
                    filename: extra.filename,
                    mime: extra.mime,
                    data: extra.data
                ))
            }
        }
        return try await api.upload("stories/", fields: fields, files: files,
                                    method: .post, useUploadHost: false,
                                    onProgress: onProgress)
    }

    // MARK: - Actions

    private struct ActionBody: Encodable {
        let action: String
        var emoji: String? = nil
        var optionIndex: Int? = nil
    }

    /// `POST /stories/<id>/action/` { action: "vote", option_index }.
    @discardableResult
    static func voteOnPoll(storyId: Int, optionIndex: Int) async throws -> Story {
        try await api.request("stories/\(storyId)/action/", method: .post,
                              body: ActionBody(action: "vote", optionIndex: optionIndex))
    }

    /// `POST /stories/<id>/action/` { action: "react", emoji }.
    @discardableResult
    static func react(storyId: Int, emoji: String) async throws -> Story {
        try await api.request("stories/\(storyId)/action/", method: .post,
                              body: ActionBody(action: "react", emoji: emoji))
    }

    /// `POST /stories/<id>/action/` { action: "seen" }. Best-effort —
    /// failures are swallowed, mirroring RN `markStorySeen`.
    static func markSeen(storyId: Int) async {
        _ = try? await api.requestData("stories/\(storyId)/action/", method: .post,
                                       body: ActionBody(action: "seen"))
    }

    /// `DELETE /stories/<id>/action/` — owner/staff only.
    static func delete(storyId: Int) async throws {
        _ = try await api.requestData("stories/\(storyId)/action/", method: .delete)
    }

    // MARK: - Viewers (owner-only)

    /// `GET /stories/<id>/viewers/` — 403 if you're not the author.
    static func fetchViewers(storyId: Int) async throws -> StoryViewersResponse {
        try await api.request("stories/\(storyId)/viewers/")
    }
}
