import Foundation

/// Personal completion streak — how many days in a row you've moved at least one
/// task to Готово. Pure client state (UserDefaults), derived from completion
/// edges. Missing a day resets to 1 on the next completion; the displayed value
/// holds while you still have today to continue (yesterday counts), else 0.
@MainActor
final class WorkStreakStore: ObservableObject {
    static let shared = WorkStreakStore()

    @Published private(set) var streak = 0
    /// Pulses true for a beat when today's first completion bumps the streak,
    /// so the flame pill can pop.
    @Published private(set) var bumped = false

    private let lastKey = "work.streak.lastTs"
    private let countKey = "work.streak.count"
    private let cal = Calendar.current

    init() { recompute() }

    private var lastDay: Date? {
        let ts = UserDefaults.standard.double(forKey: lastKey)
        return ts > 0 ? Date(timeIntervalSince1970: ts) : nil
    }

    /// Call on the false→true edge of a task moving to Готово.
    func registerCompletion() {
        let today = cal.startOfDay(for: Date())
        var count = UserDefaults.standard.integer(forKey: countKey)
        if let last = lastDay {
            let diff = cal.dateComponents([.day], from: last, to: today).day ?? 99
            if diff == 0 { return }          // already counted today
            count = (diff == 1) ? count + 1 : 1
        } else {
            count = 1
        }
        UserDefaults.standard.set(count, forKey: countKey)
        UserDefaults.standard.set(today.timeIntervalSince1970, forKey: lastKey)
        streak = count
        bumped = true
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            bumped = false
        }
    }

    /// Recompute the live display value (a streak goes stale if 2+ days pass).
    func recompute() {
        guard let last = lastDay else { streak = 0; return }
        let today = cal.startOfDay(for: Date())
        let diff = cal.dateComponents([.day], from: last, to: today).day ?? 99
        streak = diff <= 1 ? UserDefaults.standard.integer(forKey: countKey) : 0
    }
}
