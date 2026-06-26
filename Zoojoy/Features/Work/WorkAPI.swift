import Foundation

/// Endpoint facade for the Работа (Work) mini-app. Rides `APIClient.shared`,
/// so JWT auth, single-flight refresh, snake_case ⇄ camelCase, and ISO-8601
/// dates all come for free. Mirrors /api/v1/work/* in api/urls.py.
enum WorkAPI {
    private static var api: APIClient { .shared }

    // MARK: Hub

    static func dashboard(cacheKey: String = "work.dashboard") async throws -> WorkDashboard {
        try await api.requestObjectCached("work/dashboard/", cacheKey: cacheKey)
    }

    // MARK: Tasks

    static func listTasks(status: String? = nil, mine: Bool = false,
                          overdue: Bool = false,
                          search: String? = nil, cacheKey: String) async throws -> [WorkTask] {
        var q: [String: String?] = [:]
        if let status, !status.isEmpty { q["status"] = status }
        if mine { q["mine"] = "1" }
        if overdue { q["overdue"] = "1" }
        if let search, !search.isEmpty { q["search"] = search }
        return try await api.requestListCached("work/tasks/", query: q, cacheKey: cacheKey)
    }

    static func fetchTask(_ id: Int, cacheKey: String? = nil) async throws -> WorkTask {
        if let cacheKey {
            return try await api.requestObjectCached("work/tasks/\(id)/", cacheKey: cacheKey)
        }
        return try await api.request("work/tasks/\(id)/")
    }

    struct CreateBody: Encodable {
        let title: String
        let description: String
        let priority: String
        let status: String
        let dueAt: String?          // ISO-8601, or nil for no deadline
        let assigneeIds: [Int]
    }
    static func createTask(_ body: CreateBody) async throws -> WorkTask {
        try await api.request("work/tasks/", method: .post, body: body)
    }

    struct UpdateBody: Encodable {
        var title: String?
        var description: String?
        var priority: String?
        var dueAt: String?
    }
    static func updateTask(_ id: Int, _ body: UpdateBody) async throws -> WorkTask {
        try await api.request("work/tasks/\(id)/", method: .patch, body: body)
    }

    static func deleteTask(_ id: Int) async throws {
        try await api.requestData("work/tasks/\(id)/", method: .delete)
    }

    // MARK: Task actions

    private struct StatusBody: Encodable { let status: String }
    static func setStatus(_ id: Int, _ status: String) async throws -> WorkTask {
        try await api.request("work/tasks/\(id)/status/", method: .post, body: StatusBody(status: status))
    }

    static func claim(_ id: Int) async throws -> WorkTask {
        try await api.request("work/tasks/\(id)/claim/", method: .post)
    }

    private struct AssignBody: Encodable { let userIds: [Int] }
    static func assign(_ id: Int, userIds: [Int]) async throws -> WorkTask {
        try await api.request("work/tasks/\(id)/assign/", method: .post, body: AssignBody(userIds: userIds))
    }

    private struct UnassignBody: Encodable { let userId: Int }
    static func unassign(_ id: Int, userId: Int) async throws -> WorkTask {
        try await api.request("work/tasks/\(id)/unassign/", method: .post, body: UnassignBody(userId: userId))
    }

    // MARK: Comments & activity

    static func comments(_ id: Int) async throws -> [WorkComment] {
        try await api.requestList("work/tasks/\(id)/comments/")
    }
    private struct CommentBody: Encodable { let body: String }
    static func addComment(_ id: Int, body: String) async throws -> WorkComment {
        try await api.request("work/tasks/\(id)/comments/", method: .post, body: CommentBody(body: body))
    }
    static func activity(_ id: Int) async throws -> [WorkActivity] {
        try await api.requestList("work/tasks/\(id)/activity/")
    }

    /// Get-or-create the task's staff discussion thread, return the conversation.
    static func openDiscussion(_ id: Int) async throws -> Conversation {
        try await api.request("work/tasks/\(id)/discussion/", method: .post)
    }

    // MARK: Kudos · reactions · mood · climate (batch 6)

    static func kudos(_ id: Int) async throws {
        try await api.requestData("work/tasks/\(id)/kudos/", method: .post)
    }

    private struct ReactBody: Encodable { let emoji: String }
    static func react(activityId: Int, emoji: String) async throws -> WorkActivity {
        try await api.request("work/activity/\(activityId)/react/", method: .post,
                              body: ReactBody(emoji: emoji))
    }

    private struct MoodBody: Encodable { let energy: Int; let note: String }
    static func postMood(energy: Int, note: String) async throws {
        try await api.requestData("work/mood/", method: .post,
                                  body: MoodBody(energy: energy, note: note))
    }
    static func fetchMood() async throws -> [WorkMoodEntry] {
        try await api.requestList("work/mood/")
    }
    static func climate(cacheKey: String = "work.climate") async throws -> WorkClimate {
        try await api.requestObjectCached("work/climate/", cacheKey: cacheKey)
    }

    /// Short-lived signed ticket the WKWebView passes (X-Work-Ticket) to
    /// /work-app/login/ so the web mini-app opens already authenticated.
    private struct WebTicket: Decodable { let ticket: String }
    static func webTicket() async throws -> String {
        let r: WebTicket = try await api.request("work/web-ticket/", method: .post)
        return r.ticket
    }

    /// Base host (e.g. https://upload.zoojoy.uz) derived from the API base URL.
    static var webHost: String {
        APIClient.baseURL.absoluteString.replacingOccurrences(of: "/api/v1", with: "")
    }

    // MARK: Team & productivity

    static func staff(cacheKey: String = "work.staff") async throws -> [WorkUser] {
        try await api.requestListCached("work/staff/", cacheKey: cacheKey)
    }
    static func productivity(days: Int = 14,
                             cacheKey: String = "work.productivity") async throws -> WorkProductivity {
        try await api.requestObjectCached("work/productivity/",
                                          query: ["days": String(days)], cacheKey: cacheKey)
    }

    // MARK: Insights (behaviour intelligence, admin-only)

    static func insights(cacheKey: String = "work.insights") async throws -> WorkInsights {
        try await api.requestObjectCached("work/insights/", cacheKey: cacheKey)
    }
    static func userInsight(_ userId: Int) async throws -> WorkUserInsight {
        try await api.request("work/users/\(userId)/insight/")
    }

    // MARK: Staff chat channels (reuse chat infra)

    private struct ChannelBody: Encodable { let title: String; let memberIds: [Int] }
    static func createChannel(title: String, memberIds: [Int]) async throws -> Conversation {
        try await api.request("work/channels/create/", method: .post,
                              body: ChannelBody(title: title, memberIds: memberIds))
    }
    /// Staff channels the current user belongs to — filtered out of the normal
    /// conversation list so they live only in the Work mini-app.
    static func staffChannels(cacheKey: String = "work.channels") async throws -> [Conversation] {
        let all: [Conversation] = try await api.requestListCached("chat/conversations/", cacheKey: cacheKey)
        return all.filter { $0.isStaffChannel }
    }
}
