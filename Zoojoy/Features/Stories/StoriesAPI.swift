import Foundation

/// All network calls for the Stories domain. Mirrors the RN
/// `lib/api/stories.ts` module one-for-one. Bodies encode with the
/// global `.convertToSnakeCase` strategy, so `Encodable` payloads stay
/// camelCase. The multipart create posts hit the MAIN host
/// (`useUploadHost: false`) to match the RN raw-`fetch` path.
enum StoriesAPI {
    private static var api: APIClient { .shared }

    // MARK: - Feed

    /// `GET /stories/` — flat feed, chronological newest-first.
    static func listStories() async throws -> [Story] {
        try await api.request("stories/")
    }

    /// Group the flat feed by author into per-author bundles, mirroring
    /// the RN `bundleByAuthor`. Each bundle's stories are ordered oldest
    /// → newest; bundles with at least one unseen story sort above the
    /// fully-seen ones, recency winning inside each group.
    static func bundle(_ stories: [Story]) -> [StoryBundle] {
        var order: [Int] = []
        var byAuthor: [Int: StoryBundle] = [:]
        for s in stories {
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
    /// repeated `image_extra` fields.
    @discardableResult
    static func postStory(_ s: NewStory) async throws -> Story {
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
                                    method: .post, useUploadHost: false)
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
