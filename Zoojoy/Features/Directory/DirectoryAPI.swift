import Foundation

/// All network calls for the Directory domain — vet clinics, NGOs,
/// boarding, grooming, vet-stores, social-media channels. Backend lives
/// at /api/v1/directory/*. Mirrors the RN `lib/api/directory.ts` module
/// one-for-one.
enum DirectoryAPI {
    private static var api: APIClient { .shared }

    /// GET /directory/categories/ → the emoji tiles + counts.
    static func listCategories() async throws -> [DirectoryCategory] {
        try await api.request("directory/categories/")
    }

    /// GET /directory/ — optionally filtered by category / city / search.
    static func list(
        category: String? = nil,
        city: String? = nil,
        q: String? = nil
    ) async throws -> [DirectoryCard] {
        var query: [String: String?] = [:]
        if let category, !category.isEmpty { query["category"] = category }
        if let city, !city.isEmpty { query["city"] = city }
        if let q, !q.isEmpty { query["q"] = q }
        return try await api.request("directory/", query: query)
    }

    /// GET /directory/<slug>/ — full entry detail.
    static func getEntry(slug: String) async throws -> DirectoryDetail {
        try await api.request("directory/\(slug)/")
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

    /// GET /articles/ — items + category chips, optionally filtered.
    static func list(category: String? = nil, lang: String? = nil) async throws -> ArticleListResponse {
        var query: [String: String?] = [:]
        if let category, !category.isEmpty { query["category"] = category }
        if let lang, !lang.isEmpty { query["lang"] = lang }
        return try await api.request("articles/", query: query)
    }

    /// GET /articles/<slug>/ — full article with HTML body.
    static func get(slug: String, lang: String? = nil) async throws -> ArticleDetail {
        var query: [String: String?] = [:]
        if let lang, !lang.isEmpty { query["lang"] = lang }
        return try await api.request("articles/\(slug)/", query: query)
    }
}
