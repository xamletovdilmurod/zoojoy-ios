import Foundation

/// Mirrors `lib/api/chat.ts` (plus the two reaction/sticker calls the
/// conversation screen pulls from `lib/api/stickers.ts`). Every method
/// rides the shared `APIClient.shared`, so JWT auth, single-flight token
/// refresh, and snake_case decoding all come for free.
///
/// The Django REST endpoints all live under the main API host
/// (`https://www.zoojoy.uz/api/v1`); only multipart media sends route
/// through the Cloudflare-bypass upload host via `APIClient.upload`.
enum ChatAPI {
    private static var api: APIClient { .shared }

    // MARK: - Conversations

    /// `GET /chat/conversations/` — the global DRF config paginates list
    /// views (PageNumberPagination), so this lands wrapped in a
    /// `{count, next, previous, results: [...]}` envelope.
    /// `requestListCached` persists the raw bytes under `cacheKey` (so the
    /// list paints instantly on the next cold open) and leniently decodes
    /// either a bare array OR the DRF envelope, skipping any single
    /// un-decodable row so one bad chat can't blank the whole list.
    static func listConversations(cacheKey: String = "chat.conversations") async throws -> [Conversation] {
        try await api.requestListCached("chat/conversations/", cacheKey: cacheKey)
    }

    /// `GET /chat/conversations/{id}/`. Pass `cacheKey` to persist the raw
    /// bytes so the header (title / avatar / request banner) paints
    /// instantly on the next cold open.
    static func fetchConversation(_ id: Int, cacheKey: String? = nil) async throws -> Conversation {
        if let cacheKey {
            return try await api.requestObjectCached("chat/conversations/\(id)/", cacheKey: cacheKey)
        }
        return try await api.request("chat/conversations/\(id)/")
    }

    /// `GET /chat/conversations/{id}/messages/` — bare array, oldest
    /// first (this is a plain APIView, not paginated). Fetching it also
    /// marks the peer's messages read server-side. Leniently decoded so it
    /// survives either shape and skips a single un-decodable message rather
    /// than blanking the thread.
    ///
    /// Pass `cacheKey` on a FULL load (no `afterId`/`taggedSticker`) to
    /// persist the raw bytes so the thread paints instantly on the next
    /// cold open. Incremental/tagged fetches skip the cache so they never
    /// overwrite the full-thread snapshot with a partial slice.
    ///
    /// A multi-file send arrives FOLDED (one object carrying every part), so
    /// the page is expanded back into one row per file — otherwise a refetch
    /// keeps only each album's head and the rest of the album disappears.
    static func getMessages(_ conversationId: Int,
                            afterId: Int? = nil,
                            taggedSticker: Int? = nil,
                            cacheKey: String? = nil) async throws -> [Message] {
        var query: [String: String?] = [:]
        if let afterId { query["after_id"] = String(afterId) }
        if let taggedSticker { query["tagged_sticker"] = String(taggedSticker) }
        let path = "chat/conversations/\(conversationId)/messages/"
        if let cacheKey, afterId == nil, taggedSticker == nil {
            let list: [Message] = try await api.requestListCached(path, query: query, cacheKey: cacheKey)
            return list.albumsExpanded
        }
        let list: [Message] = try await api.requestList(path, query: query)
        return list.albumsExpanded
    }

    /// Older page: the up-to-100 messages strictly OLDER than `beforeId`,
    /// returned oldest-first. Drives history scroll-up past the last 100 and
    /// the context loaded after a calendar jump.
    static func getMessagesBefore(_ conversationId: Int, beforeId: Int) async throws -> [Message] {
        let list: [Message] = try await api.requestList("chat/conversations/\(conversationId)/messages/",
                                                        query: ["before_id": String(beforeId)])
        return list.albumsExpanded
    }

    struct JumpResult: Decodable { let targetId: Int?; let results: [Message] }

    /// Jump to a date (YYYY-MM-DD): a window around the first message on/after
    /// that date, plus `targetId` to scroll to + highlight.
    static func jumpToDate(_ conversationId: Int, date: String) async throws -> JumpResult {
        try await api.request("chat/conversations/\(conversationId)/jump/?date=\(date)")
    }

    struct CalendarActivity: Decodable {
        let firstDate: String?
        let lastDate: String?
        let days: [String]
    }

    /// Calendar activity for one month (YYYY-MM): the days carrying messages
    /// (dotted/tappable) plus the conversation's overall first/last dates.
    static func getCalendar(_ conversationId: Int, month: String) async throws -> CalendarActivity {
        try await api.request("chat/conversations/\(conversationId)/calendar/?month=\(month)")
    }

    /// `GET /chat/saved/` — lazy-creates + returns the user's
    /// Saved-Messages conversation.
    static func openSavedMessages() async throws -> Conversation {
        try await api.request("chat/saved/")
    }

    // MARK: - Send (text)

    private struct SendTextBody: Encodable { let text: String; let replyTo: Int?; let clientId: String? }

    /// `POST /chat/conversations/{id}/messages/` — plain text. `clientId` is
    /// the optimistic bubble's stable id; the server stores + echoes it so the
    /// websocket/HTTP echo collapses onto the optimistic twin (no duplicate).
    static func sendMessage(_ conversationId: Int, text: String, replyTo: Int? = nil,
                            clientId: String? = nil) async throws -> Message {
        try await api.request("chat/conversations/\(conversationId)/messages/",
                              method: .post,
                              body: SendTextBody(text: text, replyTo: replyTo, clientId: clientId))
    }

    private struct ForwardBody: Encodable { let forwardFrom: Int; let clientId: String? }

    /// `POST /chat/conversations/{id}/messages/` with `forward_from` —
    /// copies an existing message (text + media by reference, no re-upload)
    /// into the target conversation. The server returns the new message so
    /// a circle video forwards as a circle, an image as an image, etc.
    static func forwardMessage(_ targetConversationId: Int, sourceMessageId: Int,
                               clientId: String? = nil) async throws -> Message {
        try await api.request("chat/conversations/\(targetConversationId)/messages/",
                              method: .post,
                              body: ForwardBody(forwardFrom: sourceMessageId, clientId: clientId))
    }

    private struct ForwardingBody: Encodable { let disabled: Bool }
    private struct ForwardingResult: Decodable { let forwardingDisabled: Bool }

    /// `POST /chat/conversations/{id}/forwarding/` — Telegram "restrict
    /// saving". While disabled, the server refuses to forward this chat's
    /// messages. Returns the resulting flag.
    @discardableResult
    static func setForwarding(_ conversationId: Int, disabled: Bool) async throws -> Bool {
        let r: ForwardingResult = try await api.request(
            "chat/conversations/\(conversationId)/forwarding/",
            method: .post, body: ForwardingBody(disabled: disabled))
        return r.forwardingDisabled
    }

    // MARK: - Shared history (public-profile "shared media")

    struct SharedHistory: Decodable {
        let conversationId: Int?
        let results: [Message]
    }

    /// `GET /chat/conversations/with-user/{userId}/shared/?filter=…` — the
    /// EXISTING 1:1 conversation's messages with a user, filtered by type for
    /// the public-profile tabs. `conversationId` is nil when never chatted.
    static func fetchSharedHistory(userId: Int, filter: String) async throws -> SharedHistory {
        try await api.request("chat/conversations/with-user/\(userId)/shared/?filter=\(filter)")
    }

    // MARK: - Send (media via multipart)

    /// `POST /chat/conversations/{id}/messages/` with an `image` part.
    static func sendImage(_ conversationId: Int,
                          imageData: Data,
                          filename: String = "photo.jpg",
                          mime: String = "image/jpeg",
                          text: String? = nil,
                          replyTo: Int? = nil,
                          mediaGroupId: String? = nil,
                          mediaGroupIndex: Int? = nil,
                          isGif: Bool = false,
                          clientId: String? = nil,
                          onProgress: (@Sendable (Double) -> Void)? = nil) async throws -> Message {
        var fields: [String: String] = [:]
        if let text, !text.isEmpty { fields["text"] = text }
        if let replyTo { fields["reply_to"] = String(replyTo) }
        if let mediaGroupId { fields["media_group_id"] = mediaGroupId }
        // Tile position. One request per file means the server has no way to
        // infer it, and today it ignores the field — the client orders the
        // mosaic itself. Sent anyway so the day it does read it, the order
        // stops depending on which upload finished first.
        if let mediaGroupIndex { fields["media_group_index"] = String(mediaGroupIndex) }
        if isGif { fields["is_gif"] = "1" }
        if let clientId, !clientId.isEmpty { fields["client_id"] = clientId }
        let file = APIClient.MultipartFile(field: "image", filename: filename, mime: mime, data: imageData)
        return try await api.upload("chat/conversations/\(conversationId)/messages/",
                                    fields: fields, files: [file], onProgress: onProgress)
    }

    /// `POST .../messages/` with an arbitrary `attachment` part.
    static func sendAttachment(_ conversationId: Int,
                               fileData: Data,
                               filename: String,
                               mime: String = "application/octet-stream",
                               text: String? = nil,
                               replyTo: Int? = nil,
                               clientId: String? = nil,
                               onProgress: (@Sendable (Double) -> Void)? = nil) async throws -> Message {
        var fields: [String: String] = [:]
        if let text, !text.isEmpty { fields["text"] = text }
        if let replyTo { fields["reply_to"] = String(replyTo) }
        if let clientId, !clientId.isEmpty { fields["client_id"] = clientId }
        let file = APIClient.MultipartFile(field: "attachment", filename: filename, mime: mime, data: fileData)
        return try await api.upload("chat/conversations/\(conversationId)/messages/",
                                    fields: fields, files: [file], onProgress: onProgress)
    }

    /// `POST .../messages/` with a video sent on the `attachment` part. The
    /// Zoojoy backend has no dedicated `video` field — videos ride the
    /// generic attachment field (matching the RN `sendMessageWithFiles`
    /// video path), and the bubble renders inline by sniffing the file
    /// extension / mime. `onProgress` drives the optimistic bubble's ring.
    static func sendVideo(_ conversationId: Int,
                          videoData: Data,
                          filename: String = "video.mp4",
                          mime: String = "video/mp4",
                          text: String? = nil,
                          replyTo: Int? = nil,
                          mediaGroupId: String? = nil,
                          mediaGroupIndex: Int? = nil,
                          clientId: String? = nil,
                          onProgress: (@Sendable (Double) -> Void)? = nil) async throws -> Message {
        var fields: [String: String] = [:]
        if let text, !text.isEmpty { fields["text"] = text }
        if let replyTo { fields["reply_to"] = String(replyTo) }
        if let mediaGroupId { fields["media_group_id"] = mediaGroupId }
        if let mediaGroupIndex { fields["media_group_index"] = String(mediaGroupIndex) }
        if let clientId, !clientId.isEmpty { fields["client_id"] = clientId }
        let file = APIClient.MultipartFile(field: "attachment", filename: filename, mime: mime, data: videoData)
        return try await api.upload("chat/conversations/\(conversationId)/messages/",
                                    fields: fields, files: [file], onProgress: onProgress)
    }

    /// `POST .../messages/` with a `voice` part. `duration` in seconds.
    static func sendVoice(_ conversationId: Int,
                          audioData: Data,
                          duration: Int,
                          replyTo: Int? = nil,
                          clientId: String? = nil,
                          onProgress: (@Sendable (Double) -> Void)? = nil) async throws -> Message {
        var fields = ["voice_duration": String(duration)]
        if let replyTo { fields["reply_to"] = String(replyTo) }
        if let clientId, !clientId.isEmpty { fields["client_id"] = clientId }
        let file = APIClient.MultipartFile(field: "voice", filename: "voice.m4a", mime: "audio/m4a", data: audioData)
        return try await api.upload("chat/conversations/\(conversationId)/messages/",
                                    fields: fields, files: [file], onProgress: onProgress)
    }

    /// `POST .../messages/` with a single `circle_video` part. The circle
    /// is recorded as ONE native mp4 (mic + video in the same file), so a
    /// single multipart send is the whole flow — `onProgress` reports the
    /// bytes-sent fraction for the optimistic round's filling ring.
    static func sendCircleVideo(_ conversationId: Int,
                                videoData: Data,
                                duration: Int,
                                replyTo: Int? = nil,
                                clientId: String? = nil,
                                onProgress: (@Sendable (Double) -> Void)? = nil) async throws -> Message {
        var fields = ["circle_duration": String(duration)]
        if let replyTo { fields["reply_to"] = String(replyTo) }
        if let clientId, !clientId.isEmpty { fields["client_id"] = clientId }
        let file = APIClient.MultipartFile(field: "circle_video", filename: "circle.mp4", mime: "video/mp4", data: videoData)
        return try await api.upload("chat/conversations/\(conversationId)/messages/",
                                    fields: fields, files: [file], onProgress: onProgress)
    }

    // MARK: - Circle: upload-during-record (segment → finalize)

    /// `POST .../circle-segments/` — one segment per camera-flip. The
    /// segments stream up progressively while/after recording; the server
    /// concats + muxes them at `circleFinalize`. `onProgress` reports this
    /// segment's bytes-sent fraction so the caller can fill the round's ring.
    @discardableResult
    static func circleSegmentUpload(_ conversationId: Int,
                                    segmentData: Data,
                                    groupToken: String,
                                    index: Int,
                                    kind: String? = nil,
                                    onProgress: (@Sendable (Double) -> Void)? = nil) async throws -> EmptyResponse {
        var fields = ["group_token": groupToken, "index": String(index)]
        let mime = kind == "audio" ? "audio/m4a" : "video/mp4"
        let name = kind == "audio" ? "audio-\(index).m4a" : "circle-\(index).mp4"
        if let kind { fields["kind"] = kind }
        let file = APIClient.MultipartFile(field: "segment_file", filename: name, mime: mime, data: segmentData)
        return try await api.upload("chat/conversations/\(conversationId)/circle-segments/",
                                    fields: fields, files: [file], onProgress: onProgress)
    }

    private struct CircleFinalizeBody: Encodable {
        let groupToken: String
        let circleDuration: String
        let replyTo: Int?
        let mediaGroupId: String?
    }

    /// `POST .../circle-finalize/` — stitch all uploaded segments into
    /// the final circle Message.
    static func circleFinalize(_ conversationId: Int,
                               groupToken: String,
                               duration: Int,
                               replyTo: Int? = nil,
                               mediaGroupId: String? = nil) async throws -> Message {
        try await api.request("chat/conversations/\(conversationId)/circle-finalize/",
                              method: .post,
                              body: CircleFinalizeBody(groupToken: groupToken,
                                                       circleDuration: String(duration),
                                                       replyTo: replyTo,
                                                       mediaGroupId: mediaGroupId))
    }

    // MARK: - Location

    private struct LocationBody: Encodable {
        let locationLat: Double
        let locationLon: Double
        let locationLabel: String?
        let liveDurationMinutes: Int?
        let replyTo: Int?
    }

    static func sendLocation(_ conversationId: Int,
                             lat: Double, lon: Double,
                             label: String? = nil,
                             liveMinutes: Int? = nil,
                             replyTo: Int? = nil) async throws -> Message {
        try await api.request("chat/conversations/\(conversationId)/messages/",
                              method: .post,
                              body: LocationBody(locationLat: lat, locationLon: lon,
                                                 locationLabel: label,
                                                 liveDurationMinutes: (liveMinutes ?? 0) > 0 ? liveMinutes : nil,
                                                 replyTo: replyTo))
    }

    private struct LatLonBody: Encodable { let lat: Double; let lon: Double }

    /// `PATCH /chat/messages/{id}/location/` — live-location heartbeat.
    static func updateMessageLocation(_ msgId: Int, lat: Double, lon: Double) async throws -> Message {
        try await api.request("chat/messages/\(msgId)/location/",
                              method: .patch, body: LatLonBody(lat: lat, lon: lon))
    }

    /// `POST /chat/messages/{id}/stop-live-location/`
    static func stopLiveLocation(_ msgId: Int) async throws {
        try await api.requestData("chat/messages/\(msgId)/stop-live-location/", method: .post)
    }

    // MARK: - Edit / delete

    private struct EditBody: Encodable { let text: String }

    /// `PATCH /chat/messages/{id}/edit/`
    static func editMessage(_ msgId: Int, text: String) async throws -> Message {
        try await api.request("chat/messages/\(msgId)/edit/", method: .patch, body: EditBody(text: text))
    }

    /// `DELETE /chat/messages/{id}/delete/`
    static func deleteMessage(_ msgId: Int) async throws {
        try await api.requestData("chat/messages/\(msgId)/delete/", method: .delete)
    }

    // MARK: - Reactions / stickers (from lib/api/stickers.ts)

    private struct ReactBody: Encodable { let emoji: String }

    /// `POST /chat/messages/{id}/react/` — toggle a reaction.
    static func reactToMessage(_ msgId: Int, emoji: String) async throws -> ReactionResult {
        try await api.request("chat/messages/\(msgId)/react/", method: .post, body: ReactBody(emoji: emoji))
    }

    private struct SendStickerBody: Encodable { let stickerId: Int; let replyTo: Int? }

    /// `POST /chat/conversations/{id}/sticker/`
    static func sendSticker(_ conversationId: Int, stickerId: Int, replyTo: Int? = nil) async throws -> Message {
        try await api.request("chat/conversations/\(conversationId)/sticker/",
                              method: .post, body: SendStickerBody(stickerId: stickerId, replyTo: replyTo))
    }

    static func listStickerPacks() async throws -> [StickerPackPreview] {
        try await api.request("stickers/packs/")
    }

    /// Moderator-uploaded animated emojis for the picker (Telegram-style).
    static func fetchAnimatedEmojis() async throws -> [AnimatedEmoji] {
        try await api.request("emojis/")
    }

    static func fetchStickerPack(_ slug: String) async throws -> StickerPackDetail {
        try await api.request("stickers/packs/\(slug)/")
    }

    // MARK: - Conversation lifecycle

    private struct AnimalSlugBody: Encodable { let animalSlug: String }

    /// `POST /chat/conversations/start/`
    static func startConversation(animalSlug: String) async throws -> Conversation {
        try await api.request("chat/conversations/start/", method: .post, body: AnimalSlugBody(animalSlug: animalSlug))
    }

    private struct StartDirectBody: Encodable { let username: String; let intro: String }

    /// `POST /chat/conversations/start-direct/`
    static func startDirect(username: String, intro: String = "") async throws -> Conversation {
        try await api.request("chat/conversations/start-direct/", method: .post,
                              body: StartDirectBody(username: username, intro: intro))
    }

    /// `POST /chat/conversations/{id}/accept/`
    static func acceptRequest(_ convoId: Int) async throws {
        try await api.requestData("chat/conversations/\(convoId)/accept/", method: .post)
    }

    /// `POST /chat/conversations/{id}/decline/`
    static func declineRequest(_ convoId: Int) async throws {
        try await api.requestData("chat/conversations/\(convoId)/decline/", method: .post)
    }

    // MARK: - Presence / typing

    /// `GET /chat/conversations/{id}/presence/`
    static func getPresence(_ conversationId: Int) async throws -> Presence {
        try await api.request("chat/conversations/\(conversationId)/presence/")
    }

    /// `POST /chat/conversations/{id}/typing/` — heartbeat (~1.5s).
    static func postTyping(_ conversationId: Int) async {
        _ = try? await api.requestData("chat/conversations/\(conversationId)/typing/", method: .post)
    }

    // MARK: - Blocking

    private struct BlockBody: Encodable { let userId: Int }

    static func blockUser(_ userId: Int) async throws {
        try await api.requestData("chat/blocked/", method: .post, body: BlockBody(userId: userId))
    }

    static func listBlockedUsers() async throws -> [ChatBlockedUser] {
        try await api.request("chat/blocked/")
    }

    static func unblockUser(_ userId: Int) async throws {
        try await api.requestData("chat/blocked/\(userId)/", method: .delete)
    }

    // MARK: - Mute (per-user, not per-conversation)

    struct MuteResult: Decodable { let muted: Bool }

    /// `POST /users/{username}/mute/` — toggles mute on the peer and
    /// returns the new state. The backend has no per-conversation mute;
    /// for a 1:1 chat we mute the other participant by username.
    @discardableResult
    static func toggleMute(username: String) async throws -> Bool {
        let r: MuteResult = try await api.request("users/\(username)/mute/", method: .post)
        return r.muted
    }

    // MARK: - Groups

    /// `POST /chat/groups/create/` (multipart so the optional avatar can ride along).
    static func createGroup(title: String,
                            memberIds: [Int],
                            avatarData: Data? = nil) async throws -> Conversation {
        let fields = ["title": title, "member_ids": memberIds.map(String.init).joined(separator: ",")]
        var files: [APIClient.MultipartFile] = []
        if let avatarData {
            files.append(.init(field: "avatar", filename: "avatar.jpg", mime: "image/jpeg", data: avatarData))
        }
        return try await api.upload("chat/groups/create/", fields: fields, files: files, useUploadHost: false)
    }

    private struct MemberIdsBody: Encodable { let memberIds: String }

    static func addGroupMembers(_ convoId: Int, memberIds: [Int]) async throws -> Conversation {
        try await api.request("chat/groups/\(convoId)/members/", method: .post,
                              body: MemberIdsBody(memberIds: memberIds.map(String.init).joined(separator: ",")))
    }

    static func leaveGroup(_ convoId: Int) async throws {
        try await api.requestData("chat/groups/\(convoId)/leave/", method: .post)
    }

    /// `GET /users/me/saved-contacts/` — member-picker source.
    static func listSavedContacts() async throws -> [SavedContact] {
        try await api.request("users/me/saved-contacts/")
    }

    // MARK: - Pins (in-chat + chat-list)

    private struct PinMessageBody: Encodable { let messageId: Int }
    struct PinnedResult: Decodable { let pinned: Bool; let messageId: Int? }

    static func pinChatMessage(_ convoId: Int, messageId: Int?) async throws -> PinnedResult {
        if let messageId {
            return try await api.request("chat/conversations/\(convoId)/pin-message/", method: .post,
                                         body: PinMessageBody(messageId: messageId))
        }
        return try await api.request("chat/conversations/\(convoId)/pin-message/", method: .post)
    }

    static func unpinChatMessage(_ convoId: Int, messageId: Int) async throws -> PinnedResult {
        try await api.request("chat/conversations/\(convoId)/unpin-message/\(messageId)/", method: .post)
    }

    /// `POST .../pin/` or `.../unpin/` — chat-list pin.
    static func pinConversation(_ convoId: Int, pinned: Bool) async throws {
        let path = pinned ? "chat/conversations/\(convoId)/pin/" : "chat/conversations/\(convoId)/unpin/"
        try await api.requestData(path, method: .post)
    }

    // MARK: - Hide / clear

    /// `DELETE /chat/conversations/{id}/hide/`
    static func hideConversation(_ convoId: Int) async throws {
        try await api.requestData("chat/conversations/\(convoId)/hide/", method: .delete)
    }

    /// Telegram "delete chat" clear-for-me: `DELETE /chat/conversations/{id}/messages/`
    /// stamps a cleared marker so every existing message drops out of THIS user's
    /// view (re-opening from contacts/search then shows nothing). Peer keeps theirs.
    static func clearHistory(_ convoId: Int) async throws {
        try await api.requestData("chat/conversations/\(convoId)/messages/", method: .delete)
    }

    /// `DELETE /chat/conversations/{id}/messages/` — clear for me.
    static func clearChatHistory(_ convoId: Int) async throws {
        try await api.requestData("chat/conversations/\(convoId)/messages/", method: .delete)
    }

    // MARK: - Misc

    private struct TagBody: Encodable { let stickerId: String }

    static func tagMessage(_ msgId: Int, stickerId: Int?) async throws -> Message {
        try await api.request("chat/messages/\(msgId)/tag/", method: .post,
                              body: TagBody(stickerId: stickerId.map(String.init) ?? ""))
    }

    private struct TransferBody: Encodable { let isFoster: String; let fosterWeeks: Int }
    struct TransferResult: Decodable { let ok: Bool; let adoptionRequestId: Int; let conversationId: Int }

    static func transferPet(_ conversationId: Int, isFoster: Bool = false, fosterWeeks: Int = 4) async throws -> TransferResult {
        try await api.request("chat/conversations/\(conversationId)/transfer-pet/", method: .post,
                              body: TransferBody(isFoster: isFoster ? "true" : "false", fosterWeeks: fosterWeeks))
    }
}
