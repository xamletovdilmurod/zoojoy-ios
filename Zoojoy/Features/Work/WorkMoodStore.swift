import Foundation

/// «Как ты?» — local cache for the daily mood check-in. The energy value is
/// posted to the server (work/mood/) for the team-climate aggregate; this keeps
/// a local copy so the card knows it's logged today and the weekly sparkline
/// paints instantly.
@MainActor
final class WorkMoodStore: ObservableObject {
    static let shared = WorkMoodStore()

    /// [yyyy-MM-dd: energy 1...5], most-recent kept.
    @Published private(set) var byDay: [String: Int] = [:]
    private let key = "work.mood.byDay"

    init() {
        if let raw = UserDefaults.standard.dictionary(forKey: key) as? [String: Int] { byDay = raw }
    }

    func dayString(_ d: Date = Date()) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
        return f.string(from: d)
    }

    var loggedToday: Bool { byDay[dayString()] != nil }

    /// Record locally + push to the server (best-effort).
    func log(energy: Int, note: String = "") {
        byDay[dayString()] = energy
        UserDefaults.standard.set(byDay, forKey: key)
        Task { try? await WorkAPI.postMood(energy: energy, note: note) }
    }

    /// Last 7 calendar days as energy values (0 = no entry) for the sparkline.
    func lastWeek() -> [Int] {
        let cal = Calendar.current
        let start = cal.startOfDay(for: Date())
        return (0..<7).reversed().map { offset in
            guard let d = cal.date(byAdding: .day, value: -offset, to: start) else { return 0 }
            return byDay[dayString(d)] ?? 0
        }
    }
}
