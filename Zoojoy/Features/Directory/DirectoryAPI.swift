import Foundation

/// All network calls for the Directory domain — vet clinics, NGOs,
/// boarding, grooming, vet-stores, social-media channels. Backend lives
/// at /api/v1/directory/*. Mirrors the RN `lib/api/directory.ts` module
/// one-for-one.
enum DirectoryAPI {
    private static var api: APIClient { .shared }

    /// Cache key for the directory landing tiles.
    static let categoriesCacheKey = "directory.categories"

    /// GET /directory/categories/ → the emoji tiles + counts.
    /// Cache-then-fresh: read `ResponseCache.shared.list(for: categoriesCacheKey)`
    /// on appear, then call this to refresh.
    static func listCategories() async throws -> [DirectoryCategory] {
        try await api.requestListCached("directory/categories/", cacheKey: categoriesCacheKey)
    }

    /// Stable cache key for a category list. `nil` category → the full
    /// (unfiltered) feed. City / search filters intentionally do NOT vary
    /// the key — typed filters are transient and shouldn't pollute the
    /// instant-paint cache (mirrors how the RN list paints the base set).
    static func listCacheKey(category: String?) -> String {
        "directory.list.\(category?.isEmpty == false ? category! : "all")"
    }

    /// GET /directory/ — optionally filtered by category / city / search.
    /// Persists the unfiltered-per-category response to ResponseCache so the
    /// list paints instantly next time. Filtered queries (city / q) still
    /// hit the network but only overwrite the cache when no filter is set.
    static func list(
        category: String? = nil,
        city: String? = nil,
        q: String? = nil
    ) async throws -> [DirectoryCard] {
        var query: [String: String?] = [:]
        if let category, !category.isEmpty { query["category"] = category }
        if let city, !city.isEmpty { query["city"] = city }
        if let q, !q.isEmpty { query["q"] = q }
        // Only cache the unfiltered base list for the category; filtered
        // results are transient and would otherwise overwrite the cache
        // with a partial set.
        let filtered = (city?.isEmpty == false) || (q?.isEmpty == false)
        if filtered {
            return try await api.requestList("directory/", query: query)
        }
        return try await api.requestListCached(
            "directory/", query: query, cacheKey: listCacheKey(category: category))
    }

    /// Cache key for one entry's detail.
    static func entryCacheKey(slug: String) -> String { "directory.entry.\(slug)" }

    /// GET /directory/<slug>/ — full entry detail (cached).
    static func getEntry(slug: String) async throws -> DirectoryDetail {
        try await api.requestObjectCached("directory/\(slug)/", cacheKey: entryCacheKey(slug: slug))
    }

    /// POST /directory/submit/ — lands as PENDING for moderation.
    /// Mirrors the RN `submitDirectoryEntry` payload exactly.
    @discardableResult
    static func submit(
        category: String,
        name: String,
        city: String = "",
        description: String,
        address: String = "",
        phone: String = "",
        telegram: String = "",
        instagram: String = "",
        facebook: String = "",
        website: String = "",
        channelUrl: String = "",
        hoursText: String = ""
    ) async throws -> DirectorySubmitResult {
        struct Body: Encodable {
            let category: String
            let name: String
            let city: String
            let description: String
            let address: String
            let phone: String
            let telegram: String
            let instagram: String
            let facebook: String
            let website: String
            let channelUrl: String
            let hoursText: String
        }
        let body = Body(
            category: category, name: name, city: city,
            description: description, address: address, phone: phone,
            telegram: telegram, instagram: instagram, facebook: facebook,
            website: website, channelUrl: channelUrl, hoursText: hoursText
        )
        return try await api.request("directory/submit/", method: .post, body: body)
    }
}

/// All network calls for the Articles (blog) domain. Mirrors the RN
/// `lib/api/articles.ts` module one-for-one.
enum ArticlesAPI {
    private static var api: APIClient { .shared }

    /// Cache key for the articles list (varies by category so each chip
    /// paints its own cached set instantly).
    static func listCacheKey(category: String?) -> String {
        "articles.list.\(category?.isEmpty == false ? category! : "all")"
    }

    /// GET /articles/ — items + category chips, optionally filtered.
    /// The endpoint returns a single envelope object {items,categories,lang},
    /// so we cache it as an object.
    static func list(category: String? = nil, lang: String? = nil) async throws -> ArticleListResponse {
        var query: [String: String?] = [:]
        if let category, !category.isEmpty { query["category"] = category }
        if let lang, !lang.isEmpty { query["lang"] = lang }
        return try await api.requestObjectCached(
            "articles/", query: query, cacheKey: listCacheKey(category: category))
    }

    /// Cache key for one article's detail.
    static func detailCacheKey(slug: String) -> String { "article.\(slug)" }

    /// GET /articles/<slug>/ — full article with HTML body (cached).
    static func get(slug: String, lang: String? = nil) async throws -> ArticleDetail {
        var query: [String: String?] = [:]
        if let lang, !lang.isEmpty { query["lang"] = lang }
        return try await api.requestObjectCached(
            "articles/\(slug)/", query: query, cacheKey: detailCacheKey(slug: slug))
    }
}
