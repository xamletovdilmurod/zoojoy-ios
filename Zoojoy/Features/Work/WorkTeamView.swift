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

    @ViewBuilder private var presenceRail: some View {
        let users = members.map(\.user)
        let ordered = users.filter { $0.isOnline == true } + users.filter { $0.isOnline != true }
        if !ordered.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text(t("work.presence", "Кто на связи").uppercased())
                    .font(.caption.weight(.heavy)).foregroundStyle(.secondary).tracking(0.5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 14) {
                        ForEach(ordered) { u in
                            VStack(spacing: 4) {
                                WorkAvatar(user: u, size: 46, presence: true)
                                    .opacity(u.isOnline == true ? 1 : 0.5)
                                Text(u.name).font(.caption2).foregroundStyle(.secondary)
                                    .lineLimit(1).frame(maxWidth: 58)
                            }
                        }
                    }
                }
            }
        }
    }

    var body: some View {
      NavigationStack(path: $nav.path) {
        ScrollView {
            if model.loading && model.prod == nil {
                SkeletonList().padding(.horizontal, 16).padding(.top, 12)
            } else if let e = model.error, model.prod == nil {
                LoadFailureView(message: e) { Task { await model.load() } }.padding(.top, 60)
            } else {
                LazyVStack(spacing: 12) {
                    presenceRail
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
    @EnvironmentObject private var profile: ProfileStore
    @State private var climate: WorkClimate?

    private var members: [WorkProductivity.Member] { model.prod?.members ?? [] }
    private var maxActivity: Int { Swift.max(1, members.map { $0.activityTotal ?? 0 }.max() ?? 1) }
    private var isAdmin: Bool {
        (profile.me?.isStaff == true && profile.me?.isModerator != true) || profile.me?.isSuperuser == true
    }

    var body: some View {
        ScrollView {
            if model.loading && model.prod == nil {
                SkeletonList().padding(.horizontal, 16).padding(.top, 12)
            } else if let e = model.error, model.prod == nil {
                LoadFailureView(message: e) { Task { await model.load() } }.padding(.top, 60)
            } else {
                LazyVStack(spacing: 16) {
                    totals
                    if isAdmin, let c = climate { climateCard(c) }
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
        .task {
            await model.load()
            if isAdmin { climate = try? await WorkAPI.climate() }
        }
    }

    private func climateCard(_ c: WorkClimate) -> some View {
        let maxTrend = Swift.max(1.0, (c.trend ?? []).max() ?? 1)
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(t("work.climate", "Климат команды"), systemImage: "heart.text.square.fill")
                    .font(.subheadline.weight(.bold)).foregroundStyle(.primary)
                Spacer()
                Text("\(c.avg ?? 0, specifier: "%.1f")/5").font(.headline.weight(.black))
                    .foregroundStyle(WorkPalette.violet).contentTransition(.numericText())
            }
            HStack(alignment: .bottom, spacing: 6) {
                ForEach(Array((c.trend ?? []).enumerated()), id: \.offset) { _, v in
                    Capsule()
                        .fill(LinearGradient(colors: [WorkPalette.violet, WorkPalette.coral, WorkPalette.gold],
                                             startPoint: .bottom, endPoint: .top))
                        .frame(height: Swift.max(4, 46 * v / maxTrend))
                        .frame(maxWidth: .infinity)
                        .opacity(v > 0 ? 1 : 0.2)
                }
            }
            .frame(height: 46)
            HStack {
                Text(t("work.climateNote", "Данные анонимны")).font(.caption2).foregroundStyle(.tertiary)
                Spacer()
                if (c.lowCount ?? 0) > 0 {
                    Text("\(c.lowCount ?? 0) " + t("work.climateLow", "с низкой энергией"))
                        .font(.caption2).foregroundStyle(WorkPalette.coral)
                }
            }
        }
        .padding(16).glassCard(cornerRadius: 20)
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
