import Foundation

/// Full `GET /animals/<slug>/` payload — the shared `Animal` plus the
/// extra fields the detail page needs. Mirrors the RN `AnimalDetail`
/// interface. Decoded with the global `.convertFromSnakeCase` strategy
/// so properties stay camelCase.
struct AnimalDetail: Codable, Identifiable, Equatable {
    let id: Int
    let slug: String
    let title: String
    let species: Species
    let breed: String
    let ageMonths: Int?
    let gender: String
    let listingType: ListingType
    let price: Double?
    let status: String
    let city: String
    let isVaccinated: Bool
    let isSterilized: Bool
    let viewsCount: Int
    let primaryImage: String?
    let isSaved: Bool
    let owner: Animal.Owner
    let createdAt: Date
    let description: String
    let specialNeeds: String

    let images: [AnimalImage]
    let updatedAt: Date?
    let shelter: Shelter?
    let interestedChatsCount: Int?
    /// Active lost-pet report inlined on the detail payload when the
    /// pet is currently flagged lost. Drives the amber alert card.
    let lostReport: LostPetReport?

    struct AnimalImage: Codable, Equatable, Identifiable {
        let id: Int
        let imageUrl: String
        let isPrimary: Bool
        var url: URL? { URL(string: imageUrl) }
    }

    struct Shelter: Codable, Equatable {
        let id: Int
        let slug: String
        let name: String
        let isVerified: Bool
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
        let raw = try decoder.singleValueContainer().decode(String.self)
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
    let kind: DiaryKind
    let kindLabel: String
    let title: String
    let body: String
    let photoUrl: String?
    let author: Author?
    let happenedAt: Date
    let nextReminderAt: Date?
    let createdAt: Date
    let updatedAt: Date?

    struct Author: Codable, Equatable {
        let id: Int
        let username: String?
        let displayName: String?
        let avatarUrl: String?
    }

    var photoURL: URL? { photoUrl.flatMap(URL.init(string:)) }
}

// MARK: - Lost pets

enum LostPetStatus: String, Codable {
    case active, found, cancelled
    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = LostPetStatus(rawValue: raw) ?? .active
    }
}

struct LostPetReport: Codable, Identifiable, Equatable {
    let id: Int
    let animal: LostAnimal
    let reporter: Reporter?
    let status: LostPetStatus
    let lastSeenLabel: String
    let lastSeenLat: Double?
    let lastSeenLon: Double?
    let lastSeenAt: Date?
    let notes: String
    let contact: String
    let rewardSum: Double
    let photoUrl: String?
    let notifiedCount: Int
    let createdAt: Date
    let resolvedAt: Date?

    struct LostAnimal: Codable, Equatable {
        let id: Int
        let slug: String
        let title: String
        let species: String
        let city: String
        let primaryImageUrl: String?
    }

    struct Reporter: Codable, Equatable {
        let id: Int
        let username: String?
        let displayName: String?
        let avatarUrl: String?
    }

    var photoURL: URL? {
        (photoUrl ?? animal.primaryImageUrl).flatMap(URL.init(string:))
    }
}

// MARK: - Adoption deals

enum AdoptionPenalty: String, Codable {
    case green, yellow, orange, red
    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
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
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = AdoptionStatus(rawValue: raw) ?? .active
    }
}

enum RecordingMode: String, Codable {
    case normal, selfie, gallery
    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = RecordingMode(rawValue: raw) ?? .normal
    }
}

struct AdoptionDealUser: Codable, Equatable, Identifiable {
    let id: Int
    let username: String
    let displayName: String
    let avatarUrl: String?
    let verifiedTier: String?

    var name: String { displayName.isEmpty ? username : displayName }
}

struct AdoptionReport: Codable, Identifiable, Equatable {
    let id: Int
    let videoUrl: String?
    let caption: String
    let recordingMode: RecordingMode
    let isLiveRecorded: Bool
    let aiPetVisible: Bool?
    let aiOwnerVisible: Bool?
    let aiSafetyOk: Bool?
    let aiSummary: String
    let aiFramesChecked: Int
    let createdAt: Date

    var videoURL: URL? { videoUrl.flatMap(URL.init(string:)) }
}

struct AdoptionConcern: Codable, Identifiable, Equatable {
    let id: Int
    let raisedBy: AdoptionDealUser
    let reason: String
    let resolved: Bool
    let createdAt: Date
}

struct AdoptionDeal: Codable, Identifiable, Equatable {
    let id: Int
    let animal: DealAnimal
    let giver: AdoptionDealUser
    let receiver: AdoptionDealUser
    let status: AdoptionStatus
    let penaltyLevel: AdoptionPenalty
    let startedAt: Date
    let lastReportAt: Date?
    let completedAt: Date?
    let vacationUntil: Date?
    let vacationUsed: Bool
    let reportsCount: Int
    let daysSinceLastReport: Int
    let isOnVacation: Bool
    let lastReport: AdoptionReport?

    struct DealAnimal: Codable, Equatable {
        let id: Int
        let slug: String
        let title: String
        let primaryImageUrl: String?
        var imageURL: URL? { primaryImageUrl.flatMap(URL.init(string:)) }
    }
}

struct AdoptionDealDetail: Codable, Equatable {
    let deal: AdoptionDeal
    let reports: [AdoptionReport]
    let concerns: [AdoptionConcern]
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
        let raw = try decoder.singleValueContainer().decode(String.self)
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
    let username: String
    let displayName: String
    let avatarUrl: String?
    let verifiedTier: String?
    let dateJoined: Date?
    let pawsBalance: Int?

    var name: String { displayName.isEmpty ? username : displayName }
}

struct AdoptionAnimalSummary: Codable, Equatable {
    let id: Int
    let slug: String
    let title: String
    let species: String
    let primaryImageUrl: String?
    var imageURL: URL? { primaryImageUrl.flatMap(URL.init(string:)) }
}

struct AdopterTrust: Codable, Equatable {
    let completedDeals: Int
    let activeDeals: Int
    let abandonedDeals: Int
    let isBlacklisted: Bool
}

struct AgreementObligation: Codable, Equatable, Identifiable {
    let key: String
    let label: String
    let confirmed: Bool?
    var id: String { key }
}

struct AdoptionAgreement: Codable, Equatable, Identifiable {
    let id: Int
    let pdfUrl: String?
    let signatureUrl: String?
    let rulesVersion: String
    let rulesTextRu: String
    let rulesTextEn: String
    let rulesTextUz: String
    let obligationsJson: [AgreementObligation]
    let ownerSignedAt: Date?
    let createdAt: Date

    var pdfURL: URL? { pdfUrl.flatMap(URL.init(string:)) }
}

struct AgreementContextAnimal: Codable, Equatable {
    let id: Int
    let slug: String
    let title: String
    let species: String
    let primaryImageUrl: String?
    let gender: String
    let owner: AdoptionParty
    var imageURL: URL? { primaryImageUrl.flatMap(URL.init(string:)) }
}

struct AgreementContext: Codable, Equatable {
    let animal: AgreementContextAnimal
    let rulesVersion: String
    let rulesTextRu: String
    let rulesTextEn: String
    let rulesTextUz: String
    let obligations: [AgreementObligation]
    let coolingOffHours: Int
}

struct AdoptionRequest: Codable, Identifiable, Equatable {
    let id: Int
    let animal: AdoptionAnimalSummary
    let requester: AdoptionParty
    let owner: AdoptionParty
    let status: AdoptionRequestStatus
    let introMessage: String
    let ownerReplyNote: String
    let createdAt: Date
    let ownerRepliedAt: Date?
    let signedAt: Date?
    let revokedAt: Date?
    let inCoolingOff: Bool
    let agreement: AdoptionAgreement?
    let adopterTrust: AdopterTrust
    let agreementContext: AgreementContext?
}
