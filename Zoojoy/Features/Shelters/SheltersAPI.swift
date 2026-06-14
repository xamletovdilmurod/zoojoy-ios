import Foundation

/// All network calls for the Shelters + Donations + shelter-staff
/// dashboard domain. Mirrors the RN `lib/api/shelters.ts`,
/// `lib/api/shelter.ts`, `lib/api/donations.ts`, plus the curator and
/// shelter-queue subsets of `lib/api/curators.ts` and
/// `lib/api/adoption-requests.ts`, one-for-one.
///
/// Bodies are encoded with the global `.convertToSnakeCase` strategy, so
/// `Encodable` payloads stay camelCase. Multipart profile updates route
/// through the MAIN host (`useUploadHost: false`) because the RN code
/// posts the shelter `FormData` through the regular `api` instance.
enum SheltersAPI {
    private static var api: APIClient { .shared }

    // MARK: - Cache keys

    /// Stable ResponseCache keys per screen — read synchronously on appear
    /// for instant paint, then refreshed in the background.
    enum CacheKey {
        static let shelters = "shelters.list"
        static func shelter(_ slug: String) -> String { "shelter.\(slug)" }
        static let dashboard = "shelter.dashboard"
        static let inbox = "shelter.inbox"
        static let members = "shelter.members"
        static let donations = "shelter.donations"
        static let requests = "shelter.requests"
        static func request(_ id: Int) -> String { "shelter.request.\(id)" }
        static let curators = "shelter.curators"
        static let animals = "shelter.animals"
        static let stories = "shelter.stories"
    }

    // MARK: - Public shelters (shelters.ts)

    /// `GET /shelters/` — cache-then-fresh. Tolerates a bare array or a DRF
    /// page wrapper and skips bad rows.
    static func listShelters() async throws -> [Shelter] {
        try await api.requestListCached("shelters/", cacheKey: CacheKey.shelters)
    }

    static func getShelter(slug: String) async throws -> Shelter {
        try await api.requestObjectCached("shelters/\(esc(slug))/", cacheKey: CacheKey.shelter(slug))
    }

    /// Absolute URL of the shelter-donation QR PNG. Append `?amount=` to
    /// pre-fill the amount inside the QR payload. Mirrors RN
    /// `shelterDonationQrUrl`.
    static func donationQrURL(shelterId: Int, amount: Int? = nil) -> URL {
        let base = APIClient.baseURL.appendingPathComponent("shelters/\(shelterId)/donation-qr/")
        if let amount, amount > 0 {
            var comps = URLComponents(url: base, resolvingAgainstBaseURL: false)
            comps?.queryItems = [URLQueryItem(name: "amount", value: String(amount))]
            return comps?.url ?? base
        }
        return base
    }

    // MARK: - Dashboard (shelter.ts)

    static func getShelterDashboard() async throws -> ShelterDashboard {
        try await api.requestObjectCached("shelter/me/dashboard/", cacheKey: CacheKey.dashboard)
    }

    /// Shelter staff inbox — every conversation attached to the shelter the
    /// caller administers. Cache-then-fresh; tolerates a bare array or a
    /// page wrapper and skips bad rows.
    static func getShelterInbox() async throws -> [ShelterConversation] {
        try await api.requestListCached("shelter/me/inbox/", cacheKey: CacheKey.inbox)
    }

    // MARK: - Shelter profile editor (shelter.ts)

    /// PATCH /shelter/me/update/ — multipart so logo / cover travel with
    /// the text fields. Mirrors RN `updateMyShelter`.
    struct ShelterProfilePatch {
        var name: String?
        var description: String?
        var city: String?
        var address: String?
        var phone: String?
        var telegram: String?
        var instagram: String?
        var website: String?
        var logo: ShelterUploadFile? = nil
        var cover: ShelterUploadFile? = nil
    }

    @discardableResult
    static func updateMyShelter(_ patch: ShelterProfilePatch) async throws -> ShelterDashboard.Profile {
        var fields: [String: String] = [:]
        if let v = patch.name { fields["name"] = v }
        if let v = patch.description { fields["description"] = v }
        if let v = patch.city { fields["city"] = v }
        if let v = patch.address { fields["address"] = v }
        if let v = patch.phone { fields["phone"] = v }
        if let v = patch.telegram { fields["telegram"] = v }
        if let v = patch.instagram { fields["instagram"] = v }
        if let v = patch.website { fields["website"] = v }
        var files: [APIClient.MultipartFile] = []
        if let logo = patch.logo { files.append(logo.multipart) }
        if let cover = patch.cover { files.append(cover.multipart) }
        return try await api.upload("shelter/me/update/", fields: fields, files: files,
                                    method: .patch, useUploadHost: false)
    }

    // MARK: - Shelter team / members (shelter.ts)

    static func getShelterMembers() async throws -> [ShelterMember] {
        try await api.requestListCached("shelter/me/members/", cacheKey: CacheKey.members)
    }

    struct ShelterMemberFlags: Encodable {
        var canPostStories: Bool?
        var canManageAnimals: Bool?
        var canManageChats: Bool?
    }

    static func addShelterMember(
        username: String, role: ShelterMemberRole, flags: ShelterMemberFlags = .init()
    ) async throws -> ShelterMember {
        struct Body: Encodable {
            let username: String
            let role: String
            let canPostStories: Bool?
            let canManageAnimals: Bool?
            let canManageChats: Bool?
        }
        let body = Body(username: username, role: role.rawValue,
                        canPostStories: flags.canPostStories,
                        canManageAnimals: flags.canManageAnimals,
                        canManageChats: flags.canManageChats)
        return try await api.request("shelter/me/members/", method: .post, body: body)
    }

    struct ShelterMemberPatch: Encodable {
        var role: String?
        var canPostStories: Bool?
        var canManageAnimals: Bool?
        var canManageChats: Bool?
    }

    @discardableResult
    static func updateShelterMember(id: Int, _ patch: ShelterMemberPatch) async throws -> ShelterMember {
        try await api.request("shelter/me/members/\(id)/", method: .patch, body: patch)
    }

    static func removeShelterMember(id: Int) async throws {
        _ = try await api.requestData("shelter/me/members/\(id)/", method: .delete)
    }

    // MARK: - Donations (donations.ts)

    static func getMyShelterDonations() async throws -> ShelterDonationsResponse {
        try await api.requestObjectCached("shelter/me/donations/", cacheKey: CacheKey.donations)
    }

    // MARK: - Shelter-staff adoption queue (adoption-requests.ts)

    /// Adoption requests for the shelter the caller administers. Tries the
    /// `?for_shelter=me` filter first (cache-then-fresh), then falls back to
    /// `?role=received`.
    static func getMyShelterAdoptionRequests() async throws -> [ShelterRequest] {
        do {
            return try await api.requestListCached(
                "adoption-requests/", query: ["for_shelter": "me"], cacheKey: CacheKey.requests)
        } catch {
            return try await api.requestListCached(
                "adoption-requests/", query: ["role": "received"], cacheKey: CacheKey.requests)
        }
    }

    static func getShelterRequest(id: Int) async throws -> ShelterRequest {
        try await api.requestObjectCached("adoption-requests/\(id)/", cacheKey: CacheKey.request(id))
    }

    /// POST /adoption-requests/<id>/ action=respond. `decision` is
    /// "approve" or "decline".
    @discardableResult
    static func respondShelterRequest(id: Int, decision: String, note: String = "") async throws -> ShelterRequest {
        struct Body: Encodable { let action = "respond"; let decision: String; let note: String }
        return try await api.request("adoption-requests/\(id)/", method: .post,
                                     body: Body(decision: decision, note: note))
    }

    /// POST /adoption-requests/<id>/status/ — move to a new triage status.
    @discardableResult
    static func setRequestStatus(id: Int, status: ShelterRequestStatus, note: String = "") async throws -> ShelterRequest {
        struct Body: Encodable { let status: String; let note: String }
        return try await api.request("adoption-requests/\(id)/status/", method: .post,
                                     body: Body(status: status.rawValue, note: note))
    }

    /// POST /adoption-requests/<id>/priority/ — 0 = normal, 1+ = elevated.
    @discardableResult
    static func setRequestPriority(id: Int, priority: Int) async throws -> ShelterRequest {
        struct Body: Encodable { let priority: Int }
        return try await api.request("adoption-requests/\(id)/priority/", method: .post,
                                     body: Body(priority: priority))
    }

    /// POST /adoption-requests/<id>/assign/ — assign (or clear, nil) a curator.
    @discardableResult
    static func assignRequest(id: Int, userId: Int?) async throws -> ShelterRequest {
        struct Body: Encodable { let userId: Int? }
        return try await api.request("adoption-requests/\(id)/assign/", method: .post,
                                     body: Body(userId: userId))
    }

    // MARK: - Curator requests (curators.ts)

    enum CuratorScope { case open, mine, assigned, resolved }

    /// Fetch every curator request the viewer may see, bucketed client-side.
    /// The backend already enforces visibility — this is just UI grouping.
    /// The full list is cached under one key (the scopes are derived from it),
    /// so switching scopes never re-paints from cold.
    static func listCuratorRequests(scope: CuratorScope = .open, meId: Int? = nil) async throws -> [CuratorRequest] {
        let rows: [CuratorRequest] = try await api.requestListCached(
            "curator-requests/", cacheKey: CacheKey.curators)
        return bucketCuratorRequests(rows, scope: scope, meId: meId)
    }

    /// Client-side bucketing shared by the network fetch and the cached-read
    /// path so the curators screen can paint instantly from cache.
    static func bucketCuratorRequests(_ rows: [CuratorRequest], scope: CuratorScope, meId: Int?) -> [CuratorRequest] {
        switch scope {
        case .open:
            return rows.filter { $0.status == .open }
        case .resolved:
            return rows.filter { $0.status == .resolved || $0.status == .closed }
        case .mine:
            guard let meId else { return rows }
            return rows.filter { $0.requester.id == meId }
        case .assigned:
            guard let meId else { return rows.filter { $0.status == .assigned } }
            return rows.filter { $0.status == .assigned && $0.assignedTo?.id == meId }
        }
    }

    @discardableResult
    static func assignCuratorRequest(id: Int) async throws -> CuratorRequest {
        try await api.request("curator-requests/\(id)/assign/", method: .post)
    }

    @discardableResult
    static func resolveCuratorRequest(id: Int, note: String) async throws -> CuratorRequest {
        struct Body: Encodable { let resolutionNote: String }
        return try await api.request("curator-requests/\(id)/resolve/", method: .post,
                                     body: Body(resolutionNote: note))
    }

    // MARK: - Stories (stories.ts subset used by the staff screen)

    static func listStories() async throws -> [ShelterStory] {
        try await api.requestListCached("stories/", cacheKey: CacheKey.stories)
    }

    /// POST /stories/ — text + a single image or video + kind. Mirrors the
    /// RN `postStory` happy path (no multi-frame carousel / poll here).
    static func postStory(
        kind: ShelterStoryKind,
        caption: String,
        media: ShelterUploadFile,
        durationHours: Int? = nil
    ) async throws -> ShelterStory {
        var fields: [String: String] = ["kind": kind.rawValue]
        if !caption.isEmpty { fields["caption"] = caption }
        if let h = durationHours { fields["duration_hours"] = String(h) }
        return try await api.upload("stories/", fields: fields, files: [media.multipart],
                                    method: .post, useUploadHost: false)
    }

    static func deleteStory(id: Int) async throws {
        _ = try await api.requestData("stories/\(id)/action/", method: .delete)
    }

    // MARK: - Helpers

    private static func esc(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? s
    }
}

/// A locally-encoded media file ready for multipart upload (logo, cover,
/// story image/video). Mirrors the Channels domain's upload-file helper.
struct ShelterUploadFile {
    var field: String
    var data: Data
    var filename: String
    var mime: String

    var multipart: APIClient.MultipartFile {
        .init(field: field, filename: filename, mime: mime, data: data)
    }
}
