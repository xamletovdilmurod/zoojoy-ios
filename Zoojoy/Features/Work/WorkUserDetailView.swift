import SwiftUI

/// Deep behavioural profile for one user, pushed from the insights cohorts.
/// A glowing avatar hero, an animated score ring, usage metrics, the personal
/// 14-day activity chart, and the device/session list.
struct WorkUserDetailView: View {
    let userId: Int
    @State private var d: WorkUserInsight?
    @State private var loading = true
    @State private var error: String?
    @State private var heroIn = false
    @State private var barsIn = false

    var body: some View {
        ZStack {
            Color.zjBackground.ignoresSafeArea()
            if loading && d == nil {
                ProgressView().tint(WorkPalette.coral)
            } else if let d {
                detail(d)
            } else if let error {
                WorkInsightsError(message: error) { Task { await load() } }
            }
        }
        .navigationTitle(d?.user?.name ?? t("work.profile", "Профиль"))
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private func detail(_ d: WorkUserInsight) -> some View {
        let c = Color(workHex: d.segColor ?? "#8E8E93")
        return ScrollView {
            VStack(spacing: 18) {
                hero(d, c)
                scoreRing(d.score ?? 0, color: c)
                metricsGrid(d)
                if let s = d.series, !s.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        WorkSectionHeader(title: t("work.personalActivity", "Активность · 14 дней"))
                        WorkBarChart(series: s, animate: barsIn)
                    }
                    .padding(14).glassCard(cornerRadius: 16)
                }
                if let devs = d.devices, !devs.isEmpty { devicesSection(devs) }
            }
            .padding(16).padding(.bottom, 30)
        }
    }

    private func hero(_ d: WorkUserInsight, _ c: Color) -> some View {
        VStack(spacing: 12) {
            ZStack {
                Circle().fill(c.opacity(0.30)).frame(width: 140, height: 140).blur(radius: 22)
                WorkAvatar(user: d.user, size: 100, presence: true)
                    .overlay(Circle().stroke(c, lineWidth: 3))
                    .scaleEffect(heroIn ? 1 : 0.7)
            }
            Text(d.user?.name ?? "—").font(.title2.weight(.bold)).foregroundStyle(.primary)
            HStack(spacing: 8) {
                Text("\(d.segEmoji ?? "") \(d.segLabel ?? "")")
                    .font(.caption.weight(.bold)).foregroundStyle(c)
                    .padding(.horizontal, 10).padding(.vertical, 4)
                    .background(c.opacity(0.16), in: Capsule())
                if let role = d.role {
                    Text(role).font(.caption).foregroundStyle(.secondary)
                }
            }
            if let reason = d.reason, !reason.isEmpty {
                Text(reason).font(.subheadline).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 8)
            }
        }
        .frame(maxWidth: .infinity)
        .opacity(heroIn ? 1 : 0).offset(y: heroIn ? 0 : 16)
    }

    private func scoreRing(_ score: Int, color: Color) -> some View {
        VStack(spacing: 6) {
            ZStack {
                Circle().stroke(Color.white.opacity(0.08), lineWidth: 10)
                Circle().trim(from: 0, to: CGFloat(score) / 100 * (barsIn ? 1 : 0.0001))
                    .stroke(color, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.spring(response: 0.8, dampingFraction: 0.85), value: barsIn)
                VStack(spacing: 0) {
                    Text("\(score)").font(.system(size: 30, weight: .black)).foregroundStyle(.primary)
                    Text(t("work.engagementScore", "вовлечённость")).font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 124, height: 124)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
    }

    private func metricsGrid(_ d: WorkUserInsight) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 2), spacing: 10) {
            metricTile("\(d.sessions ?? 0)", "сессий за 30 дней", "iphone")
            metricTile("\(d.reqs ?? 0)", "действий за 30 дней", "hand.tap.fill")
            metricTile(d.daysSince == 0 ? "сегодня" : "\(d.daysSince ?? 0) дн назад", "последний вход", "clock.fill")
            metricTile("\(d.tenureDays ?? 0) дн", "с нами", "calendar")
        }
    }

    private func metricTile(_ value: String, _ label: String, _ icon: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: icon).font(.system(size: 14, weight: .semibold)).foregroundStyle(WorkPalette.coral)
            Text(value).font(.system(size: 20, weight: .black)).foregroundStyle(.primary)
            Text(label).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12).glassCard(cornerRadius: 14)
    }

    private func devicesSection(_ devs: [WorkDevice]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            WorkSectionHeader(title: t("work.devices", "Устройства и сессии"))
            VStack(spacing: 8) {
                ForEach(Array(devs.enumerated()), id: \.offset) { _, dev in
                    HStack(spacing: 12) {
                        Image(systemName: dev.source.lowercased().contains("web") ? "globe" : "iphone")
                            .font(.system(size: 18)).foregroundStyle(WorkPalette.violet).frame(width: 28)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(dev.label).font(.subheadline.weight(.medium)).foregroundStyle(.primary).lineLimit(1)
                            Text("\(dev.requests) запросов · \(dev.durationMin) мин")
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if dev.online == true {
                            Circle().fill(Color(red: 0.27, green: 0.82, blue: 0.45)).frame(width: 8, height: 8)
                        } else if let ls = dev.lastSeen {
                            Text(workRelativeDate(ls)).font(.caption2).foregroundStyle(.tertiary)
                        }
                    }
                    .padding(12).glassCard(cornerRadius: 14)
                }
            }
        }
    }

    private func load() async {
        if d == nil { loading = true }
        error = nil
        do {
            d = try await WorkAPI.userInsight(userId)
            withAnimation(.spring(response: 0.5, dampingFraction: 0.7)) { heroIn = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                withAnimation { barsIn = true }
            }
        } catch {
            self.error = (error as? APIError)?.errorDescription ?? error.localizedDescription
        }
        loading = false
    }
}
