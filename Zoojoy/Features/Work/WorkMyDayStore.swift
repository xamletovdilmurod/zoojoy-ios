import Foundation

/// «Мой день» — a short list of tasks the worker hand-picks to do today, so they
/// aren't re-deciding priorities all day. Client-only (UserDefaults); the chosen
/// ids reset at local midnight (no carryover in v1). Capped at 5.
@MainActor
final class WorkMyDayStore: ObservableObject {
    static let shared = WorkMyDayStore()

    @Published private(set) var ids: [Int] = []
    private let idsKey = "work.myday.ids"
    private let dayKey = "work.myday.day"
    private let cap = 5

    init() {
        rollover()
        ids = (UserDefaults.standard.array(forKey: idsKey) as? [Int]) ?? []
    }

    private func todayString() -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: Date())
    }

    /// Clear the list when the calendar day changes.
    private func rollover() {
        let today = todayString()
        if UserDefaults.standard.string(forKey: dayKey) != today {
            UserDefaults.standard.set(today, forKey: dayKey)
            UserDefaults.standard.set([Int](), forKey: idsKey)
            ids = []
        }
    }

    func contains(_ id: Int) -> Bool { ids.contains(id) }

    func toggle(_ id: Int) {
        rollover()
        if let i = ids.firstIndex(of: id) {
            ids.remove(at: i)
        } else if ids.count < cap {
            ids.append(id)
        }
        UserDefaults.standard.set(ids, forKey: idsKey)
    }

    func remove(_ id: Int) {
        ids.removeAll { $0 == id }
        UserDefaults.standard.set(ids, forKey: idsKey)
    }
}
