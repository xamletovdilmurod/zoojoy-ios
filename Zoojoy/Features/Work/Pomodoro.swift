import SwiftUI

/// A calm 25/5 Pomodoro. Survives backgrounding via a stored end-Date; the
/// completed-today count resets at local midnight. Advisory only — never blocks.
@MainActor
final class PomodoroTimer: ObservableObject {
    static let shared = PomodoroTimer()

    enum Phase: String { case idle, work, rest }
    @Published private(set) var phase: Phase = .idle
    @Published private(set) var remaining: Int = 25 * 60
    @Published private(set) var todayCount: Int = 0

    let workLen = 25 * 60
    let restLen = 5 * 60
    private var ticker: Timer?

    private let ud = UserDefaults.standard
    private let kEnd = "pomodoro.endTs"
    private let kPhase = "pomodoro.phase"
    private let kCount = "pomodoro.dayCount"
    private let kDay = "pomodoro.day"

    init() { restore() }

    var total: Int { phase == .rest ? restLen : workLen }
    var progress: Double {
        guard total > 0 else { return 0 }
        return Double(total - remaining) / Double(total)
    }
    var clock: String { String(format: "%d:%02d", remaining / 60, remaining % 60) }

    private func todayString() -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
        return f.string(from: Date())
    }
    private func rolloverDay() {
        if ud.string(forKey: kDay) != todayString() {
            ud.set(todayString(), forKey: kDay); ud.set(0, forKey: kCount)
        }
        todayCount = ud.integer(forKey: kCount)
    }

    private func restore() {
        rolloverDay()
        let end = ud.double(forKey: kEnd)
        let ph = Phase(rawValue: ud.string(forKey: kPhase) ?? "idle") ?? .idle
        guard ph != .idle, end > 0 else { phase = .idle; remaining = workLen; return }
        let left = Int(end - Date().timeIntervalSince1970)
        if left > 0 {
            phase = ph; remaining = left; startTicking()
        } else if ph == .work {
            // a work session finished while away
            bumpCount(); begin(.rest, restLen)
        } else {
            reset()
        }
    }

    func startWork() { begin(.work, workLen) }

    func stop() {
        ticker?.invalidate(); ticker = nil
        phase = .idle; remaining = workLen
        ud.set(0.0, forKey: kEnd); ud.set("idle", forKey: kPhase)
    }

    private func begin(_ p: Phase, _ len: Int) {
        phase = p; remaining = len
        ud.set(Date().timeIntervalSince1970 + Double(len), forKey: kEnd)
        ud.set(p.rawValue, forKey: kPhase)
        startTicking()
    }

    private func startTicking() {
        ticker?.invalidate()
        ticker = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.step() }
        }
    }

    private func step() {
        guard remaining > 0 else { boundary(); return }
        remaining -= 1
        if remaining == 0 { boundary() }
    }

    private func boundary() {
        if phase == .work {
            bumpCount()
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            begin(.rest, restLen)
        } else {
            UIImpactFeedbackGenerator(style: .soft).impactOccurred()
            stop()
        }
    }

    private func bumpCount() {
        rolloverDay()
        todayCount += 1
        ud.set(todayCount, forKey: kCount)
    }
}

/// Compact Pomodoro tile for the hub.
struct PomodoroTile: View {
    @ObservedObject private var timer = PomodoroTimer.shared

    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                Circle().stroke(Color.zjTertiary, lineWidth: 6).frame(width: 60, height: 60)
                Circle().trim(from: 0, to: timer.phase == .idle ? 0 : timer.progress)
                    .stroke(timer.phase == .rest ? WorkPalette.status(.done) : WorkPalette.coral,
                            style: StrokeStyle(lineWidth: 6, lineCap: .round))
                    .rotationEffect(.degrees(-90)).frame(width: 60, height: 60)
                    .animation(.linear(duration: 1), value: timer.remaining)
                Text(timer.phase == .idle ? "25:00" : timer.clock)
                    .font(.caption.weight(.bold).monospacedDigit()).foregroundStyle(.primary)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(t("work.pomodoro", "Помодоро")).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                Text(phaseLabel).font(.caption).foregroundStyle(.secondary)
                if timer.todayCount > 0 {
                    HStack(spacing: 3) {
                        ForEach(0..<min(timer.todayCount, 8), id: \.self) { _ in
                            Circle().fill(WorkPalette.gold).frame(width: 5, height: 5)
                        }
                    }
                }
            }
            Spacer()
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                if timer.phase == .idle { timer.startWork() } else { timer.stop() }
            } label: {
                Image(systemName: timer.phase == .idle ? "play.fill" : "stop.fill")
                    .font(.system(size: 16, weight: .bold)).foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .background(timer.phase == .rest ? WorkPalette.status(.done) : WorkPalette.coral, in: Circle())
            }
            .buttonStyle(.plain)
        }
        .padding(14).glassCard(cornerRadius: 20)
    }

    private var phaseLabel: String {
        switch timer.phase {
        case .idle: return t("work.pomoStart", "Сессия фокуса 25 мин")
        case .work: return t("work.pomoWork", "Фокус")
        case .rest: return t("work.pomoRest", "Перерыв — отдохни")
        }
    }
}
