import Foundation

/// Full `GET /animals/<slug>/` payload — the shared `Animal` plus the
/// extra fields the detail page needs. Mirrors the RN `AnimalDetail`
/// interface. Decoded with the global `.convertFromSnakeCase` strategy
/// so properties stay camelCase.
///
/// Decoding is deliberately defensive: only `id`/`slug` are required, and
/// every other field carries a default so a leaner-than-expected payload
/// (or one field arriving in an unexpected type) never blanks out the
/// detail screen.
struct AnimalDetail: Codable, Identifiable, Equatable {
    let id: Int
    let slug: String
    var title: String = ""
    var species: Species = .other
    var breed: String = ""
    var ageMonths: Int? = nil
    var gender: String = ""
    var listingType: ListingType = .adoption
    var price: Double? = nil
    var status: String = ""
    var city: String = ""
    var isVaccinated: Bool = false
    var isSterilized: Bool = false
    var goodWithKids: Bool = false
    var goodWithPets: Bool = false
    var hypoallergenic: Bool = false
    var energyLevel: String? = nil
    var microchip: String? = nil
    var viewsCount: Int = 0
    var primaryImage: String? = nil
    var isSaved: Bool = false
    var owner: Animal.Owner = .init(id: 0, displayName: "", avatarUrl: nil)
    var createdAt: Date? = nil
    var description: String = ""
    var specialNeeds: String = ""

    var images: [AnimalImage] = []
    var updatedAt: Date? = nil
    var shelter: Shelter? = nil
    var interestedChatsCount: Int? = nil
    /// Active lost-pet report inlined on the detail payload when the
    /// pet is currently flagged lost. Drives the amber alert card.
    var lostReport: LostPetReport? = nil

    struct AnimalImage: Codable, Equatable, Identifiable {
        let id: Int
        var imageUrl: String = ""
        var isPrimary: Bool = false
        var url: URL? { imageUrl.isEmpty ? nil : URL(string: imageUrl) }
    }

    struct Shelter: Codable, Equatable {
        let id: Int
        var slug: String = ""
        var name: String = ""
        var isVerified: Bool = false
    }

    var imageURL: URL? { primaryImage.flatMap(URL.init(string:)) }

    /// Photo URLs in display order — primary first, then the rest;
    /// falls back to `primaryImage` when `images` is empty.
    var gallery: [String] {
        var urls = images
            .sorted { ($0.isPrimary ? 1 : 0) > ($1.isPrimary ? 1 : 0) }
            .map(\.imageUrl)
            .filter { !$0.isEmpty }
        if urls.isEmpty, let primary = primaryImage { urls.append(primary) }
        return urls
    }

    var isClosed: Bool { status == "closed" }

    /// "Метис · Ташкент · 24 мес" subtitle, matching the RN detail header.
    var headerLine: String {
        var parts: [String] = [breed.isEmpty ? "Метис" : breed, city]
        if let age = ageMonths { parts.append("\(age) мес") }
        return parts.joined(separator: " · ")
    }
}

// MARK: - Diary

enum DiaryKind: String, Codable, CaseIterable {
    case vaccine, vet, weight, feeding, behavior, milestone, note

    init(from decoder: Decoder) throws {
        let raw = (try? decoder.singleValueContainer().decode(String.self)) ?? ""
        self = DiaryKind(rawValue: raw) ?? .note
    }

    var label: String {
        switch self {
        case .vaccine: return "Вакцина"
        case .vet: return "Визит к врачу"
        case .weight: return "Вес"
        case .feeding: return "Питание"
        case .behavior: return "Поведение"
        case .milestone: return "Важный момент"
        case .note: return "Заметка"
        }
    }

    var symbol: String {
        switch self {
        case .vaccine: return "shield.lefthalf.filled"
        case .vet: return "cross.case"
        case .weight: return "chart.line.uptrend.xyaxis"
        case .feeding: return "cup.and.saucer"
        case .behavior: return "face.smiling"
        case .milestone: return "star"
        case .note: return "square.and.pencil"
        }
    }
}

struct PetDiaryEntry: Codable, Identifiable, Equatable {
    let id: Int
    var kind: DiaryKind = .note
    var kindLabel: String = ""
    var title: String = ""
    var body: String = ""
    var photoUrl: String? = nil
    var author: Author? = nil
    var happenedAt: Date = .distantPast
    var nextReminderAt: Date? = nil
    var createdAt: Date? = nil
    var updatedAt: Date? = nil

    struct Author: Codable, Equatable {
        let id: Int
        var username: String? = nil
        var displayName: String? = nil
        var avatarUrl: String? = nil
    }

    var photoURL: URL? { photoUrl.flatMap(URL.init(string:)) }
}

// MARK: - Lost pets

enum LostPetStatus: String, Codable {
    case active, found, cancelled
    init(from decoder: Decoder) throws {
        let raw = (try? decoder.singleValueContainer().decode(String.self)) ?? ""
        self = LostPetStatus(rawValue: raw) ?? .active
    }
}

struct LostPetReport: Codable, Identifiable, Equatable {
    let id: Int
    var animal: LostAnimal = .init(id: 0)
    var reporter: Reporter? = nil
    var status: LostPetStatus = .active
    var lastSeenLabel: String = ""
    var lastSeenLat: Double? = nil
    var lastSeenLon: Double? = nil
    var lastSeenAt: Date? = nil
    var notes: String = ""
    var contact: String = ""
    var rewardSum: Double = 0
    var photoUrl: String? = nil
    var notifiedCount: Int = 0
    var createdAt: Date = .distantPast
    var resolvedAt: Date? = nil

    struct LostAnimal: Codable, Equatable {
        let id: Int
        var slug: String = ""
        var title: String = ""
        var species: String = ""
        var city: String = ""
        var primaryImageUrl: String? = nil
    }

    struct Reporter: Codable, Equatable {
        let id: Int
        var username: String? = nil
        var displayName: String? = nil
        var avatarUrl: String? = nil
    }

    var photoURL: URL? {
        (photoUrl ?? animal.primaryImageUrl).flatMap(URL.init(string:))
    }
}

// MARK: - Adoption deals

enum AdoptionPenalty: String, Codable {
    case green, yellow, orange, red
    init(from decoder: Decoder) throws {
        let raw = (try? decoder.singleValueContainer().decode(String.self)) ?? ""
        self = AdoptionPenalty(rawValue: raw) ?? .green
    }
    var label: String {
        switch self {
        case .green: return "В порядке"
        case .yellow: return "Напоминание"
        case .orange: return "Предупреждение"
        case .red: return "Чёрный список"
        }
    }
    var headline: String {
        switch self {
        case .green: return "Всё хорошо"
        case .yellow: return "Скоро нужен отчёт"
        case .orange: return "Срочно: нужен отчёт"
        case .red: return "Сделка переведена в архив"
        }
    }
}

enum AdoptionStatus: String, Codable {
    case active, completed, abandoned
    init(from decoder: Decoder) throws {
        let raw = (try? decoder.singleValueContainer().decode(String.self)) ?? ""
        self = AdoptionStatus(rawValue: raw) ?? .active
    }
}

enum RecordingMode: String, Codable {
    case normal, selfie, gallery
    init(from decoder: Decoder) throws {
        let raw = (try? decoder.singleValueContainer().decode(String.self)) ?? ""
        self = RecordingMode(rawValue: raw) ?? .normal
    }
}

struct AdoptionDealUser: Codable, Equatable, Identifiable {
    let id: Int
    var username: String = ""
    var displayName: String = ""
    var avatarUrl: String? = nil
    var verifiedTier: String? = nil

    var name: String { displayName.isEmpty ? username : displayName }
}

struct AdoptionReport: Codable, Identifiable, Equatable {
    let id: Int
    var videoUrl: String? = nil
    var caption: String = ""
    var recordingMode: RecordingMode = .normal
    var isLiveRecorded: Bool = false
    var aiPetVisible: Bool? = nil
    var aiOwnerVisible: Bool? = nil
    var aiSafetyOk: Bool? = nil
    var aiSummary: String = ""
    var aiFramesChecked: Int = 0
    var createdAt: Date = .distantPast

    var videoURL: URL? { videoUrl.flatMap(URL.init(string:)) }
}

struct AdoptionConcern: Codable, Identifiable, Equatable {
    let id: Int
    var raisedBy: AdoptionDealUser = .init(id: 0)
    var reason: String = ""
    var resolved: Bool = false
    var createdAt: Date = .distantPast
}

struct AdoptionDeal: Codable, Identifiable, Equatable {
    let id: Int
    var animal: DealAnimal = .init(id: 0)
    var giver: AdoptionDealUser = .init(id: 0)
    var receiver: AdoptionDealUser = .init(id: 0)
    var status: AdoptionStatus = .active
    var penaltyLevel: AdoptionPenalty = .green
    var startedAt: Date = .distantPast
    var lastReportAt: Date? = nil
    var completedAt: Date? = nil
    var vacationUntil: Date? = nil
    var vacationUsed: Bool = false
    var reportsCount: Int = 0
    var daysSinceLastReport: Int = 0
    var isOnVacation: Bool = false
    var lastReport: AdoptionReport? = nil

    struct DealAnimal: Codable, Equatable {
        let id: Int
        var slug: String = ""
        var title: String = ""
        var primaryImageUrl: String? = nil
        var imageURL: URL? { primaryImageUrl.flatMap(URL.init(string:)) }
    }
}

struct AdoptionDealDetail: Codable, Equatable {
    var deal: AdoptionDeal = .init(id: 0)
    var reports: [AdoptionReport] = []
    var concerns: [AdoptionConcern] = []
}

/// `markAdoptionComplete` returns either a deal or `{ awaiting: ... }`.
enum AdoptionCompleteResult: Decodable {
    case deal(AdoptionDeal)
    case awaiting(String)

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: DynamicKey.self)
        if let awaiting = try? c.decode(String.self, forKey: DynamicKey("awaiting")) {
            self = .awaiting(awaiting)
            return
        }
        self = .deal(try AdoptionDeal(from: decoder))
    }

    private struct DynamicKey: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init(_ s: String) { stringValue = s }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }
}

// MARK: - Adoption requests + agreement

enum AdoptionRequestStatus: String, Codable {
    case pending, approved, declined, signed, revoked, cancelled
    case underReview = "under_review"
    case infoRequired = "info_required"

    init(from decoder: Decoder) throws {
        let raw = (try? decoder.singleValueContainer().decode(String.self)) ?? ""
        self = AdoptionRequestStatus(rawValue: raw) ?? .pending
    }

    var label: String {
        switch self {
        case .pending: return "Ждёт ответа"
        case .approved: return "Одобрено · ждём подписи"
        case .declined: return "Отклонено"
        case .signed: return "Подписано"
        case .revoked: return "Отозвано"
        case .cancelled: return "Отменено"
        case .underReview: return "Приют рассматривает заявку"
        case .infoRequired: return "Нужны документы"
        }
    }
}

struct AdoptionParty: Codable, Equatable, Identifiable {
    let id: Int
    var username: String = ""
    var displayName: String = ""
    var avatarUrl: String? = nil
    var verifiedTier: String? = nil
    var dateJoined: Date? = nil
    var pawsBalance: Int? = nil

    var name: String { displayName.isEmpty ? username : displayName }
}

struct AdoptionAnimalSummary: Codable, Equatable {
    let id: Int
    var slug: String = ""
    var title: String = ""
    var species: String = ""
    var primaryImageUrl: String? = nil
    var imageURL: URL? { primaryImageUrl.flatMap(URL.init(string:)) }
}

struct AdopterTrust: Codable, Equatable {
    var completedDeals: Int = 0
    var activeDeals: Int = 0
    var abandonedDeals: Int = 0
    var isBlacklisted: Bool = false
}

struct AgreementObligation: Codable, Equatable, Identifiable {
    let key: String
    var label: String = ""
    var confirmed: Bool? = nil
    var id: String { key }
}

struct AdoptionAgreement: Codable, Equatable, Identifiable {
    let id: Int
    var pdfUrl: String? = nil
    var signatureUrl: String? = nil
    var rulesVersion: String = ""
    var rulesTextRu: String = ""
    var rulesTextEn: String = ""
    var rulesTextUz: String = ""
    var obligationsJson: [AgreementObligation] = []
    var ownerSignedAt: Date? = nil
    var createdAt: Date? = nil

    var pdfURL: URL? { pdfUrl.flatMap(URL.init(string:)) }
}

struct AgreementContextAnimal: Codable, Equatable {
    let id: Int
    var slug: String = ""
    var title: String = ""
    var species: String = ""
    var primaryImageUrl: String? = nil
    var gender: String = ""
    var owner: AdoptionParty = .init(id: 0)
    var imageURL: URL? { primaryImageUrl.flatMap(URL.init(string:)) }
}

struct AgreementContext: Codable, Equatable {
    var animal: AgreementContextAnimal = .init(id: 0)
    var rulesVersion: String = ""
    var rulesTextRu: String = ""
    var rulesTextEn: String = ""
    var rulesTextUz: String = ""
    var obligations: [AgreementObligation] = []
    var coolingOffHours: Int = 0
}

struct AdoptionRequest: Codable, Identifiable, Equatable {
    let id: Int
    var animal: AdoptionAnimalSummary = .init(id: 0)
    var requester: AdoptionParty = .init(id: 0)
    var owner: AdoptionParty = .init(id: 0)
    var status: AdoptionRequestStatus = .pending
    var introMessage: String = ""
    var ownerReplyNote: String = ""
    var createdAt: Date? = nil
    var ownerRepliedAt: Date? = nil
    var signedAt: Date? = nil
    var revokedAt: Date? = nil
    var inCoolingOff: Bool = false
    var agreement: AdoptionAgreement? = nil
    var adopterTrust: AdopterTrust = .init()
    var agreementContext: AgreementContext? = nil
}
