import Foundation

// Decodable models for the Работа (Work) staff mini-app — mirror the DRF
// serializers in api/serializers.py. Optional everywhere but `id`, so one odd
// row never blanks a list (APIClient.decodeList skips a row only if it throws).

struct WorkUser: Decodable, Identifiable, Hashable {
    let id: Int
    var username: String?
    var displayName: String?
    var avatarUrl: String?
    var customTitle: String?
    var isStaff: Bool?
    var isModerator: Bool?
    var isOnline: Bool?
    var lastSeen: Date?

    var name: String {
        if let d = displayName, !d.isEmpty { return d }
        return username ?? "—"
    }
    /// Staff who are NOT moderators are admins (full work access).
    var isAdmin: Bool { isStaff == true && isModerator != true }
}

struct WorkReaction: Decodable, Hashable {
    let emoji: String
    var count: Int
    var mine: Bool
}

struct WorkClimate: Decodable {
    var avg: Double?
    var responses: Int?
    var lowCount: Int?
    var trend: [Double]?
}

struct WorkMoodEntry: Decodable, Hashable {
    let day: String
    let energy: Int
    var note: String?
}

struct WorkAssignment: Decodable, Identifiable, Hashable {
    let id: Int
    var assignee: WorkUser?
    var assignedBy: WorkUser?
    var assignedAt: Date?
}

struct WorkComment: Decodable, Identifiable, Hashable {
    let id: Int
    var author: WorkUser?
    var body: String
    var createdAt: Date?
}

struct WorkActivity: Decodable, Identifiable, Hashable {
    let id: Int
    var actor: WorkUser?
    var verb: String
    var verbDisplay: String?
    var fromValue: String?
    var toValue: String?
    var note: String?
    var createdAt: Date?
    var reactions: [WorkReaction]?
}

struct WorkTask: Decodable, Identifiable, Hashable {
    let id: Int
    var title: String
    var status: String
    var statusDisplay: String?
    var priority: String
    var priorityDisplay: String?
    var dueAt: Date?
    var isOverdue: Bool?
    var isEscalated: Bool?
    var assignees: [WorkUser]?
    var commentCount: Int?
    var createdAt: Date?
    var updatedAt: Date?
    // detail-only
    var description: String?
    var createdBy: WorkUser?
    var assignments: [WorkAssignment]?
    var conversationId: Int?
    var animalId: Int?
    var animalSlug: String?
    var shelterId: Int?
    var reportId: Int?

    var statusKind: WorkStatus { WorkStatus(rawValue: status) ?? .todo }
    var priorityKind: WorkPriority { WorkPriority(rawValue: priority) ?? .medium }
    var isOpen: Bool { statusKind != .done && statusKind != .cancelled }
}

// ── Enums (string-backed, with display helpers) ──

enum WorkStatus: String, CaseIterable, Identifiable {
    case backlog
    case todo
    case inProgress = "in_progress"
    case inReview   = "in_review"
    case done
    case cancelled

    var id: String { rawValue }

    /// Board column order (cancelled is hidden from the board by default).
    static var board: [WorkStatus] { [.backlog, .todo, .inProgress, .inReview, .done] }

    var title: String {
        switch self {
        case .backlog:    return t("work.status.backlog", "Бэклог")
        case .todo:       return t("work.status.todo", "К выполнению")
        case .inProgress: return t("work.status.inProgress", "В работе")
        case .inReview:   return t("work.status.inReview", "На проверке")
        case .done:       return t("work.status.done", "Готово")
        case .cancelled:  return t("work.status.cancelled", "Отменена")
        }
    }
}

enum WorkPriority: String, CaseIterable, Identifiable {
    case low, medium, high, urgent
    var id: String { rawValue }

    var title: String {
        switch self {
        case .low:    return t("work.priority.low", "Низкий")
        case .medium: return t("work.priority.medium", "Средний")
        case .high:   return t("work.priority.high", "Высокий")
        case .urgent: return t("work.priority.urgent", "Срочный")
        }
    }
    /// Higher = more urgent (for client-side sorting).
    var rank: Int {
        switch self {
        case .low: return 0
        case .medium: return 1
        case .high: return 2
        case .urgent: return 3
        }
    }
}

// ── Aggregate payloads ──

struct WorkDashboard: Decodable {
    var isAdmin: Bool?
    var counts: Counts?
    var myTasks: [WorkTask]?
    var recentActivity: [WorkActivity]?

    struct Counts: Decodable {
        var myOpen: Int?
        var myOverdue: Int?
        var allOpen: Int?
        /// keyed by raw status string ("todo", "in_progress", …).
        var byStatus: [String: Int]?
    }
}

// ── Insights (behaviour intelligence) ──

struct WorkReach: Decodable {
    var total: Int?; var dau: Int?; var wau: Int?; var mau: Int?; var inactive: Int?
}

struct WorkSegment: Decodable, Identifiable, Hashable {
    let key: String
    var label: String
    var color: String
    var emoji: String
    var n: Int
    var pct: Int
    var id: String { key }
}

struct WorkDaily: Decodable, Identifiable, Hashable {
    let day: String
    var opens: Int
    var users: Int?
    var bar: Int
    var id: String { day }
}

struct WorkInsightPerson: Decodable, Identifiable, Hashable {
    let id: Int
    var name: String
    var online: Bool?
    var seg: String
    var segLabel: String
    var segColor: String
    var segEmoji: String
    var reason: String
    var score: Int
    var sessions: Int
    var reqs: Int
    var daysSince: Int
}

struct WorkInsights: Decodable {
    var reach: WorkReach?
    var headline: String?
    var analyzed: Int?
    var series: [WorkDaily]?
    var segments: [WorkSegment]?
    var top: [WorkInsightPerson]?
    var stuck: [WorkInsightPerson]?
    var atRisk: [WorkInsightPerson]?
}

struct WorkDevice: Decodable, Hashable {
    var source: String
    var label: String
    var lastSeen: Date?
    var requests: Int
    var durationMin: Int
    var online: Bool?
}

struct WorkUserInsight: Decodable {
    var user: WorkUser?
    var seg: String?
    var segLabel: String?
    var segColor: String?
    var segEmoji: String?
    var reason: String?
    var score: Int?
    var sessions: Int?
    var reqs: Int?
    var reqsPerSession: Double?
    var daysSince: Int?
    var tenureDays: Int?
    var role: String?
    var joined: Date?
    var devices: [WorkDevice]?
    var series: [WorkDaily]?
}

struct WorkProductivity: Decodable {
    var days: Int?
    var members: [Member]?

    struct Member: Decodable, Identifiable {
        var user: WorkUser
        var completed: Int?
        var comments: Int?
        var activityTotal: Int?
        var open: Int?
        var overdue: Int?
        var lastActive: Date?
        var id: Int { user.id }
    }
}
