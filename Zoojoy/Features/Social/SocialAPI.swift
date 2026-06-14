import Foundation

/// Network calls for the Social domain — notifications inbox, global
/// search, user search, and public user lookups. Mirrors the RN
/// `lib/api/notifications.ts`, `lib/api/search.ts`, and the public-user
/// parts of `lib/api/users.ts` one-for-one. Bodies encode with the
/// global `.convertToSnakeCase` strategy, so `Encodable` payloads stay
/// camelCase.

// MARK: - Notifications

enum NotificationsAPI {
    private static var api: APIClient { .shared }

    /// GET /notifications/?page=
    static func list(page: Int = 1) async throws -> NotificationPage {
        try await api.request("notifications/", query: ["page": String(page)])
    }

    /// Cache-aware first page: persists the raw envelope under
    /// `cacheKey` so the inbox can paint instantly on the next open.
    static func listCached(cacheKey: String) async throws -> NotificationPage {
        try await api.requestObjectCached("notifications/", query: ["page": "1"], cacheKey: cacheKey)
    }

    /// GET /users/me/notifications/<id>/ — the single rich row.
    static func get(id: Int) async throws -> AppNotification {
        try await api.request("users/me/notifications/\(id)/")
    }

    /// POST /notifications/mark-read/ with `{ ids }` and/or `{ all }`.
    @discardableResult
    static func markRead(ids: [Int]? = nil, all: Bool? = nil) async throws -> MarkReadResult {
        struct Body: Encodable { let ids: [Int]?; let all: Bool? }
        return try await api.request("notifications/mark-read/", method: .post,
                                     body: Body(ids: ids, all: all))
    }

    /// GET /notifications/unread-count/
    static func unreadCount() async throws -> UnreadCount {
        try await api.request("notifications/unread-count/")
    }
}

// MARK: - Global search

enum SearchAPI {
    private static var api: APIClient { .shared }

    /// GET /search/?q=&city= — shelters + directory listings in one call.
    static func globalSearch(q: String, city: String? = nil) async throws -> SearchResults {
        try await api.request("search/", query: ["q": q, "city": city])
    }
}

// MARK: - Public users

enum UsersAPI {
    private static var api: APIClient { .shared }

    /// GET /users/?q=&exclude_tiers= — the people-search list. The
    /// backend returns either `{ results: [...] }` or a bare array, so
    /// we decode leniently (mirrors the RN `data?.results ?? data`).
    static func searchUsers(q: String, excludeTiers: [String] = []) async throws -> [PublicProfile] {
        var query: [String: String?] = ["q": q]
        if !excludeTiers.isEmpty { query["exclude_tiers"] = excludeTiers.joined(separator: ",") }

        let data = try await api.requestData("users/", query: query)
        if let page = try? APIClient.decoder.decode(Paginated<PublicProfile>.self, from: data) {
            return page.results
        }
        if let bare = try? APIClient.decoder.decode([PublicProfile].self, from: data) {
            return bare
        }
        struct ResultsOnly: Decodable { let results: [PublicProfile] }
        if let r = try? APIClient.decoder.decode(ResultsOnly.self, from: data) {
            return r.results
        }
        return []
    }

    /// Cache-aware people search. Persists the raw rows under `cacheKey`
    /// so the discovery screen paints instantly on the next open. The
    /// backend tolerates a bare array OR a `{results}` envelope and
    /// `requestListCached` skips any bad row.
    static func searchUsersCached(q: String, excludeTiers: [String] = [],
                                  cacheKey: String) async throws -> [PublicProfile] {
        var query: [String: String?] = ["q": q]
        if !excludeTiers.isEmpty { query["exclude_tiers"] = excludeTiers.joined(separator: ",") }
        return try await api.requestListCached("users/", query: query, cacheKey: cacheKey)
    }

    /// GET /users/<username>/ — another user's full public profile.
    static func fetchPublicProfile(username: String) async throws -> PublicProfile {
        try await api.request("users/\(esc(username))/")
    }

    /// Cache-aware public profile fetch (persists raw bytes under `cacheKey`).
    static func fetchPublicProfileCached(username: String, cacheKey: String) async throws -> PublicProfile {
        try await api.requestObjectCached("users/\(esc(username))/", cacheKey: cacheKey)
    }

    /// POST /users/<username>/mute/ → { muted }.
    @discardableResult
    static func toggleMute(username: String) async throws -> ToggleMuteResult {
        try await api.request("users/\(esc(username))/mute/", method: .post)
    }

    /// POST /users/<username>/save/ → { saved, nickname }. Server upserts.
    @discardableResult
    static func saveContact(username: String, nickname: String = "") async throws -> SaveContactResult {
        struct Body: Encodable { let nickname: String }
        return try await api.request("users/\(esc(username))/save/", method: .post,
                                     body: Body(nickname: nickname))
    }

    /// DELETE /users/<username>/save/ → { saved }.
    @discardableResult
    static func unsaveContact(username: String) async throws -> SaveContactResult {
        try await api.request("users/\(esc(username))/save/", method: .delete)
    }

    // MARK: Helpers

    private static func esc(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? s
    }
}
