import Foundation

/// All network calls for the Marketplace domain. Mirrors the RN
/// `lib/api/marketplace.ts` module one-for-one. JSON bodies are encoded
/// with the global `.convertToSnakeCase` strategy, so `Encodable`
/// payloads stay camelCase.
///
/// Multipart create/edit/application posts hit the MAIN host
/// (`useUploadHost: false`) because the RN code routes them through the
/// regular `api` instance (the `multipart/form-data` content-type set on
/// the same axios call), not the separate `uploadApi` instance.
enum MarketplaceAPI {
    private static var api: APIClient { .shared }

    // MARK: Public catalog

    struct ProductFilters {
        var animalType: String?
        var category: String?
        var page: Int?
    }

    static func listProducts(_ f: ProductFilters = ProductFilters()) async throws -> ProductPage {
        try await api.request("marketplace/products/", query: [
            "animal_type": f.animalType,
            "category": f.category,
            "page": f.page.map(String.init),
        ])
    }

    /// Cache-then-fresh variant: persists the whole `{results,total,…}`
    /// page envelope under `cacheKey` so the shop repaints instantly on
    /// reopen and `total` survives the round-trip.
    static func listProductsCached(_ f: ProductFilters = ProductFilters(),
                                   cacheKey: String) async throws -> ProductPage {
        try await api.requestObjectCached("marketplace/products/", query: [
            "animal_type": f.animalType,
            "category": f.category,
            "page": f.page.map(String.init),
        ], cacheKey: cacheKey)
    }

    static func getProduct(slug: String) async throws -> ProductDetail {
        try await api.request("marketplace/products/\(esc(slug))/")
    }

    static func getProductCached(slug: String, cacheKey: String) async throws -> ProductDetail {
        try await api.requestObjectCached("marketplace/products/\(esc(slug))/", cacheKey: cacheKey)
    }

    /// POST /marketplace/products/<slug>/chat/ → { conversation_id }.
    @discardableResult
    static func startProductChat(slug: String) async throws -> Int {
        struct Result: Decodable { let conversationId: Int }
        let r: Result = try await api.request("marketplace/products/\(esc(slug))/chat/", method: .post)
        return r.conversationId
    }

    static func listSellers() async throws -> [SellerCard] {
        try await api.requestList("marketplace/sellers/")
    }

    static func listSellersCached(cacheKey: String) async throws -> [SellerCard] {
        try await api.requestListCached("marketplace/sellers/", cacheKey: cacheKey)
    }

    struct SellerWithProducts: Decodable {
        let seller: SellerDetail
        /// Lenient so one bad product row can't blank the whole storefront.
        @MktLossyArray var products: [ProductCard]
    }

    static func getSeller(slug: String) async throws -> SellerWithProducts {
        try await api.request("marketplace/sellers/\(esc(slug))/")
    }

    static func getSellerCached(slug: String, cacheKey: String) async throws -> SellerWithProducts {
        try await api.requestObjectCached("marketplace/sellers/\(esc(slug))/", cacheKey: cacheKey)
    }

    // MARK: Role applications

    struct MyApplicationResult: Decodable {
        let application: RoleApplication?
    }

    static func getMyApplication() async throws -> RoleApplication? {
        let r: MyApplicationResult = try await api.request("marketplace/applications/me/")
        return r.application
    }

    /// Resume blob (volunteer applications) ready for multipart upload.
    struct ResumeFile {
        var data: Data
        var filename: String
        var mime: String
    }

    struct ApplicationInput {
        var requestedRole: MktRequestedRole
        var businessName: String
        var contactPhone: String?
        var city: String?
        var reason: String
        var acceptedRules: Bool
        // Volunteer extras
        var heardAboutUs: String?
        var volunteeredBefore: Bool?
        var previousExperience: String?
        var quizAnswers: [String: MktQuizValue]?
        var resume: ResumeFile?
    }

    /// Multipart so the resume file (if any) uploads in the same request.
    static func submitApplication(_ input: ApplicationInput) async throws -> RoleApplication {
        var fields: [String: String] = [
            "requested_role": input.requestedRole.rawValue,
            "business_name": input.businessName,
            "reason": input.reason,
            "accepted_rules": input.acceptedRules ? "true" : "false",
        ]
        if let v = input.contactPhone, !v.isEmpty { fields["contact_phone"] = v }
        if let v = input.city, !v.isEmpty { fields["city"] = v }
        if let v = input.heardAboutUs, !v.isEmpty { fields["heard_about_us"] = v }
        if let v = input.volunteeredBefore { fields["volunteered_before"] = v ? "true" : "false" }
        if let v = input.previousExperience, !v.isEmpty { fields["previous_experience"] = v }
        if let answers = input.quizAnswers,
           let json = try? JSONEncoder().encode(answers),
           let s = String(data: json, encoding: .utf8) {
            fields["quiz_answers"] = s
        }

        var files: [APIClient.MultipartFile] = []
        if let r = input.resume {
            files.append(.init(field: "resume", filename: r.filename, mime: r.mime, data: r.data))
        }
        return try await api.upload("marketplace/applications/", fields: fields,
                                    files: files, method: .post, useUploadHost: false)
    }

    // MARK: Seller dashboard

    static func getSellerDashboard() async throws -> SellerDashboard {
        try await api.request("marketplace/seller/me/dashboard/")
    }

    static func getSellerDashboardCached(cacheKey: String) async throws -> SellerDashboard {
        try await api.requestObjectCached("marketplace/seller/me/dashboard/", cacheKey: cacheKey)
    }

    static func getSellerAnalytics() async throws -> SellerAnalytics {
        try await api.request("marketplace/seller/me/analytics/")
    }

    static func getSellerAnalyticsCached(cacheKey: String) async throws -> SellerAnalytics {
        try await api.requestObjectCached("marketplace/seller/me/analytics/", cacheKey: cacheKey)
    }

    // MARK: Seller product CRUD

    struct ProductInput {
        var title: String?
        var description: String?
        var priceUzs: Int?
        var animalType: String?
        var category: String?
        var status: String?
        var inStock: Bool?
    }

    /// A locally-encoded image ready for multipart upload.
    struct UploadImage {
        var data: Data
        var filename: String = "photo.jpg"
        var mime: String = "image/jpeg"
    }

    private static func productFields(_ input: ProductInput) -> [String: String] {
        var fields: [String: String] = [:]
        if let v = input.title { fields["title"] = v }
        if let v = input.description { fields["description"] = v }
        if let v = input.priceUzs { fields["price_uzs"] = String(v) }
        if let v = input.animalType { fields["animal_type"] = v }
        if let v = input.category { fields["category"] = v }
        if let v = input.status { fields["status"] = v }
        if let v = input.inStock { fields["in_stock"] = v ? "true" : "false" }
        return fields
    }

    private static func productImageFiles(_ images: [UploadImage]) -> [APIClient.MultipartFile] {
        images.enumerated().map { idx, img in
            APIClient.MultipartFile(
                field: "images",
                filename: img.filename.isEmpty ? "photo\(idx).jpg" : img.filename,
                mime: img.mime, data: img.data
            )
        }
    }

    static func listMyProducts() async throws -> [MyProduct] {
        try await api.requestList("marketplace/seller/me/products/")
    }

    static func listMyProductsCached(cacheKey: String) async throws -> [MyProduct] {
        try await api.requestListCached("marketplace/seller/me/products/", cacheKey: cacheKey)
    }

    static func getMyProduct(id: Int) async throws -> MyProduct {
        try await api.request("marketplace/seller/me/products/\(id)/")
    }

    static func createMyProduct(_ input: ProductInput, images: [UploadImage] = []) async throws -> MyProduct {
        try await api.upload("marketplace/seller/me/products/",
                             fields: productFields(input), files: productImageFiles(images),
                             method: .post, useUploadHost: false)
    }

    static func updateMyProduct(id: Int, _ input: ProductInput, images: [UploadImage] = []) async throws -> MyProduct {
        try await api.upload("marketplace/seller/me/products/\(id)/",
                             fields: productFields(input), files: productImageFiles(images),
                             method: .patch, useUploadHost: false)
    }

    static func deleteMyProduct(id: Int) async throws {
        _ = try await api.requestData("marketplace/seller/me/products/\(id)/", method: .delete)
    }

    static func deleteMyProductImage(imageId: Int) async throws {
        _ = try await api.requestData("marketplace/seller/me/products/images/\(imageId)/", method: .delete)
    }

    // MARK: Seller team

    static func listTeam() async throws -> [TeamMember] {
        try await api.requestList("marketplace/seller/me/team/")
    }

    static func listTeamCached(cacheKey: String) async throws -> [TeamMember] {
        try await api.requestListCached("marketplace/seller/me/team/", cacheKey: cacheKey)
    }

    static func inviteTeamMember(email: String) async throws -> TeamMember {
        struct Body: Encodable { let email: String }
        return try await api.request("marketplace/seller/me/team/", method: .post,
                                     body: Body(email: email))
    }

    static func removeTeamMember(workerId: Int) async throws {
        _ = try await api.requestData("marketplace/seller/me/team/\(workerId)/", method: .delete)
    }

    // MARK: Helpers

    private static func esc(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? s
    }
}

/// A quiz answer is either a single string or a list of strings; encodes
/// to the matching JSON shape so `quiz_answers` round-trips like the RN
/// `Record<string, string | string[]>`.
enum MktQuizValue: Encodable, Equatable {
    case single(String)
    case multi([String])

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case let .single(s): try c.encode(s)
        case let .multi(a): try c.encode(a)
        }
    }
}
