import Foundation

/// All network calls for the staff Admin panel. Mirrors the RN
/// `lib/api/admin.ts`, `support.ts`, `reports.ts`, `stickers.ts`
/// (the admin/management functions) and `emojis.ts` modules.
///
/// Bodies are `Encodable` and encoded with the global
/// `.convertToSnakeCase` strategy, so payloads stay camelCase here.
/// List endpoints go through `requestListCached`, which persists the raw
/// bytes to `ResponseCache` and decodes leniently — tolerating a bare
/// array OR a DRF page wrapper (`{results:[…]}`) and skipping bad rows
/// (the RN code does `data.results ?? data` for exactly these).
enum AdminAPI {
    private static var api: APIClient { .shared }

    // MARK: Dashboard

    /// `GET /admin/stats/`. Cached so the dashboard paints instantly.
    static func stats(cacheKey: String = "admin.stats") async throws -> AdminStats {
        try await api.requestObjectCached("admin/stats/", cacheKey: cacheKey)
    }

    // MARK: Reports

    /// `GET /admin/reports/?status=<status>`. `status: nil` → "all".
    /// `requestListCached` tolerates a bare array OR a DRF page wrapper and
    /// skips bad rows, so no manual unwrap is needed.
    static func listReports(status: AdminReportStatus? = .pending, all: Bool = false, cacheKey: String) async throws -> [AdminReport] {
        let statusParam = all ? "all" : (status?.rawValue ?? "all")
        return try await api.requestListCached(
            "admin/reports/", query: ["status": statusParam], cacheKey: cacheKey)
    }

    /// `POST /admin/reports/<id>/action/`.
    static func actOnReport(_ id: Int, action: AdminReportAction, responseText: String? = nil) async throws {
        struct Body: Encodable { let action: String; let responseText: String? }
        try await api.requestData(
            "admin/reports/\(id)/action/", method: .post,
            body: Body(action: action.rawValue, responseText: responseText))
    }

    // MARK: Users

    /// `GET /admin/users/?q=&filter=banned`.
    static func listUsers(q: String? = nil, onlyBanned: Bool = false, cacheKey: String) async throws -> [AdminUser] {
        try await api.requestListCached(
            "admin/users/", query: [
                "q": (q?.isEmpty == false) ? q : nil,
                "filter": onlyBanned ? "banned" : nil,
            ], cacheKey: cacheKey)
    }

    /// `POST /admin/users/<id>/ban/`.
    static func banUser(_ id: Int, hours: Int) async throws {
        struct Body: Encodable { let hours: Int }
        try await api.requestData("admin/users/\(id)/ban/", method: .post, body: Body(hours: hours))
    }

    /// `POST /admin/users/<id>/unban/`.
    static func unbanUser(_ id: Int) async throws {
        try await api.requestData("admin/users/\(id)/unban/", method: .post)
    }

    /// `POST /admin/users/<id>/role/`.
    static func setRole(_ id: Int, role: AdminRole) async throws {
        struct Body: Encodable { let role: String }
        try await api.requestData("admin/users/\(id)/role/", method: .post, body: Body(role: role.rawValue))
    }

    // MARK: Chat monitor

    /// `GET /admin/chat/`.
    static func listConversations(cacheKey: String = "admin.chat") async throws -> [AdminConvo] {
        try await api.requestListCached("admin/chat/", cacheKey: cacheKey)
    }

    /// `POST /admin/chat/<id>/spam/`.
    static func markConvoSpam(_ id: Int) async throws {
        try await api.requestData("admin/chat/\(id)/spam/", method: .post)
    }

    /// `DELETE /admin/chat/<id>/delete/`.
    static func deleteConvo(_ id: Int) async throws {
        try await api.requestData("admin/chat/\(id)/delete/", method: .delete)
    }

    // MARK: Support (admin side)

    /// `GET /admin/support/threads/`.
    static func listSupportThreads(cacheKey: String = "admin.support.threads") async throws -> [AdminSupportThread] {
        try await api.requestListCached("admin/support/threads/", cacheKey: cacheKey)
    }

    /// `GET /admin/support/threads/<id>/`.
    static func supportThread(_ id: Int, cacheKey: String) async throws -> AdminSupportThreadDetail {
        try await api.requestObjectCached("admin/support/threads/\(id)/", cacheKey: cacheKey)
    }

    /// `POST /admin/support/threads/<id>/reply/`.
    @discardableResult
    static func replySupport(_ id: Int, text: String) async throws -> AdminSupportMessage {
        struct Body: Encodable { let text: String }
        return try await api.request(
            "admin/support/threads/\(id)/reply/", method: .post, body: Body(text: text))
    }

    /// `POST /admin/support/threads/<id>/resolve/`.
    static func resolveSupport(_ id: Int) async throws {
        try await api.requestData("admin/support/threads/\(id)/resolve/", method: .post)
    }

    // MARK: Broadcast

    /// `POST /admin/broadcast/`.
    static func sendBroadcast(title: String, body: String, url: String = "", excludeSelf: Bool = true) async throws -> BroadcastResult {
        struct Body: Encodable {
            let title: String; let body: String; let url: String; let excludeSelf: Bool
        }
        return try await api.request(
            "admin/broadcast/", method: .post,
            body: Body(title: title, body: body, url: url, excludeSelf: excludeSelf))
    }

    // MARK: Premium requests

    /// `GET /admin/premium-requests/?status=<status>`.
    static func listPremiumRequests(status: AdminPremiumStatus = .pending, cacheKey: String) async throws -> [AdminPremiumRequest] {
        try await api.requestListCached(
            "admin/premium-requests/", query: ["status": status.rawValue], cacheKey: cacheKey)
    }

    /// `POST /admin/premium-requests/<id>/approve/`.
    static func approvePremium(_ id: Int, tier: String = "premium", note: String = "") async throws {
        struct Body: Encodable { let tier: String; let note: String }
        try await api.requestData(
            "admin/premium-requests/\(id)/approve/", method: .post, body: Body(tier: tier, note: note))
    }

    /// `POST /admin/premium-requests/<id>/reject/`.
    static func rejectPremium(_ id: Int, note: String = "") async throws {
        struct Body: Encodable { let note: String }
        try await api.requestData(
            "admin/premium-requests/\(id)/reject/", method: .post, body: Body(note: note))
    }

    // MARK: Site settings

    /// `GET /admin/site/settings/`.
    static func siteSettings(cacheKey: String = "admin.site.settings") async throws -> SiteSettings {
        try await api.requestObjectCached("admin/site/settings/", cacheKey: cacheKey)
    }

    /// `PATCH /admin/site/settings/`. Only the supplied keys are sent.
    static func patchSiteSettings(_ patch: SiteSettingsPatch) async throws -> SiteSettings {
        try await api.request("admin/site/settings/", method: .patch, body: patch)
    }

    // MARK: Content flags (AI / heuristic)

    /// `GET /admin/content-flags/?reviewed=true|false&rule=<rule>`.
    static func listContentFlags(reviewed: Bool? = false, rule: String? = nil, cacheKey: String) async throws -> [ContentFlag] {
        try await api.requestListCached("admin/content-flags/", query: [
            "reviewed": reviewed.map { $0 ? "true" : "false" },
            "rule": rule,
        ], cacheKey: cacheKey)
    }

    /// `POST /admin/content-flags/<id>/review/`. Plain "mark reviewed".
    static func reviewFlag(_ id: Int) async throws {
        try await api.requestData("admin/content-flags/\(id)/review/", method: .post)
    }

    /// `POST /admin/content-flags/<id>/review/` carrying a moderator
    /// verdict — the "Блок верный" / "Не блокировать" AI-feedback loop.
    /// Sends `{action: confirm_block|false_positive}`; the endpoint
    /// always marks the flag reviewed and records the verdict for the
    /// moderation training set.
    static func reviewFlag(_ id: Int, verdict: FlagVerdict) async throws {
        struct Body: Encodable { let action: String }
        try await api.requestData(
            "admin/content-flags/\(id)/review/", method: .post, body: Body(action: verdict.rawValue))
    }

    // MARK: Sticker management

    /// `GET /stickers/packs/`.
    static func listStickerPacks(cacheKey: String = "admin.stickers.packs") async throws -> [AdminStickerPack] {
        try await api.requestListCached("stickers/packs/", cacheKey: cacheKey)
    }

    /// `GET /stickers/packs/<slug>/`.
    static func stickerPack(slug: String, cacheKey: String) async throws -> AdminStickerPackDetail {
        try await api.requestObjectCached("stickers/packs/\(esc(slug))/", cacheKey: cacheKey)
    }

    /// `POST /stickers/packs/create/`.
    static func createStickerPack(title: String, coverEmoji: String = "✨", isOfficial: Bool = false) async throws -> AdminStickerPack {
        struct Body: Encodable { let title: String; let coverEmoji: String; let isOfficial: Bool }
        return try await api.request(
            "stickers/packs/create/", method: .post,
            body: Body(title: title, coverEmoji: coverEmoji, isOfficial: isOfficial))
    }

    /// `POST /stickers/packs/<slug>/stickers/` — multipart image upload.
    /// Routed through the main host (the RN code uses the regular `api`
    /// instance), matching the Animals domain's `useUploadHost: false`.
    @discardableResult
    static func uploadSticker(slug: String, image: Data, filename: String = "sticker.png", mime: String = "image/png", altEmoji: String? = nil) async throws -> AdminStickerThumb {
        var fields: [String: String] = [:]
        if let altEmoji, !altEmoji.isEmpty { fields["alt_emoji"] = altEmoji }
        let file = APIClient.MultipartFile(field: "image", filename: filename, mime: mime, data: image)
        return try await api.upload(
            "stickers/packs/\(esc(slug))/stickers/",
            fields: fields, files: [file], useUploadHost: false)
    }

    // MARK: Animated emojis

    /// `GET /emojis/`.
    static func listAnimatedEmojis(cacheKey: String = "admin.emojis") async throws -> [AdminEmoji] {
        try await api.requestListCached("emojis/", cacheKey: cacheKey)
    }

    // MARK: Helpers

    private static func esc(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? s
    }
}

/// A patch payload for `PATCH /admin/site/settings/`. Optional fields
/// are omitted from the JSON entirely (so a per-section save touches
/// only its own keys). camelCase → snake_case via the global encoder.
struct SiteSettingsPatch: Encodable {
    var bannerEnabled: Bool? = nil
    var bannerTextRu: String? = nil
    var bannerTextEn: String? = nil
    var bannerTextUz: String? = nil
    var adoptionRulesVersion: String? = nil
    var adoptionRulesRu: String? = nil
    var adoptionRulesEn: String? = nil
    var adoptionRulesUz: String? = nil
    var mobileLatestVersion: String? = nil
    var mobileMinVersion: String? = nil
    var mobileChangelogRu: String? = nil
    var mobileStoreUrlIos: String? = nil
    var mobileStoreUrlAndroid: String? = nil
}
