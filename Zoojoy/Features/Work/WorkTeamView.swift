import SwiftUI

@MainActor
final class WorkTeamViewModel: ObservableObject {
    @Published var prod: WorkProductivity?
    @Published var loading = false
    @Published var error: String?

    private let cacheKey = "work.productivity"
    private let days = 14

    func load() async {
        if prod == nil, let cached: WorkProductivity = ResponseCache.shared.object(for: cacheKey) { prod = cached }
        if prod == nil { loading = true }
        error = nil
        do {
            prod = try await WorkAPI.productivity(days: days, cacheKey: cacheKey)
        } catch {
            if prod == nil { self.error = (error as? APIError)?.errorDescription ?? error.localizedDescription }
        }
        loading = false
    }
}

/// Effort badge for a member, derived from their recent activity.
func workEffortBadge(_ m: WorkProductivity.Member) -> (String, Color) {
    let total = m.activityTotal ?? 0
    if total == 0 { return (t("work.idle", "Простаивает"), Color(white: 0.5)) }
    if let last = m.lastActive, Date().timeIntervalSince(last) > 3 * 86_400 {
        return (t("work.stale", "Давно неактивен"), WorkPalette.priority(.high))
    }
    if total >= 10 { return (t("work.hardWorker", "Активно работает"), WorkPalette.status(.done)) }
    return (t("work.inDuty", "В строю"), WorkPalette.status(.todo))
}

struct WorkTeamView: View {
    @StateObject private var model = WorkTeamViewModel()
    @StateObject private var nav = WorkNavLock()

    private var members: [WorkProductivity.Member] { model.prod?.members ?? [] }

    var body: some View {
      NavigationStack(path: $nav.path) {
        ScrollView {
            if model.loading && model.prod == nil {
                SkeletonList().padding(.horizontal, 16).padding(.top, 12)
            } else if let e = model.error, model.prod == nil {
                LoadFailureView(message: e) { Task { await model.load() } }.padding(.top, 60)
            } else {
                LazyVStack(spacing: 12) {
                    Text(t("work.periodNote", "За последние 14 дней"))
                        .font(.caption).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    ForEach(members) { memberCard($0) }
                    if members.isEmpty {
                        Text(t("work.noStaff", "Нет персонала")).foregroundStyle(.secondary).padding(.top, 40)
                    }
                }
                .padding(.horizontal, 16).padding(.vertical, 12)
            }
        }
        .zjScreen()
        .navigationTitle(t("work.team", "Команда"))
        .navigationDestination(for: String.self) { _ in WorkProductivityView() }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { nav.push("analytics") } label: {
                    Image(systemName: "chart.bar.fill")
                }
            }
        }
        .refreshable { await model.load() }
        .task { await model.load() }
        .workCloseToolbar()
      }
    }

    private func memberCard(_ m: WorkProductivity.Member) -> some View {
        let badge = workEffortBadge(m)
        return VStack(spacing: 12) {
            HStack(spacing: 12) {
                WorkAvatar(user: m.user, size: 42)
                VStack(alignment: .leading, spacing: 2) {
                    Text(m.user.name).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                    Text(m.user.isAdmin ? t("work.roleAdmin", "Администратор") : t("work.roleModerator", "Модератор"))
                        .font(.caption2).foregroundStyle(.secondary)
                }
                Spacer()
                Text(badge.0)
                    .font(.caption2.weight(.bold)).foregroundStyle(badge.1)
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(badge.1.opacity(0.16), in: Capsule())
            }
            HStack(spacing: 0) {
                stat("\(m.completed ?? 0)", t("work.statDone", "Готово"), WorkPalette.status(.done))
                stat("\(m.open ?? 0)", t("work.statOpen", "В работе"), WorkPalette.status(.inProgress))
                stat("\(m.overdue ?? 0)", t("work.statOverdue", "Просрочено"), WorkPalette.coral)
                stat("\(m.activityTotal ?? 0)", t("work.statActions", "Действий"), WorkPalette.violet)
            }
        }
        .padding(14).glassCard(cornerRadius: 16)
    }

    private func stat(_ value: String, _ label: String, _ tint: Color) -> some View {
        VStack(spacing: 3) {
            Text(value).font(.system(size: 19, weight: .bold)).foregroundStyle(tint)
            Text(label).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity)
    }
}

/// Analytics — period totals + a ranked activity bar list (who's pulling weight).
struct WorkProductivityView: View {
    @StateObject private var model = WorkTeamViewModel()

    private var members: [WorkProductivity.Member] { model.prod?.members ?? [] }
    private var maxActivity: Int { Swift.max(1, members.map { $0.activityTotal ?? 0 }.max() ?? 1) }

    var body: some View {
        ScrollView {
            if model.loading && model.prod == nil {
                SkeletonList().padding(.horizontal, 16).padding(.top, 12)
            } else if let e = model.error, model.prod == nil {
                LoadFailureView(message: e) { Task { await model.load() } }.padding(.top, 60)
            } else {
                LazyVStack(spacing: 16) {
                    totals
                    VStack(alignment: .leading, spacing: 10) {
                        WorkSectionHeader(title: t("work.leaderboard", "Рейтинг активности"))
                        VStack(spacing: 10) {
                            ForEach(members) { bar($0) }
                        }
                        .padding(14).glassCard(cornerRadius: 16)
                    }
                }
                .padding(.horizontal, 16).padding(.vertical, 12)
            }
        }
        .zjScreen()
        .navigationTitle(t("work.analytics", "Аналитика"))
        .refreshable { await model.load() }
        .task { await model.load() }
    }

    private var totals: some View {
        let done = members.reduce(0) { $0 + ($1.completed ?? 0) }
        let open = members.reduce(0) { $0 + ($1.open ?? 0) }
        let overdue = members.reduce(0) { $0 + ($1.overdue ?? 0) }
        return HStack(spacing: 12) {
            WorkStatTile(value: "\(done)", label: t("work.statDone", "Готово"),
                         tint: WorkPalette.status(.done), icon: "checkmark.seal.fill")
            WorkStatTile(value: "\(open)", label: t("work.statOpen", "В работе"),
                         tint: WorkPalette.status(.inProgress), icon: "hammer.fill")
            WorkStatTile(value: "\(overdue)", label: t("work.statOverdue", "Просрочено"),
                         tint: WorkPalette.coral, icon: "clock.badge.exclamationmark")
        }
    }

    private func bar(_ m: WorkProductivity.Member) -> some View {
        let value = m.activityTotal ?? 0
        let frac = CGFloat(value) / CGFloat(maxActivity)
        return HStack(spacing: 10) {
            WorkAvatar(user: m.user, size: 28)
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(m.user.name).font(.caption.weight(.semibold)).foregroundStyle(.primary).lineLimit(1)
                    Spacer()
                    Text("\(value)").font(.caption.weight(.bold)).foregroundStyle(.secondary)
                }
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.zjTertiary).frame(height: 7)
                        Capsule().fill(WorkPalette.coral).frame(width: Swift.max(6, g.size.width * frac), height: 7)
                    }
                }
                .frame(height: 7)
            }
        }
    }
}
