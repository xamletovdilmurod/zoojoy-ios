import Foundation

/// All network calls for the Channels (broadcast) domain. Mirrors the RN
/// `lib/api/channels.ts` module one-for-one. Bodies are encoded with the
/// global `.convertToSnakeCase` strategy, so `Encodable` payloads stay
/// camelCase.
///
/// Multipart create/edit/post uploads route through the dedicated upload
/// host (`useUploadHost: true`), matching the RN `uploadApi` instance the
/// channel `FormData` posts go through.
enum ChannelsAPI {
    private static var api: APIClient { .shared }

    // MARK: - Channels

    static func listChannels() async throws -> [Channel] {
        try await api.request("channels/")
    }

    static func fetchChannel(slug: String) async throws -> Channel {
        try await api.request("channels/\(esc(slug))/")
    }

    static func fetchChannelPosts(slug: String) async throws -> [ChannelPost] {
        // The endpoint returns either a bare array or a DRF page wrapper;
        // try the array first and fall back to `.results`.
        do {
            return try await api.request("channels/\(esc(slug))/posts/")
        } catch APIError.decoding {
            let page: Paginated<ChannelPost> = try await api.request("channels/\(esc(slug))/posts/")
            return page.results
        }
    }

    @discardableResult
    static func toggleSubscribe(slug: String) async throws -> SubscribeResult {
        try await api.request("channels/\(esc(slug))/subscribe/", method: .post)
    }

    static func fetchChannelSubscribers(slug: String) async throws -> [ChannelSubscriber] {
        do {
            return try await api.request("channels/\(esc(slug))/subscribers/")
        } catch APIError.decoding {
            let page: Paginated<ChannelSubscriber> = try await api.request("channels/\(esc(slug))/subscribers/")
            return page.results
        }
    }

    // MARK: - Create / edit channel

    struct ChannelInput {
        var title: String
        var description: String = ""
        var avatar: ChannelUploadFile? = nil
        var cover: ChannelUploadFile? = nil
    }

    static func createChannel(_ input: ChannelInput) async throws -> Channel {
        var fields: [String: String] = ["title": input.title]
        if !input.description.isEmpty { fields["description"] = input.description }
        var files: [APIClient.MultipartFile] = []
        if let a = input.avatar { files.append(a.multipart) }
        if let c = input.cover { files.append(c.multipart) }
        return try await api.upload("channels/create/", fields: fields, files: files, method: .post)
    }

    /// PATCH /channels/<slug>/edit/ — every field is optional. `nil`
    /// title/description means "leave unchanged"; an empty string is sent
    /// through (mirrors the RN `!== undefined` check).
    static func updateChannel(
        slug: String,
        title: String? = nil,
        description: String? = nil,
        avatar: ChannelUploadFile? = nil,
        cover: ChannelUploadFile? = nil
    ) async throws -> Channel {
        var fields: [String: String] = [:]
        if let title { fields["title"] = title }
        if let description { fields["description"] = description }
        var files: [APIClient.MultipartFile] = []
        if let avatar { files.append(avatar.multipart) }
        if let cover { files.append(cover.multipart) }
        return try await api.upload("channels/\(esc(slug))/edit/", fields: fields, files: files, method: .patch)
    }

    // MARK: - Posts

    /// POST /channels/<slug>/posts/create/ — text + optional media + poll.
    /// Files are sent under the RN field names: image / video / audio /
    /// circle_video.
    static func createChannelPost(
        slug: String,
        text: String,
        media: [ChannelUploadFile] = [],
        poll: ChannelPollPayload? = nil
    ) async throws -> ChannelPost {
        var fields: [String: String] = [:]
        if !text.isEmpty { fields["text"] = text }
        if let poll, poll.isValid {
            let opts = poll.options.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            fields["poll_question"] = poll.question
            if let json = try? JSONEncoder().encode(opts), let s = String(data: json, encoding: .utf8) {
                fields["poll_options"] = s
            }
            if poll.isQuiz { fields["poll_is_quiz"] = "true" }
            if poll.multiChoice { fields["poll_multi_choice"] = "true" }
            if poll.isAnonymous == false { fields["poll_is_anonymous"] = "false" }
            if let correct = poll.correctOption { fields["poll_correct_option"] = String(correct) }
            if !poll.explanation.isEmpty { fields["poll_explanation"] = poll.explanation }
        }
        return try await api.upload("channels/\(esc(slug))/posts/create/",
                                    fields: fields, files: media.map(\.multipart), method: .post)
    }

    @discardableResult
    static func editChannelPost(slug: String, postId: Int, text: String) async throws -> ChannelPost {
        struct Body: Encodable { let text: String }
        return try await api.request("channels/\(esc(slug))/posts/\(postId)/",
                                     method: .patch, body: Body(text: text))
    }

    static func deleteChannelPost(slug: String, postId: Int) async throws {
        _ = try await api.requestData("channels/\(esc(slug))/posts/\(postId)/", method: .delete)
    }

    /// Vote on a post poll. Single index → `option_index`; multiple →
    /// `option_indices`. Mirrors the RN `voteChannelPoll`.
    @discardableResult
    static func voteChannelPoll(slug: String, postId: Int, options: [Int]) async throws -> ChannelPost {
        let path = "channels/\(esc(slug))/posts/\(postId)/poll/vote/"
        if options.count == 1 {
            struct Body: Encodable { let optionIndex: Int }
            return try await api.request(path, method: .post, body: Body(optionIndex: options[0]))
        }
        struct Body: Encodable { let optionIndices: [Int] }
        return try await api.request(path, method: .post, body: Body(optionIndices: options))
    }

    // MARK: - Discussion group

    @discardableResult
    static func linkDiscussGroup(slug: String, groupId: Int? = nil) async throws -> LinkDiscussResult {
        struct Body: Encodable { let groupId: Int }
        if let groupId {
            return try await api.request("channels/\(esc(slug))/link-discuss/", method: .post,
                                         body: Body(groupId: groupId))
        }
        return try await api.request("channels/\(esc(slug))/link-discuss/", method: .post)
    }

    // MARK: - Helpers

    private static func esc(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? s
    }
}
