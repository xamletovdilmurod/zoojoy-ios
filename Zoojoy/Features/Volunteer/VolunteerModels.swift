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

    /// Russian label, matching the RN `volunteer.kind.<key>` strings.
    var label: String {
        switch self {
        case .foster: return "Передержка"
        case .transport: return "Транспорт"
        case .vetCare: return "Ветпомощь"
        case .content: return "Контент"
        case .marketing: return "Маркетинг"
        case .socialFollow: return "Подписка"
        case .other: return "Другое"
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

    var label: String {
        switch self {
        case .low: return "Не срочно"
        case .medium: return "Обычная"
        case .high: return "Срочно"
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

    var label: String {
        switch self {
        case .open: return "Открыта"
        case .assigned: return "В работе"
        case .done: return "Завершена"
        case .cancelled: return "Отменена"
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

    var label: String {
        switch self {
        case .pending: return "Ожидает"
        case .accepted: return "Принят"
        case .declined: return "Отклонён"
        case .withdrawn: return "Отозван"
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

    var label: String {
        switch self {
        case .rookie: return "Новичок"
        case .bronze: return "Бронза"
        case .silver: return "Серебро"
        case .gold: return "Золото"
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
}

/// One volunteer's response to a mission. Mirrors RN `MissionApplication`.
struct MissionApplication: Codable, Identifiable, Equatable {
    let id: Int
    let mission: Mission
    let user: MissionUserMini
    var message: String = ""
    var status: ApplicationStatus = .pending
    var statusLabel: String = ""
    let createdAt: Date?
}

/// The opt-in volunteer-pool profile. Mirrors RN `VolunteerProfile`.
struct VolunteerProfile: Codable, Identifiable, Equatable {
    let id: Int
    let user: MissionUserMini
    var isActive: Bool = false
    var city: String = ""
    var bio: String = ""
    var skills: [MissionKind] = []
    var missionsCompleted: Int = 0
    var lastMissionAt: String? = nil
    var tier: VolunteerTier = .rookie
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

    var label: String {
        switch self {
        case .open: return "Открытые"
        case .assigned: return "Назначенные мне"
        case .mine: return "Мои обращения"
        case .resolved: return "Завершённые"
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
