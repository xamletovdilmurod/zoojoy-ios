import Foundation

/// All network calls for the Animals + Adoption + Catalog domain.
/// Mirrors the RN `lib/api/animals.ts`, `adoption.ts`, and
/// `adoption-requests.ts` modules one-for-one. Bodies are encoded with
/// the global `.convertToSnakeCase` strategy, so `Encodable` payloads
/// stay camelCase.
///
/// Multipart create/edit/photo/video/signature posts hit the MAIN host
/// (`useUploadHost: false`) because the RN code routes them through the
/// regular `api`/raw-`fetch` instance, not the `uploadApi` instance.
enum AnimalsAPI {
    private static var api: APIClient { .shared }

    // MARK: Catalog / list

    struct AnimalFilters {
        var species: String?
        var city: String?
        var listingType: String?
        var status: String?
        var q: String?
        var page: Int?
    }

    /// A page of listings + the total count, decoded leniently from
    /// EITHER a bare JSON array OR a DRF `{count,results:[…]}` envelope.
    /// Bad rows are skipped, so one malformed listing can't blank the
    /// catalog. `count` falls back to the row count when the payload
    /// isn't an envelope.
    struct AnimalPage {
        var results: [Animal]
        var count: Int
    }

    static func fetchAnimals(_ f: AnimalFilters = AnimalFilters()) async throws -> AnimalPage {
        let data = try await api.requestData("animals/", query: [
            "species": f.species,
            "city": f.city,
            "listing_type": f.listingType,
            "status": f.status,
            "q": f.q,
            "page": f.page.map(String.init),
        ])
        let rows: [Animal] = APIClient.decodeList(data)
        let count = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])
            .flatMap { $0?["count"] as? Int } ?? rows.count
        return AnimalPage(results: rows, count: count)
    }

    static func fetchAnimal(slug: String) async throws -> AnimalDetail {
        try await api.request("animals/\(esc(slug))/")
    }

    /// POST /animals/<slug>/save/ → { is_saved }.
    @discardableResult
    static func toggleSave(slug: String) async throws -> Bool {
        struct SaveResult: Decodable { let isSaved: Bool }
        let r: SaveResult = try await api.request("animals/\(esc(slug))/save/", method: .post)
        return r.isSaved
    }

    static func fetchSaved() async throws -> [Animal] {
        try await api.requestList("animals/saved/")
    }

    static func fetchMyAnimals() async throws -> AnimalPage {
        let data = try await api.requestData("animals/", query: ["mine": "1"])
        let rows: [Animal] = APIClient.decodeList(data)
        let count = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])
            .flatMap { $0?["count"] as? Int } ?? rows.count
        return AnimalPage(results: rows, count: count)
    }

    // MARK: Create / edit

    struct NewAnimalPayload {
        var title: String
        var species: String          // cat | dog | other
        var breed: String?
        var ageMonths: Int?
        var gender: String           // male | female
        var size: String?            // small | medium | large
        var color: String?
        var description: String
        var listingType: String      // adoption | sale | free
        var price: Int?
        var city: String?
        var isVaccinated: Bool
        var isSterilized: Bool
        var specialNeeds: String?
        var goodWithKids: Bool = false
        var goodWithPets: Bool = false
        var hypoallergenic: Bool = false
        var energyLevel: String? = nil    // low | medium | high
        var microchip: String? = nil
        var images: [UploadImage]
    }

    /// A locally-encoded JPEG ready for multipart upload.
    struct UploadImage {
        var data: Data
        var filename: String = "photo.jpg"
        var mime: String = "image/jpeg"
    }

    static func createAnimal(_ p: NewAnimalPayload) async throws -> AnimalDetail {
        var fields: [String: String] = [
            "title": p.title,
            "species": p.species,
            "gender": p.gender,
            "description": p.description,
            "listing_type": p.listingType,
            "is_vaccinated": p.isVaccinated ? "true" : "false",
            "is_sterilized": p.isSterilized ? "true" : "false",
            "good_with_kids": p.goodWithKids ? "true" : "false",
            "good_with_pets": p.goodWithPets ? "true" : "false",
            "hypoallergenic": p.hypoallergenic ? "true" : "false",
        ]
        if let v = p.breed, !v.isEmpty { fields["breed"] = v }
        if let v = p.ageMonths { fields["age_months"] = String(v) }
        if let v = p.size { fields["size"] = v }
        if let v = p.color, !v.isEmpty { fields["color"] = v }
        if let v = p.price { fields["price"] = String(v) }
        if let v = p.city, !v.isEmpty { fields["city"] = v }
        if let v = p.specialNeeds, !v.isEmpty { fields["special_needs"] = v }
        if let v = p.energyLevel, !v.isEmpty { fields["energy_level"] = v }
        if let v = p.microchip, !v.isEmpty { fields["microchip"] = v }

        let files = p.images.prefix(5).enumerated().map { idx, img in
            APIClient.MultipartFile(
                field: "uploaded_images",
                filename: img.filename.isEmpty ? "photo\(idx).jpg" : img.filename,
                mime: img.mime, data: img.data
            )
        }
        // The write endpoint echoes only the lean payload (slug, no `id`),
        // so decoding it straight into AnimalDetail throws. Grab the slug,
        // then re-read the full detail (which includes `id`).
        struct CreatedRef: Decodable { let slug: String }
        let ref: CreatedRef = try await api.upload("animals/", fields: fields, files: Array(files),
                                                   method: .post, useUploadHost: false)
        return try await fetchAnimal(slug: ref.slug)
    }

    static func addAnimalImages(slug: String, images: [UploadImage]) async throws -> AnimalDetail {
        let files = images.prefix(5).enumerated().map { idx, img in
            APIClient.MultipartFile(
                field: "uploaded_images",
                filename: img.filename.isEmpty ? "photo\(idx).jpg" : img.filename,
                mime: img.mime, data: img.data
            )
        }
        struct Ack: Decodable {}
        let _: Ack = try await api.upload("animals/\(esc(slug))/", files: Array(files),
                                          method: .patch, useUploadHost: false)
        return try await fetchAnimal(slug: slug)
    }

    struct AnimalPatch: Encodable {
        var title: String?
        var description: String?
        var price: Int?
        var status: String?
        var listingType: String?
        var breed: String?
        var city: String?
        var ageMonths: Int?
        var isVaccinated: Bool?
        var isSterilized: Bool?
        var specialNeeds: String?
        var goodWithKids: Bool?
        var goodWithPets: Bool?
        var hypoallergenic: Bool?
        var energyLevel: String?
        var microchip: String?
    }

    @discardableResult
    static func patchAnimal(slug: String, _ patch: AnimalPatch) async throws -> AnimalDetail {
        // The write endpoint echoes a lean payload without `id`, so decoding
        // the PATCH response straight into AnimalDetail throws keyNotFound.
        // Acknowledge it loosely, then re-read via the detail serializer
        // (which includes `id`) to return a complete, valid object.
        struct Ack: Decodable {}
        let _: Ack = try await api.request("animals/\(esc(slug))/", method: .patch, body: patch)
        return try await fetchAnimal(slug: slug)
    }

    /// PATCHes only the listing `status` (e.g. "active" / "closed").
    /// The write endpoint echoes a lean payload without `id`, so the
    /// response is decoded as just `{ status }` — callers flip their own
    /// local copy optimistically rather than rebuilding the full detail.
    @discardableResult
    static func setAnimalStatus(slug: String, status: String) async throws -> String {
        struct Result: Decodable { let status: String }
        let r: Result = try await api.request("animals/\(esc(slug))/", method: .patch,
                                              body: AnimalPatch(status: status))
        return r.status
    }

    static func deleteAnimal(slug: String) async throws {
        _ = try await api.requestData("animals/\(esc(slug))/", method: .delete)
    }

    static func deleteAnimalImage(slug: String, imageId: Int) async throws {
        _ = try await api.requestData("animals/\(esc(slug))/images/\(imageId)/", method: .delete)
    }

    // MARK: Guardian

    struct GuardianResult: Decodable { let id: Int; let status: String }

    @discardableResult
    static func becomeGuardian(slug: String, commitment: String) async throws -> GuardianResult {
        struct Body: Encodable { let commitment: String }
        return try await api.request("animals/\(esc(slug))/guardian/", method: .post,
                                     body: Body(commitment: commitment))
    }

    // MARK: Bulk

    enum BulkAction: String { case publish, unpublish, archive, delete }

    struct BulkResult: Decodable { let updated: Int }

    @discardableResult
    static func bulkAnimalAction(ids: [Int], action: BulkAction) async throws -> BulkResult {
        struct Body: Encodable { let ids: [Int]; let action: String }
        return try await api.request("animals/bulk/", method: .post,
                                     body: Body(ids: ids, action: action.rawValue))
    }

    // MARK: Pet diary

    static func fetchPetDiary(slug: String) async throws -> [PetDiaryEntry] {
        try await api.requestList("animals/\(esc(slug))/diary/")
    }

    struct NewDiaryEntry {
        var kind: DiaryKind
        var title: String = ""
        var body: String = ""
        var happenedAt: Date? = nil
        var nextReminderAt: Date? = nil
        var photo: UploadImage? = nil
    }

    static func createPetDiaryEntry(slug: String, _ e: NewDiaryEntry) async throws -> PetDiaryEntry {
        let iso = ISO8601DateFormatter()
        if let photo = e.photo {
            var fields: [String: String] = ["kind": e.kind.rawValue]
            if !e.title.isEmpty { fields["title"] = e.title }
            if !e.body.isEmpty { fields["body"] = e.body }
            if let d = e.happenedAt { fields["happened_at"] = iso.string(from: d) }
            if let d = e.nextReminderAt { fields["next_reminder_at"] = iso.string(from: d) }
            let file = APIClient.MultipartFile(field: "photo", filename: photo.filename,
                                               mime: photo.mime, data: photo.data)
            return try await api.upload("animals/\(esc(slug))/diary/", fields: fields,
                                        files: [file], method: .post, useUploadHost: false)
        }
        struct Body: Encodable {
            let kind: String
            let title: String
            let body: String
            let happenedAt: String
            let nextReminderAt: String
        }
        let body = Body(
            kind: e.kind.rawValue, title: e.title, body: e.body,
            happenedAt: e.happenedAt.map { iso.string(from: $0) } ?? "",
            nextReminderAt: e.nextReminderAt.map { iso.string(from: $0) } ?? ""
        )
        return try await api.request("animals/\(esc(slug))/diary/", method: .post, body: body)
    }

    static func deletePetDiaryEntry(slug: String, entryId: Int) async throws {
        _ = try await api.requestData("animals/\(esc(slug))/diary/\(entryId)/", method: .delete)
    }

    // MARK: Lost pets

    static func listLostPets(city: String? = nil) async throws -> [LostPetReport] {
        try await api.requestList("lost-pets/", query: ["city": city])
    }

    struct LostPetReportInput {
        var lastSeenLabel: String?
        var lastSeenLat: Double?
        var lastSeenLon: Double?
        var lastSeenAt: Date?
        var notes: String?
        var contact: String?
        var rewardSum: Double?
        var photo: UploadImage?
    }

    static func reportLostPet(slug: String, _ opts: LostPetReportInput) async throws -> LostPetReport {
        let iso = ISO8601DateFormatter()
        var fields: [String: String] = [:]
        if let v = opts.lastSeenLabel, !v.isEmpty { fields["last_seen_label"] = v }
        if let v = opts.lastSeenLat { fields["last_seen_lat"] = String(v) }
        if let v = opts.lastSeenLon { fields["last_seen_lon"] = String(v) }
        if let d = opts.lastSeenAt { fields["last_seen_at"] = iso.string(from: d) }
        if let v = opts.notes, !v.isEmpty { fields["notes"] = v }
        if let v = opts.contact, !v.isEmpty { fields["contact"] = v }
        if let v = opts.rewardSum { fields["reward_sum"] = String(Int(v)) }

        var files: [APIClient.MultipartFile] = []
        if let p = opts.photo {
            files.append(.init(field: "photo", filename: p.filename, mime: p.mime, data: p.data))
        }
        return try await api.upload("animals/\(esc(slug))/lost/", fields: fields,
                                    files: files, method: .post, useUploadHost: false)
    }

    static func resolveLostPet(reportId: Int, status: String) async throws -> LostPetReport {
        struct Body: Encodable { let status: String }
        return try await api.request("lost-pets/\(reportId)/resolve/", method: .post,
                                     body: Body(status: status))
    }

    // MARK: Adoption deals

    static func listAdoptionDeals() async throws -> [AdoptionDeal] {
        try await api.requestList("adoption-deals/")
    }

    static func getAdoptionDeal(dealId: Int) async throws -> AdoptionDealDetail {
        try await api.request("adoption-deals/\(dealId)/")
    }

    static func createAdoptionDeal(animalId: Int, receiverId: Int) async throws -> AdoptionDeal {
        struct Body: Encodable { let animalId: Int; let receiverId: Int }
        return try await api.request("adoption-deals/", method: .post,
                                     body: Body(animalId: animalId, receiverId: receiverId))
    }

    struct AdoptionReportInput {
        var videoData: Data
        var caption: String?
        var mode: RecordingMode = .normal
        var isLiveRecorded: Bool = true
        var latitude: Double?
        var longitude: Double?
    }

    static func submitAdoptionReport(dealId: Int, _ opts: AdoptionReportInput) async throws -> AdoptionReport {
        var fields: [String: String] = [
            "action": "report",
            "recording_mode": opts.mode.rawValue,
            "is_live_recorded": opts.isLiveRecorded ? "true" : "false",
        ]
        if let c = opts.caption, !c.isEmpty { fields["caption"] = c }
        if let lat = opts.latitude, let lon = opts.longitude {
            fields["location_consent"] = "true"
            fields["latitude"] = String(lat)
            fields["longitude"] = String(lon)
        }
        let file = APIClient.MultipartFile(field: "video", filename: "report.mp4",
                                           mime: "video/mp4", data: opts.videoData)
        return try await api.upload("adoption-deals/\(dealId)/", fields: fields,
                                    files: [file], method: .post, useUploadHost: false)
    }

    static func fileAdoptionConcern(dealId: Int, reason: String) async throws -> AdoptionDeal {
        struct Body: Encodable { let action = "concern"; let reason: String }
        return try await api.request("adoption-deals/\(dealId)/", method: .post,
                                     body: Body(reason: reason))
    }

    static func requestAdoptionVacation(dealId: Int, days: Int) async throws -> AdoptionDeal {
        struct Body: Encodable { let action = "vacation"; let days: Int }
        return try await api.request("adoption-deals/\(dealId)/", method: .post,
                                     body: Body(days: days))
    }

    static func markAdoptionComplete(dealId: Int) async throws -> AdoptionCompleteResult {
        struct Body: Encodable { let action = "complete" }
        return try await api.request("adoption-deals/\(dealId)/", method: .post, body: Body())
    }

    // MARK: Adoption requests

    static func listAdoptionRequests(role: String = "all") async throws -> [AdoptionRequest] {
        try await api.requestList("adoption-requests/", query: ["role": role])
    }

    static func getAdoptionRequest(id: Int) async throws -> AdoptionRequest {
        try await api.request("adoption-requests/\(id)/")
    }

    static func createAdoptionRequest(animalSlug: String, introMessage: String) async throws -> AdoptionRequest {
        struct Body: Encodable { let animal: String; let introMessage: String }
        return try await api.request("adoption-requests/", method: .post,
                                     body: Body(animal: animalSlug, introMessage: introMessage))
    }

    static func respondAdoptionRequest(id: Int, decision: String, note: String = "") async throws -> AdoptionRequest {
        struct Body: Encodable { let action = "respond"; let decision: String; let note: String }
        return try await api.request("adoption-requests/\(id)/", method: .post,
                                     body: Body(decision: decision, note: note))
    }

    /// Signs the agreement. The PNG is sent both as a base64 form field
    /// (`signature_b64`, prefix stripped) and as a multipart file
    /// (`signature_image`) so it works across backend revisions —
    /// mirrors the RN `signAdoptionRequest`.
    static func signAdoptionRequest(
        id: Int, signaturePNG: Data, obligations: [AgreementObligation]
    ) async throws -> AdoptionRequest {
        let rawB64 = signaturePNG.base64EncodedString()
        var fields: [String: String] = [
            "action": "sign",
            "signature_b64": rawB64,
        ]
        if let json = try? JSONEncoder().encode(obligations.map {
            ["key": $0.key, "label": $0.label, "confirmed": String($0.confirmed ?? false)]
        }), let s = String(data: json, encoding: .utf8) {
            fields["obligations"] = s
        }
        let file = APIClient.MultipartFile(field: "signature_image", filename: "signature.png",
                                           mime: "image/png", data: signaturePNG)
        return try await api.upload("adoption-requests/\(id)/", fields: fields,
                                    files: [file], method: .post, useUploadHost: false)
    }

    static func revokeAdoptionRequest(id: Int) async throws -> AdoptionRequest {
        struct Body: Encodable { let action = "revoke" }
        return try await api.request("adoption-requests/\(id)/", method: .post, body: Body())
    }

    static func cancelAdoptionRequest(id: Int) async throws -> AdoptionRequest {
        struct Body: Encodable { let action = "cancel" }
        return try await api.request("adoption-requests/\(id)/", method: .post, body: Body())
    }

    // MARK: Helpers

    private static func esc(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? s
    }
}

/// Shared error-string mapper used by every view-model in the domain.
@inline(__always)
func zjErrorMessage(_ error: Error) -> String {
    (error as? APIError)?.errorDescription ?? error.localizedDescription
}
