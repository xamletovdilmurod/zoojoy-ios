import Foundation

/// All network calls for the Volunteer-missions domain. Mirrors the RN
/// `lib/api/volunteer.ts` module one-for-one.
///
/// Mission lifecycle:
///   open ──apply──► (queue) ──accept──► assigned ──complete──► done
///
/// Re-applying after withdraw just flips the row back to PENDING; the UI
/// doesn't special-case that. Cover uploads route through the dedicated
/// upload host (matching the RN `multipart/form-data` create/patch).
enum VolunteerAPI {
    private static var api: APIClient { .shared }

    // MARK: - Filters

    /// Mirrors RN `MissionFilters`.
    struct MissionFilters {
        var kind: MissionKind? = nil
        var city: String? = nil
        var urgency: MissionUrgency? = nil
        /// "open" | "assigned" | "done" | "cancelled" | "all".
        var status: String? = nil
        var mine: Bool = false
    }

    // MARK: - Reads

    static func listMissions(_ filters: MissionFilters = .init(), cacheKey: String) async throws -> [Mission] {
        var query: [String: String?] = [:]
        if let kind = filters.kind { query["kind"] = kind.rawValue }
        if let city = filters.city, !city.isEmpty { query["city"] = city }
        if let urgency = filters.urgency { query["urgency"] = urgency.rawValue }
        if let status = filters.status { query["status"] = status }
        if filters.mine { query["mine"] = "1" }
        // requestListCached tolerates bare array OR DRF envelope and skips
        // bad rows; it also persists the raw bytes under `cacheKey`.
        return try await api.requestListCached("volunteer/missions/", query: query, cacheKey: cacheKey)
    }

    static func getMission(id: Int, cacheKey: String) async throws -> Mission {
        try await api.requestObjectCached("volunteer/missions/\(id)/", cacheKey: cacheKey)
    }

    static func listMyApplications(cacheKey: String) async throws -> [MissionApplication] {
        try await api.requestListCached("volunteer/missions/my_applications/", cacheKey: cacheKey)
    }

    static func listMissionApplications(missionId: Int, cacheKey: String) async throws -> [MissionApplication] {
        try await api.requestListCached("volunteer/missions/\(missionId)/applications/", cacheKey: cacheKey)
    }

    // MARK: - Writes

    @discardableResult
    static func applyToMission(missionId: Int, message: String) async throws -> MissionApplication {
        struct Body: Encodable { let message: String }
        return try await api.request("volunteer/missions/\(missionId)/apply/",
                                     method: .post, body: Body(message: message))
    }

    static func withdrawApplication(missionId: Int) async throws {
        _ = try await api.requestData("volunteer/missions/\(missionId)/withdraw/", method: .post)
    }

    @discardableResult
    static func acceptApplication(missionId: Int, appId: Int) async throws -> MissionApplication {
        try await api.request("volunteer/missions/\(missionId)/applications/\(appId)/accept/", method: .post)
    }

    @discardableResult
    static func completeMission(missionId: Int) async throws -> Mission {
        try await api.request("volunteer/missions/\(missionId)/complete/", method: .post)
    }

    static func deleteMission(id: Int) async throws {
        _ = try await api.requestData("volunteer/missions/\(id)/", method: .delete)
    }

    /// Create draft. Mirrors RN `MissionDraft` — only non-empty fields are
    /// sent. A cover image switches to multipart through the upload host;
    /// otherwise we POST plain JSON.
    struct MissionDraft {
        var kind: MissionKind = .foster
        var title: String = ""
        var description: String = ""
        var city: String = ""
        var urgency: MissionUrgency = .medium
        var deadline: String? = nil
        var contactPhone: String = ""
        var contactTelegram: String = ""
        var externalUrl: String = ""
        var rewardText: String = ""
        var cover: MissionCoverFile? = nil
    }

    static func createMission(_ draft: MissionDraft) async throws -> Mission {
        if let cover = draft.cover {
            return try await api.upload("volunteer/missions/",
                                        fields: fields(from: draft),
                                        files: [cover.multipart],
                                        method: .post)
        }
        return try await api.request("volunteer/missions/", method: .post, body: JSONDraft(draft))
    }

    /// Builds the text-field bag for multipart create/patch — drops empty
    /// strings, matching the RN `buildFormData` skip rules.
    private static func fields(from draft: MissionDraft) -> [String: String] {
        var f: [String: String] = [
            "kind": draft.kind.rawValue,
            "title": draft.title,
            "description": draft.description,
            "urgency": draft.urgency.rawValue,
        ]
        if !draft.city.isEmpty { f["city"] = draft.city }
        if let d = draft.deadline, !d.isEmpty { f["deadline"] = d }
        if !draft.contactPhone.isEmpty { f["contact_phone"] = draft.contactPhone }
        if !draft.contactTelegram.isEmpty { f["contact_telegram"] = draft.contactTelegram }
        if !draft.externalUrl.isEmpty { f["external_url"] = draft.externalUrl }
        if !draft.rewardText.isEmpty { f["reward_text"] = draft.rewardText }
        return f
    }

    /// JSON body for the no-cover create path; the `.convertToSnakeCase`
    /// encoder maps the camelCase keys. Empty strings are dropped to
    /// mirror the RN `v === ""` skip.
    private struct JSONDraft: Encodable {
        let kind: String
        let title: String
        let description: String
        let urgency: String
        let city: String?
        let deadline: String?
        let contactPhone: String?
        let contactTelegram: String?
        let externalUrl: String?
        let rewardText: String?

        init(_ d: MissionDraft) {
            kind = d.kind.rawValue
            title = d.title
            description = d.description
            urgency = d.urgency.rawValue
            city = d.city.isEmpty ? nil : d.city
            deadline = (d.deadline?.isEmpty ?? true) ? nil : d.deadline
            contactPhone = d.contactPhone.isEmpty ? nil : d.contactPhone
            contactTelegram = d.contactTelegram.isEmpty ? nil : d.contactTelegram
            externalUrl = d.externalUrl.isEmpty ? nil : d.externalUrl
            rewardText = d.rewardText.isEmpty ? nil : d.rewardText
        }
    }

    // MARK: - Volunteer profile (opt-in pool)

    static func getMyVolunteerProfile(cacheKey: String) async throws -> VolunteerProfile {
        try await api.requestObjectCached("volunteer/profile/me/", cacheKey: cacheKey)
    }

    @discardableResult
    static func updateMyVolunteerProfile(
        isActive: Bool, city: String, bio: String, skills: [MissionKind]
    ) async throws -> VolunteerProfile {
        struct Body: Encodable {
            let isActive: Bool
            let city: String
            let bio: String
            let skills: [String]
        }
        return try await api.request("volunteer/profile/me/", method: .patch,
                                     body: Body(isActive: isActive, city: city, bio: bio,
                                                skills: skills.map(\.rawValue)))
    }
}

/// Curator-requests API. Mirrors the RN `lib/api/curators.ts` module.
///
/// The list endpoint is single-scope server-side (visibility enforced by
/// viewer role). We re-bucket on the client into the four UI tabs; the
/// dataset is small enough that this avoids 4× round-trips on tab switch.
enum CuratorsAPI {
    private static var api: APIClient { .shared }

    /// Stable cache key for the single role-aware list the backend serves.
    /// Every scope is re-bucketed from this one cached payload, so a tab
    /// switch (or a cold relaunch) paints instantly from cache.
    static let listCacheKey = "curators.all"

    /// Client-side re-bucketing of the role-aware list into a UI scope.
    /// Mirrors the RN `listCuratorRequests` filter.
    static func bucket(_ rows: [CuratorRequest], scope: CuratorScope, meId: Int?) -> [CuratorRequest] {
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

    /// Fetch + cache every request the viewer can see (the raw list under
    /// `listCacheKey`), then bucket it client-side. `meId` lets us
    /// recognise "mine" / "assigned" without an extra /auth/me/ round-trip.
    static func listCuratorRequests(scope: CuratorScope = .open, meId: Int? = nil) async throws -> [CuratorRequest] {
        let rows = try await fetchAll()
        return bucket(rows, scope: scope, meId: meId)
    }

    /// Synchronous cached read of the full list (instant paint on appear).
    static func cachedAll() -> [CuratorRequest] {
        ResponseCache.shared.list(for: listCacheKey) ?? []
    }

    /// The list view doesn't expose a detail endpoint — refetch the list
    /// and pluck the row (same backend cost a detail call would have).
    static func getCuratorRequest(id: Int) async throws -> CuratorRequest {
        let rows = try await fetchAll()
        guard let row = rows.first(where: { $0.id == id }) else {
            throw APIError.server(status: 404, message: "Запрос не найден")
        }
        return row
    }

    /// Mirrors RN `CreateCuratorRequestInput`. `animalSlug` is the slug
    /// string (backend uses a SlugRelatedField), `shelterId` the PK.
    @discardableResult
    static func createCuratorRequest(
        reason: CuratorReason, description: String,
        shelterId: Int? = nil, animalSlug: String? = nil
    ) async throws -> CuratorRequest {
        struct Body: Encodable {
            let reason: String
            let description: String
            let shelter: Int?
            let animal: String?
        }
        let body = Body(reason: reason.rawValue, description: description,
                        shelter: shelterId,
                        animal: (animalSlug?.isEmpty ?? true) ? nil : animalSlug)
        return try await api.request("curator-requests/", method: .post, body: body)
    }

    @discardableResult
    static func assignCuratorRequest(id: Int) async throws -> CuratorRequest {
        try await api.request("curator-requests/\(id)/assign/", method: .post)
    }

    @discardableResult
    static func resolveCuratorRequest(id: Int, note: String) async throws -> CuratorRequest {
        struct Body: Encodable { let resolutionNote: String }
        return try await api.request("curator-requests/\(id)/resolve/",
                                     method: .post, body: Body(resolutionNote: note))
    }

    private static func fetchAll() async throws -> [CuratorRequest] {
        try await api.requestListCached("curator-requests/", cacheKey: listCacheKey)
    }
}
