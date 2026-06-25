import Foundation

/// A named board filter combo (status + overdue-only) the worker can pin so
/// they stop re-applying the same filters every session. Persisted as JSON.
struct WorkSavedView: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var status: String?   // WorkStatus rawValue, or nil = all
    var overdue: Bool = false
}

@MainActor
final class WorkSavedViewsStore: ObservableObject {
    static let shared = WorkSavedViewsStore()

    @Published private(set) var views: [WorkSavedView] = []
    private let key = "work.savedViews"

    init() {
        if let data = UserDefaults.standard.data(forKey: key),
           let v = try? JSONDecoder().decode([WorkSavedView].self, from: data) { views = v }
    }

    func add(name: String, status: String?, overdue: Bool) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        views.append(WorkSavedView(name: trimmed, status: status, overdue: overdue))
        persist()
    }

    func remove(_ v: WorkSavedView) {
        views.removeAll { $0.id == v.id }
        persist()
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(views) { UserDefaults.standard.set(data, forKey: key) }
    }
}
