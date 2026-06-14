import Foundation

/// Stable ResponseCache keys for the Profile domain. Each list/detail
/// screen reads its cached bytes synchronously on appear (instant paint)
/// then overwrites with a fresh fetch.
enum ProfileCacheKey {
    static let me = "profile.me"
    static let devices = "devices.list"
    static let blocked = "blocked.list"
    static let premiumRequest = "premium.request"
    static let pawsMe = "paws.me"
    static let pawsHistory = "paws.history"
    static let emojiStatuses = "emoji.statuses"
}

/// All network calls for the Profile / Settings / Security / Premium /
/// Devices / Blocked / Support / Wallpaper surface. Mirrors the RN
/// modules one-for-one:
///   • lib/api/users.ts       (profile, devices, 2FA, backup-email, delete, premium-request)
///   • lib/api/auth.ts        (changePassword, fetchMe)
///   • lib/api/chat.ts        (blocked users, chat wallpaper)
///   • lib/api/support.ts     (support thread)
///
/// Bodies use the global `.convertToSnakeCase` encoder so `Encodable`
/// payloads stay camelCase. Multipart avatar/wallpaper/support uploads
/// hit the MAIN host (`useUploadHost: false`) — the RN code routes them
/// through the regular `api` instance, not the large-body upload host.
enum ProfileAPI {
    private static var api: APIClient { .shared }

    // MARK: - Profile (me)

    /// GET /users/me/ — the full profile payload (bio, city, premium,
    /// paws, 2FA, …). The shared `User` is the lean shape; this is the
    /// fat one the Profile screens need. Persists raw bytes under
    /// `profile.me` so the screen can paint instantly from cache on appear.
    static func fetchMe() async throws -> MeDetail {
        try await api.requestObjectCached("users/me/", cacheKey: ProfileCacheKey.me)
    }

    /// PATCH /users/me/ with a JSON body (text fields only). Mirrors the
    /// RN `updateProfile(data)` JSON path.
    @discardableResult
    static func updateProfile(_ fields: [String: String]) async throws -> MeDetail {
        try await api.request("users/me/", method: .patch, body: fields)
    }

    /// PATCH /users/me/ with a single id-valued field (emoji status,
    /// etc.). `nil` clears it (sent as JSON null).
    @discardableResult
    static func updateProfile(idField: String, value: Int?) async throws -> MeDetail {
        struct Body: Encodable {
            let key: String
            let value: Int?
            func encode(to encoder: Encoder) throws {
                var c = encoder.container(keyedBy: DynamicKey.self)
                try c.encode(value, forKey: DynamicKey(key))
            }
            struct DynamicKey: CodingKey {
                var stringValue: String; var intValue: Int? { nil }
                init(_ value: String) { self.stringValue = value }
                init?(stringValue: String) { self.stringValue = stringValue }
                init?(intValue: Int) { nil }
            }
        }
        return try await api.request("users/me/", method: .patch, body: Body(key: idField, value: value))
    }

    /// PATCH /users/me/ as multipart, with the avatar JPEG plus the text
    /// fields. Mirrors the RN FormData path in app/profile/edit.tsx.
    @discardableResult
    static func updateProfile(fields: [String: String], avatar: Data?) async throws -> MeDetail {
        var files: [APIClient.MultipartFile] = []
        if let avatar {
            files.append(.init(field: "avatar", filename: "avatar.jpg", mime: "image/jpeg", data: avatar))
        }
        return try await api.upload("users/me/", fields: fields, files: files,
                                    method: .patch, useUploadHost: false)
    }

    // MARK: - Security

    /// POST /auth/password/change/.
    static func changePassword(current: String, new: String) async throws {
        struct Body: Encodable {
            let currentPassword: String
            let newPassword: String
            let newPassword2: String
        }
        _ = try await api.requestData("auth/password/change/", method: .post,
                                      body: Body(currentPassword: current, newPassword: new, newPassword2: new))
    }

    /// POST /users/me/security/2fa/setup/.
    static func setup2FA(currentPassword: String, cloudPassword: String) async throws {
        struct Body: Encodable {
            let currentPassword: String
            let cloudPassword: String
            let cloudPassword2: String
        }
        _ = try await api.requestData("users/me/security/2fa/setup/", method: .post,
                                      body: Body(currentPassword: currentPassword,
                                                 cloudPassword: cloudPassword,
                                                 cloudPassword2: cloudPassword))
    }

    /// POST /users/me/security/2fa/disable/.
    static func disable2FA(currentPassword: String, cloudPassword: String) async throws {
        struct Body: Encodable {
            let currentPassword: String
            let cloudPassword: String
        }
        _ = try await api.requestData("users/me/security/2fa/disable/", method: .post,
                                      body: Body(currentPassword: currentPassword, cloudPassword: cloudPassword))
    }

    /// POST /users/me/security/backup-email/.
    static func setBackupEmail(currentPassword: String, backupEmail: String) async throws {
        struct Body: Encodable {
            let currentPassword: String
            let backupEmail: String
        }
        _ = try await api.requestData("users/me/security/backup-email/", method: .post,
                                      body: Body(currentPassword: currentPassword, backupEmail: backupEmail))
    }

    /// POST /users/me/delete/ — in-app account deletion (App/Play required).
    static func deleteAccount(password: String) async throws {
        struct Body: Encodable { let password: String }
        _ = try await api.requestData("users/me/delete/", method: .post, body: Body(password: password))
    }

    // MARK: - Devices

    /// GET /users/me/devices/ — cached under `devices.list`.
    static func listDevices() async throws -> [Device] {
        try await api.requestListCached("users/me/devices/", cacheKey: ProfileCacheKey.devices)
    }

    /// POST /users/me/devices/<id>/kick/.
    static func kickDevice(id: Int) async throws {
        _ = try await api.requestData("users/me/devices/\(id)/kick/", method: .post)
    }

    // MARK: - Blocked users (chat domain endpoints)

    /// GET /chat/blocked/ — cached under `blocked.list`.
    static func listBlockedUsers() async throws -> [BlockedUser] {
        try await api.requestListCached("chat/blocked/", cacheKey: ProfileCacheKey.blocked)
    }

    /// DELETE /chat/blocked/<userId>/.
    static func unblockUser(id: Int) async throws {
        _ = try await api.requestData("chat/blocked/\(id)/", method: .delete)
    }

    // MARK: - Premium request

    /// GET /users/me/premium/request/ — cached under `premium.request`.
    static func fetchPremiumRequest() async throws -> PremiumRequest {
        try await api.requestObjectCached("users/me/premium/request/", cacheKey: ProfileCacheKey.premiumRequest)
    }

    /// POST /users/me/premium/request/.
    @discardableResult
    static func submitPremiumRequest(reason: String) async throws -> PremiumRequest {
        struct Body: Encodable { let reason: String }
        return try await api.request("users/me/premium/request/", method: .post, body: Body(reason: reason))
    }

    // MARK: - Emoji statuses

    /// GET /emoji-statuses/ — a list endpoint, so it goes through the
    /// envelope-or-array-tolerant cached list decoder (a single bad row
    /// can never blank the whole picker).
    static func listEmojiStatuses() async throws -> [EmojiStatusIcon] {
        try await api.requestListCached("emoji-statuses/", cacheKey: ProfileCacheKey.emojiStatuses)
    }

    // MARK: - Tier badges

    /// GET /badges/ → keyed map of tier → badge. Tiers with no active
    /// row are absent.
    static func fetchTierBadges() async throws -> [String: TierBadge] {
        try await api.request("badges/")
    }

    // MARK: - Support chat

    /// GET /support/messages/ — a list endpoint, decoded through the
    /// envelope-or-array-tolerant list decoder so a single malformed
    /// message row can never blank the whole thread (polled every 3s,
    /// so not cached).
    static func getSupportMessages() async throws -> [SupportMessage] {
        try await api.requestList("support/messages/")
    }

    /// POST /support/messages/ — text-only.
    @discardableResult
    static func sendSupportMessage(text: String) async throws -> SupportMessage {
        struct Body: Encodable { let text: String }
        return try await api.request("support/messages/", method: .post, body: Body(text: text))
    }

    /// POST /support/messages/ — text + image (multipart, main host).
    @discardableResult
    static func sendSupportMessage(text: String, image: Data) async throws -> SupportMessage {
        var fields: [String: String] = [:]
        if !text.isEmpty { fields["text"] = text }
        let file = APIClient.MultipartFile(field: "image", filename: "support.jpg",
                                           mime: "image/jpeg", data: image)
        return try await api.upload("support/messages/", fields: fields, files: [file],
                                    method: .post, useUploadHost: false)
    }

    // MARK: - Chat wallpaper

    /// POST /chat/conversations/<id>/wallpaper/personal/ (multipart).
    /// Pass `nil` data to clear the personal wallpaper.
    static func setPersonalWallpaper(convoId: Int, image: Data?) async throws {
        var files: [APIClient.MultipartFile] = []
        if let image {
            files.append(.init(field: "image", filename: "wallpaper.jpg", mime: "image/jpeg", data: image))
        }
        _ = try await api.uploadData("chat/conversations/\(convoId)/wallpaper/personal/",
                                     files: files, method: .post, useUploadHost: false)
    }

    /// POST /chat/conversations/<id>/wallpaper/global/propose/ (multipart).
    static func proposeGlobalWallpaper(convoId: Int, image: Data, caption: String?) async throws {
        var fields: [String: String] = [:]
        if let caption, !caption.isEmpty { fields["caption"] = caption }
        let file = APIClient.MultipartFile(field: "image", filename: "wallpaper.jpg",
                                           mime: "image/jpeg", data: image)
        _ = try await api.uploadData("chat/conversations/\(convoId)/wallpaper/global/propose/",
                                     fields: fields, files: [file], method: .post, useUploadHost: false)
    }

    /// POST /chat/conversations/<id>/wallpaper/global/clear/.
    static func clearGlobalWallpaper(convoId: Int) async throws {
        _ = try await api.requestData("chat/conversations/\(convoId)/wallpaper/global/clear/", method: .post)
    }

    // MARK: - Paws

    /// GET /paws/me/ — cached under `paws.me`.
    static func getMyPaws() async throws -> PawsMe {
        try await api.requestObjectCached("paws/me/", cacheKey: ProfileCacheKey.pawsMe)
    }

    /// GET /paws/me/history/?page=N. Page 1 is cached under `paws.history`
    /// (the bespoke `{page,total,results}` wrapper, so we keep the object
    /// variant rather than the list one to preserve `total`).
    static func getMyPawsHistory(page: Int = 1) async throws -> PawsHistory {
        if page == 1 {
            return try await api.requestObjectCached("paws/me/history/",
                                                     query: ["page": "1"],
                                                     cacheKey: ProfileCacheKey.pawsHistory)
        }
        return try await api.request("paws/me/history/", query: ["page": String(page)])
    }
}
