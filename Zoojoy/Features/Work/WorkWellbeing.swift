import SwiftUI

/// Quiet-hours window (client-side). When active, the mini-app suppresses its
/// own nudges; the hub shows a calm "тихий режим" banner.
enum QuietHours {
    static var enabled: Bool { UserDefaults.standard.bool(forKey: "work.quiet.enabled") }
    static var startHour: Int { (UserDefaults.standard.object(forKey: "work.quiet.start") as? Int) ?? 20 }
    static var endHour: Int { (UserDefaults.standard.object(forKey: "work.quiet.end") as? Int) ?? 9 }
    static var isActive: Bool {
        guard enabled else { return false }
        let h = Calendar.current.component(.hour, from: Date())
        return startHour <= endHour ? (h >= startHour && h < endHour) : (h >= startHour || h < endHour)
    }
    static var endLabel: String { String(format: "%02d:00", endHour) }
}

/// «Забота» — wellbeing hub: weekly mood rhythm, quiet hours, a breathing
/// micro-pause, and the evening wind-down. Reached from the hub's heart button.
struct WorkWellbeingView: View {
    @ObservedObject private var mood = WorkMoodStore.shared
    @AppStorage("work.quiet.enabled") private var quietEnabled = false
    @AppStorage("work.quiet.start") private var quietStart = 20
    @AppStorage("work.quiet.end") private var quietEnd = 9
    @State private var showBreathe = false
    @State private var showWindDown = false

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                moodCard
                quietCard
                Button { showBreathe = true } label: {
                    Label(t("work.breathe", "Дыши — минутная пауза"), systemImage: "wind")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity).padding(.vertical, 13)
                        .background(WorkPalette.violet.opacity(0.16), in: Capsule())
                        .foregroundStyle(WorkPalette.violet)
                }
                .buttonStyle(.plain)
                Button { showWindDown = true } label: {
                    Label(t("work.windDown", "Завершить день"), systemImage: "moon.stars.fill")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity).padding(.vertical, 13)
                        .background(WorkPalette.coral.opacity(0.16), in: Capsule())
                        .foregroundStyle(WorkPalette.coral)
                }
                .buttonStyle(.plain)
            }
            .padding(16)
        }
        .zjScreen()
        .navigationTitle(t("work.wellbeing", "Забота"))
        .navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(isPresented: $showBreathe) { BreathingView() }
        .sheet(isPresented: $showWindDown) { WindDownView() }
    }

    private var moodCard: some View {
        let week = mood.lastWeek()
        return VStack(alignment: .leading, spacing: 10) {
            Text(t("work.moodRhythm", "Твой ритм за неделю"))
                .font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
            HStack(alignment: .bottom, spacing: 8) {
                ForEach(Array(week.enumerated()), id: \.offset) { _, e in
                    Capsule()
                        .fill(e > 0 ? AnyShapeStyle(LinearGradient(colors: [WorkPalette.violet, WorkPalette.coral],
                                                                   startPoint: .bottom, endPoint: .top))
                                    : AnyShapeStyle(Color.zjTertiary))
                        .frame(height: e > 0 ? CGFloat(10 + e * 8) : 6)
                        .frame(maxWidth: .infinity)
                }
            }
            .frame(height: 52)
        }
        .padding(16).glassCard(cornerRadius: 20)
    }

    private var quietCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle(isOn: $quietEnabled) {
                Label(t("work.quietHours", "Тихие часы"), systemImage: "moon.fill")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
            }
            .tint(WorkPalette.violet)
            if quietEnabled {
                Stepper(t("work.quietFrom", "С") + " " + String(format: "%02d:00", quietStart),
                        value: $quietStart, in: 0...23)
                Stepper(t("work.quietTo", "До") + " " + String(format: "%02d:00", quietEnd),
                        value: $quietEnd, in: 0...23)
                Text(t("work.quietNote", "В это время приложение не беспокоит напоминаниями"))
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
        .padding(16).glassCard(cornerRadius: 20)
    }
}

/// 60-second box-breathing overlay (4-4-4-4): the circle grows on inhale,
/// holds, shrinks on exhale, holds — with a soft haptic at each turn.
struct BreathingView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var big = false
    @State private var phaseIdx = 0
    @State private var elapsed = 0
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
    private let phases: [(String, String)] = [
        ("work.breatheIn", "Вдох"), ("work.breatheHold", "Задержка"),
        ("work.breatheOut", "Выдох"), ("work.breatheHold", "Задержка"),
    ]

    var body: some View {
        ZStack {
            Color.zjBackground.ignoresSafeArea()
            Color.black.opacity(0.4).ignoresSafeArea()
            VStack(spacing: 28) {
                Spacer()
                ZStack {
                    Circle()
                        .fill(RadialGradient(colors: [WorkPalette.violet, WorkPalette.coral],
                                             center: .center, startRadius: 5, endRadius: 150))
                        .frame(width: big ? 250 : 130, height: big ? 250 : 130)
                        .animation(.easeInOut(duration: 4), value: big)
                    Text(t(phases[phaseIdx].0, phases[phaseIdx].1))
                        .font(.title2.weight(.semibold)).foregroundStyle(.white)
                }
                Spacer()
                Button { dismiss() } label: {
                    Text(t("work.exitFocus", "Выйти")).font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.85))
                }
                .padding(.bottom, 34)
            }
        }
        .onAppear { big = true }
        .onReceive(timer) { _ in
            elapsed += 1
            if elapsed >= 60 { dismiss(); return }
            if elapsed % 4 == 0 {
                phaseIdx = (phaseIdx + 1) % phases.count
                if phaseIdx == 0 { big = true } else if phaseIdx == 2 { big = false }
                UIImpactFeedbackGenerator(style: .soft).impactOccurred()
            }
        }
    }
}

/// Evening wind-down — a calm recap of today's wins + a "good evening" close.
struct WindDownView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var profile: ProfileStore
    @State private var done = 0
    @State private var comments = 0

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                Image(systemName: "moon.stars.fill").font(.system(size: 46))
                    .foregroundStyle(WorkPalette.violet).padding(.top, 36)
                Text(t("work.windDownTitle", "Хорошего вечера 🌙"))
                    .font(.title2.weight(.bold)).foregroundStyle(.primary)
                HStack(spacing: 12) {
                    WorkStatTile(value: "\(done)", label: t("work.statDone", "Готово"),
                                 tint: WorkPalette.status(.done), icon: "checkmark.seal.fill")
                    WorkStatTile(value: "\(comments)", label: t("work.comments", "Комментарии"),
                                 tint: WorkPalette.violet, icon: "bubble.left.fill")
                }
                Text(t("work.windDownLine", "Сегодня ты хорошо поработал(а). Отдыхай."))
                    .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                Button { dismiss() } label: {
                    Text(t("common.done", "Готово")).font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity).padding(.vertical, 13)
                        .background(WorkPalette.coral, in: Capsule()).foregroundStyle(.white)
                }
                .buttonStyle(.plain).padding(.top, 8)
            }
            .padding(20)
        }
        .zjScreen()
        .task {
            if let p = try? await WorkAPI.productivity(days: 1, cacheKey: "work.winddown") {
                let me = p.members?.first { $0.user.id == profile.me?.id }
                done = me?.completed ?? 0
                comments = me?.comments ?? 0
            }
        }
    }
}
