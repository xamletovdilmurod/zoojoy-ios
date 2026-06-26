import SwiftUI

/// Admin-only behavioural intelligence screen — reach, the 14-day activity
/// chart, segment distribution, and the engaged / at-risk / stuck cohorts.
/// Tapping anyone opens their deep behavioural profile.
struct WorkInsightsView: View {
    @StateObject private var nav = WorkNavLock()
    @State private var data: WorkInsights?
    @State private var loading = true
    @State private var error: String?
    @State private var appeared = false
    @State private var barsIn = false

    var body: some View {
        NavigationStack(path: $nav.path) {
            ZStack {
                Color.zjBackground.ignoresSafeArea()
                content
            }
            .navigationTitle(t("work.insights", "Инсайты"))
            .navigationBarTitleDisplayMode(.inline)
            .workCloseToolbar()
            .navigationDestination(for: Int.self) { uid in
                WorkUserDetailView(userId: uid)
            }
        }
        .task { await load() }
    }

    @ViewBuilder private var content: some View {
        if loading && data == nil {
            ProgressView().tint(WorkPalette.coral)
        } else if let error, data == nil {
            WorkInsightsError(message: error) { Task { await load() } }
        } else if let d = data {
            ScrollView {
                VStack(spacing: 18) {
                    if let h = d.headline, !h.isEmpty { aiCard(h) }
                    if let r = d.reach { reachGrid(r) }
                    if let s = d.series, !s.isEmpty { activityChart(s) }
                    if let segs = d.segments, !segs.isEmpty { segmentChart(segs) }
                    if let stuck = d.stuck, !stuck.isEmpty {
                        cohort("🧭 " + t("work.stuck", "Застряли"),
                               t("work.stuckHint", "заходят, но не пользуются"),
                               stuck, WorkPalette.status(.inProgress))
                    }
                    if let ar = d.atRisk, !ar.isEmpty {
                        cohort("⚠️ " + t("work.atRisk", "Под угрозой"), nil, ar, WorkPalette.coral)
                    }
                    if let top = d.top, !top.isEmpty {
                        cohort("🔝 " + t("work.mostActive", "Самые активные"), nil, top,
                               WorkPalette.status(.done))
                    }
                }
                .padding(16).padding(.bottom, 30)
                .opacity(appeared ? 1 : 0)
                .offset(y: appeared ? 0 : 14)
            }
            .refreshable { await load(force: true) }
        }
    }

    // MARK: pieces

    private func aiCard(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "sparkles").foregroundStyle(WorkPalette.gold)
                Text(t("work.aiSummary", "Сводка ИИ"))
                    .font(.caption.weight(.heavy)).foregroundStyle(.secondary).tracking(0.5)
            }
            Text(text).font(.subheadline).foregroundStyle(.primary).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(
            LinearGradient(colors: [WorkPalette.violet.opacity(0.30), WorkPalette.coral.opacity(0.18)],
                           startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
            .stroke(Color.white.opacity(0.10)))
    }

    private func reachGrid(_ r: WorkReach) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
            WorkStatTile(value: "\(r.total ?? 0)", label: t("work.total", "всего"),
                         tint: Color(white: 0.6), icon: "person.2.fill")
            WorkStatTile(value: "\(r.dau ?? 0)", label: t("work.today", "сегодня"),
                         tint: WorkPalette.status(.done), icon: "sun.max.fill")
            WorkStatTile(value: "\(r.wau ?? 0)", label: t("work.week", "за неделю"),
                         tint: WorkPalette.status(.todo), icon: "calendar")
            WorkStatTile(value: "\(r.mau ?? 0)", label: t("work.month", "за месяц"),
                         tint: WorkPalette.violet, icon: "calendar.badge.clock")
            WorkStatTile(value: "\(r.inactive ?? 0)", label: t("work.inactive", "неактивны"),
                         tint: Color(white: 0.5), icon: "moon.zzz.fill")
        }
    }

    private func activityChart(_ series: [WorkDaily]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            WorkSectionHeader(title: t("work.opens14", "Входы в приложение · 14 дней"))
            WorkBarChart(series: series, animate: barsIn)
            HStack {
                Text(workShortDay(series.first?.day)).font(.caption2).foregroundStyle(.secondary)
                Spacer()
                Text(t("work.today", "сегодня")).font(.caption2).foregroundStyle(.secondary)
            }
        }
        .padding(14).glassCard(cornerRadius: 16)
    }

    private func segmentChart(_ segs: [WorkSegment]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            WorkSectionHeader(title: t("work.segments", "Сегменты поведения"))
            ForEach(segs) { s in
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text("\(s.emoji) \(s.label)").font(.subheadline)
                        Spacer()
                        Text("\(s.n) · \(s.pct)%").font(.caption).foregroundStyle(.secondary)
                    }
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.white.opacity(0.08))
                            Capsule().fill(Color(workHex: s.color))
                                .frame(width: max(2, geo.size.width * CGFloat(s.pct) / 100 * (barsIn ? 1 : 0.0001)))
                        }
                    }
                    .frame(height: 8)
                }
            }
        }
        .padding(14).glassCard(cornerRadius: 16)
        .animation(.spring(response: 0.6, dampingFraction: 0.85), value: barsIn)
    }

    private func cohort(_ title: String, _ hint: String?,
                        _ people: [WorkInsightPerson], _ accent: Color) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(title).font(.caption.weight(.heavy)).foregroundStyle(accent).tracking(0.4)
                if let hint { Text(hint).font(.caption2).foregroundStyle(.secondary) }
            }
            VStack(spacing: 8) {
                ForEach(people) { p in
                    Button { nav.push(p.id) } label: { WorkInsightPersonRow(person: p) }
                        .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: load

    private func load(force: Bool = false) async {
        if data == nil { loading = true }
        error = nil
        do {
            let d = try await WorkAPI.insights()
            data = d
            withAnimation(.easeOut(duration: 0.4)) { appeared = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                withAnimation { barsIn = true }
            }
        } catch {
            self.error = (error as? APIError)?.errorDescription ?? error.localizedDescription
        }
        loading = false
    }
}
