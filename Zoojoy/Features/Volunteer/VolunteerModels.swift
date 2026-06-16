import SwiftUI

// MARK: - Mission enums

/// Kind of help a mission asks for. Mirrors RN `MissionKind`. Tolerant
/// decode: any unknown server value falls back to `.other`.
enum MissionKind: String, Codable, CaseIterable, Identifiable {
    case foster, transport, vetCare = "vet_care", content
    case marketing, socialFollow = "social_follow", other

    var id: String { rawValue }

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = MissionKind(rawValue: raw) ?? .other
    }

    /// Localized label, matching the RN `volunteer.kind.<key>` strings.
    /// `@MainActor` because `t(...)` is.
    @MainActor var label: String {
        switch self {
        case .foster: return t("volunteer.kind.foster", "Передержка")
        case .transport: return t("volunteer.kind.transport", "Транспорт")
        case .vetCare: return t("volunteer.kindShort.vetCare", "Ветпомощь")
        case .content: return t("volunteer.kindShort.content", "Контент")
        case .marketing: return t("volunteer.kindShort.marketing", "Маркетинг")
        case .socialFollow: return t("volunteer.kindShort.socialFollow", "Подписка")
        case .other: return t("create.otherSpecies", "Другое")
        }
    }

    var icon: String {
        switch self {
        case .foster: return "house.fill"
        case .transport: return "location.north.fill"
        case .vetCare: return "waveform.path.ecg"
        case .content: return "camera.fill"
        case .marketing: return "chart.line.uptrend.xyaxis"
        case .socialFollow: return "paperplane.fill"
        case .other: return "ellipsis"
        }
    }

    var tint: Color {
        switch self {
        case .foster: return Color(red: 1.0, green: 0.42, blue: 0.42)
        case .transport: return Color(red: 0.13, green: 0.62, blue: 0.85)
        case .vetCare: return Color(red: 0.06, green: 0.73, blue: 0.51)
        case .content: return Color(red: 0.49, green: 0.36, blue: 0.99)
        case .marketing: return Color(red: 1.0, green: 0.72, blue: 0.30)
        case .socialFollow: return Color(red: 0.13, green: 0.62, blue: 0.85)
        case .other: return Color(red: 0.55, green: 0.49, blue: 0.46)
        }
    }
}

/// Mission urgency. Mirrors RN `MissionUrgency`. Falls back to `.medium`.
enum MissionUrgency: String, Codable, CaseIterable, Identifiable {
    case low, medium, high
    var id: String { rawValue }

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = MissionUrgency(rawValue: raw) ?? .medium
    }

    @MainActor var label: String {
        switch self {
        case .low: return t("volunteer.urgencyShort.low", "Не срочно")
        case .medium: return t("volunteer.urgencyShort.medium", "Обычная")
        case .high: return t("volunteer.urgency.high", "Срочно")
        }
    }

    var tint: Color {
        switch self {
        case .low: return Color(red: 0.06, green: 0.73, blue: 0.51)
        case .medium: return Color(red: 1.0, green: 0.72, blue: 0.30)
        case .high: return Color(red: 1.0, green: 0.42, blue: 0.42)
        }
    }
}

/// Mission lifecycle status. Falls back to `.open`.
enum MissionStatus: String, Codable {
    case open, assigned, done, cancelled

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = MissionStatus(rawValue: raw) ?? .open
    }

    @MainActor var label: String {
        switch self {
        case .open: return t("volunteer.missionStatus.open", "Открыта")
        case .assigned: return t("volunteer.missionStatusShort.assigned", "В работе")
        case .done: return t("volunteer.missionStatus.done", "Завершена")
        case .cancelled: return t("volunteer.missionStatus.cancelled", "Отменена")
        }
    }
}

/// Application status on a volunteer's response to a mission. Falls back
/// to `.pending`.
enum ApplicationStatus: String, Codable {
    case pending, accepted, declined, withdrawn

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = ApplicationStatus(rawValue: raw) ?? .pending
    }

    @MainActor var label: String {
        switch self {
        case .pending: return t("volunteer.statusShort.pending", "Ожидает")
        case .accepted: return t("volunteer.status.accepted", "Принят")
        case .declined: return t("volunteer.status.declined", "Отклонён")
        case .withdrawn: return t("volunteer.status.withdrawn", "Отозван")
        }
    }

    var tint: Color {
        switch self {
        case .pending: return Color(red: 1.0, green: 0.72, blue: 0.30)
        case .accepted: return Color(red: 0.06, green: 0.73, blue: 0.51)
        case .declined: return Color(red: 0.55, green: 0.49, blue: 0.46)
        case .withdrawn: return Color(red: 0.66, green: 0.61, blue: 0.56)
        }
    }
}

/// Volunteer-pool tier, derived server-side from missions completed.
enum VolunteerTier: String, Codable {
    case rookie, bronze, silver, gold

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = VolunteerTier(rawValue: raw) ?? .rookie
    }

    @MainActor var label: String {
        switch self {
        case .rookie: return t("volunteer.tier.rookie", "Новичок")
        case .bronze: return t("volunteer.tier.bronze", "Бронза")
        case .silver: return t("volunteer.tier.silver", "Серебро")
        case .gold: return t("volunteer.tier.gold", "Золото")
        }
    }

    var icon: String { self == .rookie ? "person.fill" : "rosette" }

    var tint: Color {
        switch self {
        case .rookie: return Color(red: 0.55, green: 0.49, blue: 0.46)
        case .bronze: return Color(red: 0.69, green: 0.47, blue: 0.0)
        case .silver: return Color(red: 0.49, green: 0.55, blue: 0.58)
        case .gold: return Color(red: 1.0, green: 0.70, blue: 0.0)
        }
    }

    var gradient: [Color] {
        switch self {
        case .rookie: return [Color(red: 0.66, green: 0.61, blue: 0.56), Color(red: 0.55, green: 0.49, blue: 0.46)]
        case .bronze: return [Color(red: 0.85, green: 0.64, blue: 0.35), Color(red: 0.69, green: 0.47, blue: 0.0)]
        case .silver: return [Color(red: 0.66, green: 0.71, blue: 0.75), Color(red: 0.49, green: 0.55, blue: 0.58)]
        case .gold: return [Color(red: 1.0, green: 0.83, blue: 0.35), Color(red: 1.0, green: 0.70, blue: 0.0)]
        }
    }
}

// MARK: - Mission models

/// Compact user reference embedded in missions / applications. Mirrors
/// RN `MissionUserMini`.
struct MissionUserMini: Codable, Identifiable, Equatable {
    let id: Int
    var username: String = ""
    var displayName: String = ""
    var avatarUrl: String? = nil

    var avatarURL: URL? { avatarUrl.flatMap(URL.init(string:)) }
    var name: String { displayName.isEmpty ? username : displayName }
    var initial: String { String((name.first ?? "?")).uppercased() }

    init(id: Int = 0, username: String = "", displayName: String = "", avatarUrl: String? = nil) {
        self.id = id
        self.username = username
        self.displayName = displayName
        self.avatarUrl = avatarUrl
    }

    private enum CodingKeys: String, CodingKey { case id, username, displayName, avatarUrl }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = VolunteerDecode.id(c, .id)
        username = (try? c.decode(String.self, forKey: .username)) ?? ""
        displayName = (try? c.decode(String.self, forKey: .displayName)) ?? ""
        avatarUrl = (try? c.decodeIfPresent(String.self, forKey: .avatarUrl)) ?? nil
    }
}

/// Tolerant decode helpers shared by the Volunteer models. Mirrors the
/// bulletproof pattern in `Core/Models/User.swift`.
enum VolunteerDecode {
    /// Decode an `id` that may arrive as an Int or numeric String; never
    /// fatal — yields 0 when absent/garbage.
    static func id<K: CodingKey>(_ c: KeyedDecodingContainer<K>, _ key: K) -> Int {
        if let i = try? c.decode(Int.self, forKey: key) { return i }
        if let s = try? c.decode(String.self, forKey: key), let i = Int(s) { return i }
        return 0
    }
}

/// A volunteer mission. Mirrors RN `Mission` from `lib/api/volunteer.ts`,
/// decoded with the global `.convertFromSnakeCase` strategy.
struct Mission: Codable, Identifiable, Equatable {
    let id: Int
    var kind: MissionKind = .other
    var kindLabel: String = ""
    var title: String = ""
    var description: String = ""
    var city: String = ""
    var urgency: MissionUrgency = .medium
    var urgencyLabel: String = ""
    var deadline: String? = nil
    var status: MissionStatus = .open
    var statusLabel: String = ""
    var isFeatured: Bool = false
    var coverUrl: String = ""
    var contactPhone: String = ""
    var contactTelegram: String = ""
    var externalUrl: String = ""
    var rewardText: String = ""
    var createdBy: MissionUserMini? = nil
    var assignedTo: MissionUserMini? = nil
    var applicationsCount: Int = 0
    var hasApplied: Bool = false
    var canEdit: Bool = false
    var animalSlug: String? = nil
    var animalTitle: String? = nil
    var shelterSlug: String? = nil
    var shelterName: String? = nil
    let createdAt: Date?
    let updatedAt: Date?

    var coverURL: URL? { coverUrl.isEmpty ? nil : URL(string: coverUrl) }

    /// `is_featured` OR high urgency → renders in the "urgent" strip.
    var isHot: Bool { isFeatured || urgency == .high }

    /// Empty placeholder used as a non-throwing fallback when an embedded
    /// `mission` field is missing or malformed (keeps the row renderable).
    init(id: Int = 0) {
        self.id = id
        self.createdAt = nil
        self.updatedAt = nil
    }

    private enum CodingKeys: String, CodingKey {
        case id, kind, kindLabel, title, description, city
        case urgency, urgencyLabel, deadline, status, statusLabel
        case isFeatured, coverUrl, contactPhone, contactTelegram, externalUrl, rewardText
        case createdBy, assignedTo, applicationsCount, hasApplied, canEdit
        case animalSlug, animalTitle, shelterSlug, shelterName
        case createdAt, updatedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = VolunteerDecode.id(c, .id)
        kind = (try? c.decode(MissionKind.self, forKey: .kind)) ?? .other
        kindLabel = (try? c.decode(String.self, forKey: .kindLabel)) ?? ""
        title = (try? c.decode(String.self, forKey: .title)) ?? ""
        description = (try? c.decode(String.self, forKey: .description)) ?? ""
        city = (try? c.decode(String.self, forKey: .city)) ?? ""
        urgency = (try? c.decode(MissionUrgency.self, forKey: .urgency)) ?? .medium
        urgencyLabel = (try? c.decode(String.self, forKey: .urgencyLabel)) ?? ""
        deadline = (try? c.decodeIfPresent(String.self, forKey: .deadline)) ?? nil
        status = (try? c.decode(MissionStatus.self, forKey: .status)) ?? .open
        statusLabel = (try? c.decode(String.self, forKey: .statusLabel)) ?? ""
        isFeatured = (try? c.decode(Bool.self, forKey: .isFeatured)) ?? false
        coverUrl = (try? c.decode(String.self, forKey: .coverUrl)) ?? ""
        contactPhone = (try? c.decode(String.self, forKey: .contactPhone)) ?? ""
        contactTelegram = (try? c.decode(String.self, forKey: .contactTelegram)) ?? ""
        externalUrl = (try? c.decode(String.self, forKey: .externalUrl)) ?? ""
        rewardText = (try? c.decode(String.self, forKey: .rewardText)) ?? ""
        createdBy = (try? c.decodeIfPresent(MissionUserMini.self, forKey: .createdBy)) ?? nil
        assignedTo = (try? c.decodeIfPresent(MissionUserMini.self, forKey: .assignedTo)) ?? nil
        applicationsCount = (try? c.decode(Int.self, forKey: .applicationsCount)) ?? 0
        hasApplied = (try? c.decode(Bool.self, forKey: .hasApplied)) ?? false
        canEdit = (try? c.decode(Bool.self, forKey: .canEdit)) ?? false
        animalSlug = (try? c.decodeIfPresent(String.self, forKey: .animalSlug)) ?? nil
        animalTitle = (try? c.decodeIfPresent(String.self, forKey: .animalTitle)) ?? nil
        shelterSlug = (try? c.decodeIfPresent(String.self, forKey: .shelterSlug)) ?? nil
        shelterName = (try? c.decodeIfPresent(String.self, forKey: .shelterName)) ?? nil
        createdAt = (try? c.decodeIfPresent(Date.self, forKey: .createdAt)) ?? nil
        updatedAt = (try? c.decodeIfPresent(Date.self, forKey: .updatedAt)) ?? nil
    }
}

/// One volunteer's response to a mission. Mirrors RN `MissionApplication`.
struct MissionApplication: Codable, Identifiable, Equatable {
    let id: Int
    var mission: Mission = Mission()
    var user: MissionUserMini = MissionUserMini()
    var message: String = ""
    var status: ApplicationStatus = .pending
    var statusLabel: String = ""
    var createdAt: Date? = nil

    private enum CodingKeys: String, CodingKey {
        case id, mission, user, message, status, statusLabel, createdAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = VolunteerDecode.id(c, .id)
        mission = (try? c.decode(Mission.self, forKey: .mission)) ?? Mission()
        user = (try? c.decode(MissionUserMini.self, forKey: .user)) ?? MissionUserMini()
        message = (try? c.decode(String.self, forKey: .message)) ?? ""
        status = (try? c.decode(ApplicationStatus.self, forKey: .status)) ?? .pending
        statusLabel = (try? c.decode(String.self, forKey: .statusLabel)) ?? ""
        createdAt = (try? c.decodeIfPresent(Date.self, forKey: .createdAt)) ?? nil
    }
}

/// The opt-in volunteer-pool profile. Mirrors RN `VolunteerProfile`.
struct VolunteerProfile: Codable, Identifiable, Equatable {
    let id: Int
    var user: MissionUserMini = MissionUserMini()
    var isActive: Bool = false
    var city: String = ""
    var bio: String = ""
    var skills: [MissionKind] = []
    var missionsCompleted: Int = 0
    var lastMissionAt: String? = nil
    var tier: VolunteerTier = .rookie

    private enum CodingKeys: String, CodingKey {
        case id, user, isActive, city, bio, skills
        case missionsCompleted, lastMissionAt, tier
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = VolunteerDecode.id(c, .id)
        user = (try? c.decode(MissionUserMini.self, forKey: .user)) ?? MissionUserMini()
        isActive = (try? c.decode(Bool.self, forKey: .isActive)) ?? false
        city = (try? c.decode(String.self, forKey: .city)) ?? ""
        bio = (try? c.decode(String.self, forKey: .bio)) ?? ""
        skills = (try? c.decode([MissionKind].self, forKey: .skills)) ?? []
        missionsCompleted = (try? c.decode(Int.self, forKey: .missionsCompleted)) ?? 0
        lastMissionAt = (try? c.decodeIfPresent(String.self, forKey: .lastMissionAt)) ?? nil
        tier = (try? c.decode(VolunteerTier.self, forKey: .tier)) ?? .rookie
    }
}

/// Locally-encoded cover image ready for multipart upload.
struct MissionCoverFile {
    var data: Data
    var filename: String
    var mime: String

    var multipart: APIClient.MultipartFile {
        .init(field: "cover_image", filename: filename, mime: mime, data: data)
    }
}

// MARK: - Curator scope + UI extensions

/// The curator request models (`CuratorRequest`, `CuratorParty`,
/// `CuratorReason`, `CuratorStatus`, `CuratorAnimalSummary`,
/// `CuratorShelterSummary`) are already declared by the Shelters domain
/// in `SheltersModels.swift`. We reuse them here and only add the
/// UI-facing extensions this domain needs (tints, CaseIterable, initials).

/// Client-side bucket for the curator inbox tabs. Mirrors RN `CuratorScope`.
enum CuratorScope: String, CaseIterable, Identifiable {
    case open, assigned, mine, resolved
    var id: String { rawValue }

    @MainActor var label: String {
        switch self {
        case .open: return t("curators.scope.open", "Открытые")
        case .assigned: return t("curators.scope.assigned", "Назначенные мне")
        case .mine: return t("curators.scope.mine", "Мои обращения")
        case .resolved: return t("curators.scope.resolved", "Завершённые")
        }
    }
}

extension CuratorReason: CaseIterable, Identifiable {
    static var allCases: [CuratorReason] { [.difficultCase, .postAdoption, .dispute, .other] }
    var id: String { rawValue }

    var tint: Color {
        switch self {
        case .difficultCase: return Color(red: 0.73, green: 0.11, blue: 0.11)
        case .postAdoption: return Color(red: 0.57, green: 0.25, blue: 0.05)
        case .dispute: return Color(red: 0.43, green: 0.16, blue: 0.85)
        case .other: return Color(red: 0.20, green: 0.26, blue: 0.33)
        }
    }
}

extension CuratorStatus {
    var tint: Color {
        switch self {
        case .open: return Color(red: 0.02, green: 0.47, blue: 0.34)
        case .assigned: return Color(red: 0.11, green: 0.31, blue: 0.85)
        case .resolved, .closed: return Color(red: 0.28, green: 0.33, blue: 0.41)
        }
    }
}

extension CuratorParty {
    var initial: String { String((name.first ?? "?")).uppercased() }
}
