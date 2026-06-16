import SwiftUI

@MainActor
final class PawsViewModel: ObservableObject {
    @Published var me: PawsMe?
    @Published var history: [PawsAward] = []
    @Published var total = 0
    @Published var loading = false
    @Published var error: String?

    func load() async {
        loading = true; error = nil
        if me == nil, let cached: PawsMe = ResponseCache.shared.object(for: ProfileCacheKey.pawsMe) {
            me = cached
        }
        if history.isEmpty, let page: PawsHistory = ResponseCache.shared.object(for: ProfileCacheKey.pawsHistory) {
            history = page.results
            total = page.total
        }
        async let meCall = ProfileAPI.getMyPaws()
        async let historyCall = ProfileAPI.getMyPawsHistory(page: 1)
        do {
            me = try await meCall
            let page = try await historyCall
            history = page.results
            total = page.total
        } catch {
            if me == nil { self.error = zjErrorMessage(error) }
        }
        loading = false
    }
}

/// Paws (loyalty) gamification screen — balance, tier card, earn guide,
/// and award history. Mirrors RN `app/profile/paws.tsx` + `app/paws.tsx`.
struct PawsView: View {
    @StateObject private var model = PawsViewModel()

    private var earnGuide: [(delta: String, label: String)] {
        [
            ("+10", t("paws.earn.listing", "Публикация объявления")),
            ("+50", t("paws.earn.adoption", "Успешное пристройство")),
            ("+30", t("paws.earn.mission", "Завершённая волонтёрская миссия")),
            ("+25", t("paws.earn.invite", "Приглашённый друг")),
            ("+15", t("paws.earn.shelter", "Помощь приюту")),
        ]
    }

    var body: some View {
        ScrollView {
            if model.loading && model.me == nil {
                PawsSkeleton()
            } else if let error = model.error, model.me == nil {
                LoadFailureView(message: error) { Task { await model.load() } }.frame(minHeight: 300)
            } else {
                VStack(spacing: 18) {
                    balanceCard
                    tierCard
                    earnSection
                    historySection
                }
                .padding()
            }
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle(t("paws.title", "Мои лапки"))
        .navigationBarTitleDisplayMode(.inline)
        .task { await model.load() }
        .refreshable { await model.load() }
    }

    private var balanceCard: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(t("paws.balance", "БАЛАНС")).font(.caption.weight(.black)).tracking(1.4).foregroundStyle(.white.opacity(0.85))
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text("\(model.me?.balance ?? 0)")
                    .font(.system(size: 52, weight: .black))
                    .foregroundStyle(.white)
                Text("🐾").font(.title)
            }
            Text("\(t("paws.lifetimeEarned", "Всего заработано")): \(model.me?.lifetimeEarned ?? 0)")
                .font(.caption).foregroundStyle(.white.opacity(0.85))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(22)
        .background(LinearGradient(colors: [profileCoralLight, profileCoral],
                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private var tierCard: some View {
        let tier = model.me?.tier ?? .newcomer
        return HStack(spacing: 14) {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(.white.opacity(0.22))
                .frame(width: 56, height: 56)
                .overlay(Image(systemName: "rosette").font(.title).foregroundStyle(.white))
            VStack(alignment: .leading, spacing: 2) {
                Text(t("volunteer.levelLabel", "УРОВЕНЬ")).font(.caption.weight(.black)).tracking(1.4).foregroundStyle(.white.opacity(0.85))
                Text(tier.label).font(.title2.weight(.black)).foregroundStyle(.white)
            }
            Spacer()
        }
        .padding(18)
        .background(LinearGradient(colors: tierGradient(tier),
                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private func tierGradient(_ tier: PawsTier) -> [Color] {
        func hex(_ s: String) -> Color { Color(profileHex: s) ?? .gray }
        switch tier {
        case .newcomer: return [hex("#A89B8E"), hex("#8B7E74")]
        case .bronze:   return [hex("#D9A45A"), hex("#B07900")]
        case .silver:   return [hex("#A8B5C0"), hex("#7C8B95")]
        case .gold:     return [hex("#FFD45A"), hex("#FFB300")]
        case .platinum: return [hex("#C8B4E0"), hex("#7C5CFC")]
        }
    }

    private var earnSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(t("paws.howToEarn", "КАК ЗАРАБАТЫВАТЬ")).font(.caption.weight(.black)).tracking(1.4).foregroundStyle(.secondary)
            VStack(spacing: 0) {
                ForEach(earnGuide, id: \.label) { row in
                    HStack {
                        Text(row.label).font(.subheadline)
                        Spacer()
                        Text(row.delta).font(.subheadline.weight(.black)).foregroundStyle(.green)
                    }
                    .padding(.vertical, 6)
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 4)
            .background(Color(.secondarySystemGroupedBackground),
                        in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }

    private var historySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(t("paws.history", "ИСТОРИЯ")).font(.caption.weight(.black)).tracking(1.4).foregroundStyle(.secondary)
            if model.history.isEmpty {
                Text(t("paws.empty", "Пока пусто. Опубликуйте объявление, помогите приюту или возьмите миссию — лапки появятся здесь."))
                    .font(.subheadline).foregroundStyle(.secondary)
            } else {
                VStack(spacing: 0) {
                    ForEach(model.history) { award in
                        PawsAwardRow(award: award)
                        if award.id != model.history.last?.id { Divider() }
                    }
                }
                .padding(.horizontal, 4)
                .background(Color(.secondarySystemGroupedBackground),
                            in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                if model.history.count < model.total {
                    Text("\(t("paws.shown", "Показано")) \(model.history.count) \(t("common.outOf", "из")) \(model.total)")
                        .font(.caption).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                }
            }
        }
    }
}

/// Cold-load placeholder for the Paws screen — balance card, tier card,
/// earn-guide rows, and a few history rows so the layout doesn't pop.
private struct PawsSkeleton: View {
    var body: some View {
        VStack(spacing: 18) {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(profileSkeletonFill).frame(height: 150)
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(profileSkeletonFill).frame(height: 92)
            VStack(alignment: .leading, spacing: 8) {
                SkeletonBar(width: 150, height: 12)
                VStack(spacing: 14) {
                    ForEach(0..<5, id: \.self) { _ in
                        HStack {
                            SkeletonBar(width: 160, height: 14)
                            Spacer()
                            SkeletonBar(width: 36, height: 14)
                        }
                    }
                }
                .padding(16)
                .background(Color(.secondarySystemGroupedBackground),
                            in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            VStack(alignment: .leading, spacing: 8) {
                SkeletonBar(width: 90, height: 12)
                VStack(spacing: 0) {
                    ForEach(0..<3, id: \.self) { _ in SkeletonRow(avatar: true, lines: 2) }
                }
                .padding(.horizontal, 12)
                .background(Color(.secondarySystemGroupedBackground),
                            in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
        }
        .padding()
        .shimmering()
        .accessibilityHidden(true)
    }
}

/// Single paws-award row: reason icon, label, note, relative date, delta.
struct PawsAwardRow: View {
    let award: PawsAward

    private var iconInfo: (icon: String, tint: Color) {
        let r = award.reason.lowercased()
        if r.contains("animal") || r.contains("listing") { return ("plus.square.fill", profileCoral) }
        if r.contains("story") || r.contains("post") { return ("camera.fill", profileCoralLight) }
        if r.contains("adopt") { return ("heart.fill", .green) }
        if r.contains("volunteer") || r.contains("mission") { return ("safari.fill", profileViolet) }
        if r.contains("invite") || r.contains("referr") { return ("person.badge.plus", .blue) }
        if r.contains("shelter") || r.contains("donat") { return ("house.fill", profileViolet) }
        if r.contains("penalty") || r.contains("revoke") || r.contains("abuse") {
            return ("exclamationmark.triangle.fill", .red)
        }
        return ("circle.fill", .secondary)
    }

    var body: some View {
        HStack(spacing: 12) {
            ProfileIconChip(systemName: iconInfo.icon, tint: iconInfo.tint, size: 38)
            VStack(alignment: .leading, spacing: 1) {
                Text(award.reasonLabel.isEmpty ? award.reason : award.reasonLabel)
                    .font(.subheadline.weight(.bold))
                if !award.note.isEmpty {
                    Text(award.note).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Text(award.createdAt.pawsRelative).font(.caption2).foregroundStyle(.secondary)
            }
            Spacer()
            Text("\(award.delta > 0 ? "+" : "")\(award.delta)")
                .font(.headline.weight(.black))
                .foregroundStyle(award.delta > 0 ? .green : .red)
        }
        .padding(.vertical, 10).padding(.horizontal, 12)
    }
}
