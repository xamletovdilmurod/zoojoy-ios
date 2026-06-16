import SwiftUI

@MainActor
final class VolunteerFeedViewModel: ObservableObject {
    @Published var missions: [Mission] = []
    @Published var loading = false
    @Published var error: String?
    @Published var kind: MissionKind? = nil   // nil == "all"

    /// Featured / high-urgency missions render in the urgent strip; the
    /// rest stack underneath. Matches the RN `{ hot, rest }` split.
    var hot: [Mission] { missions.filter(\.isHot) }
    var rest: [Mission] { missions.filter { !$0.isHot } }

    /// Stable cache key per active filter, so each category paints
    /// instantly from its own cached page.
    private var cacheKey: String { "volunteer.missions.\(kind?.rawValue ?? "all")" }

    func load() async {
        loading = true
        error = nil
        let key = cacheKey
        // Cache-then-fresh: paint cached rows instantly, then refresh.
        if missions.isEmpty, let cached: [Mission] = ResponseCache.shared.list(for: key) {
            missions = cached
        }
        do {
            let filters = VolunteerAPI.MissionFilters(kind: kind)
            missions = try await VolunteerAPI.listMissions(filters, cacheKey: key)
        } catch {
            if missions.isEmpty { self.error = zjErrorMessage(error) }
        }
        loading = false
    }

    func select(_ k: MissionKind?) async {
        kind = k
        // Swap to the new category's cached page immediately (or clear, so
        // the cold skeleton shows) before the fresh fetch lands.
        missions = ResponseCache.shared.list(for: cacheKey) ?? []
        await load()
    }
}

/// "Помочь" — public missions feed. Hero, kind chips, urgent strip + feed.
/// Posting affordance shows for staff only (the `User` model exposes no
/// finer role). Public entry point for the volunteer domain.
struct VolunteerView: View {
    @EnvironmentObject private var auth: AuthStore
    @StateObject private var model = VolunteerFeedViewModel()

    private var canPost: Bool {
        if case let .signedIn(user) = auth.phase { return user.isStaff ?? false }
        return false
    }

    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottomTrailing) {
                ScrollView {
                    VStack(spacing: 14) {
                        hero
                        kindChips
                        content
                    }
                    .padding(.bottom, 100)
                }
                .refreshable { await model.load() }

                if canPost {
                    NavigationLink {
                        NewMissionView()
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 24, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 56, height: 56)
                            .background(volCoral, in: Circle())
                            .shadow(color: volCoral.opacity(0.45), radius: 14, y: 6)
                    }
                    .padding(.trailing, 18)
                    .padding(.bottom, 24)
                }
            }
            .navigationTitle(t("tabs.volunteer", "Помочь"))
            .navigationBarTitleDisplayMode(.inline)
        }
        .task { if model.missions.isEmpty { await model.load() } }
    }

    // MARK: Hero

    private var hero: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: "heart.fill")
                    .font(.system(size: 24))
                    .foregroundStyle(.white)
                    .frame(width: 52, height: 52)
                    .background(Color.white.opacity(0.20), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(t("volunteer.heroKicker", "ВОЛОНТЁРСТВО"))
                        .font(.system(size: 11, weight: .black)).kerning(1.4)
                        .foregroundStyle(.white.opacity(0.85))
                    Text(t("volunteer.heroTitle", "Помоги питомцам"))
                        .font(.system(size: 22, weight: .black))
                        .foregroundStyle(.white)
                }
            }
            Text(t("volunteer.heroSubtitle", "Передержка, транспорт, ветпомощь и контент — задачи ждут человека прямо сейчас."))
                .font(.system(size: 13))
                .foregroundStyle(.white.opacity(0.95))

            HStack(spacing: 8) {
                NavigationLink {
                    VolunteerProfileView()
                } label: {
                    Label(t("volunteer.ctaIWant", "Я хочу помогать"), systemImage: "person.badge.plus")
                        .font(.system(size: 13, weight: .black))
                        .foregroundStyle(volCoral)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                        .background(Color.white.opacity(0.95), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                NavigationLink {
                    MyApplicationsView()
                } label: {
                    Label(t("volunteer.ctaMyApplications", "Мои отклики"), systemImage: "list.clipboard")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 11)
                        .background(Color.black.opacity(0.18), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
            }
        }
        .padding(18)
        .background(
            LinearGradient(colors: [Color(red: 1.0, green: 0.55, blue: 0.38), volCoral, Color(red: 1.0, green: 0.72, blue: 0.30)],
                           startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: 24, style: .continuous)
        )
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    // MARK: Kind chips

    private var kindChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                VolChip(label: t("catalog.all", "Все"), systemImage: "square.grid.2x2", tint: volCoral, active: model.kind == nil) {
                    Task { await model.select(nil) }
                }
                ForEach([MissionKind.foster, .transport, .vetCare, .content, .marketing, .other]) { k in
                    VolChip(label: k.label, systemImage: k.icon, tint: k.tint, active: model.kind == k) {
                        Task { await model.select(k) }
                    }
                }
            }
            .padding(.horizontal, 16)
        }
    }

    // MARK: Content

    @ViewBuilder private var content: some View {
        if model.loading && model.missions.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    SkeletonBar(width: 28, height: 28, cornerRadius: 9)
                    SkeletonBar(width: 130, height: 16)
                }
                .padding(.horizontal, 16)
                SkeletonList(count: 4, style: .card)
            }
            .padding(.top, 8)
        } else if let error = model.error, model.missions.isEmpty {
            LoadFailureView(message: error) { Task { await model.load() } }
                .padding(.top, 24)
        } else if model.missions.isEmpty {
            emptyState
        } else {
            VStack(alignment: .leading, spacing: 12) {
                if !model.hot.isEmpty {
                    sectionHeader(icon: "bolt.fill", tint: volCoral, label: t("volunteer.urgency.high", "Срочно"),
                                  sub: "\(model.hot.count) " + pluralRu(model.hot.count, t("volunteer.pl.missionOne", "миссия"), t("volunteer.pl.missionFew", "миссии"), t("volunteer.pl.missionMany", "миссий")))
                    ForEach(model.hot) { m in missionLink(m, hot: true) }
                }
                if !model.rest.isEmpty {
                    sectionHeader(icon: "list.bullet", tint: Color(red: 0.49, green: 0.36, blue: 0.99), label: t("volunteer.sectionAll", "Все миссии"),
                                  sub: "\(model.missions.count) " + pluralRu(model.missions.count, t("volunteer.pl.openOne", "открыта"), t("volunteer.pl.openFew", "открыты"), t("volunteer.pl.openMany", "открыто")))
                        .padding(.top, 4)
                    ForEach(model.rest) { m in missionLink(m, hot: false) }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)
        }
    }

    private func missionLink(_ m: Mission, hot: Bool) -> some View {
        NavigationLink {
            MissionView(id: m.id)
        } label: {
            MissionCard(mission: m, hot: hot)
        }
        .buttonStyle(.plain)
    }

    private func sectionHeader(icon: String, tint: Color, label: String, sub: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 14)).foregroundStyle(tint)
                .frame(width: 28, height: 28)
                .background(tint.opacity(0.13), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            Text(label).font(.system(size: 16, weight: .black))
            Text(sub).font(.system(size: 11.5, weight: .bold)).foregroundStyle(.secondary)
        }
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "heart")
                .font(.system(size: 36)).foregroundStyle(volCoral)
                .frame(width: 84, height: 84)
                .background(volCoral.opacity(0.10), in: Circle())
            Text(t("volunteer.emptyTitle", "Пока нет миссий"))
                .font(.system(size: 20, weight: .black))
            Text(t("volunteer.emptyBody", "Попробуйте другую категорию или включите «Я хочу помогать», чтобы приюты приглашали вас напрямую."))
                .font(.system(size: 13.5)).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if model.kind != nil {
                Button(t("volunteer.showAllCategories", "Показать все категории")) { Task { await model.select(nil) } }
                    .font(.system(size: 14, weight: .black))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 20).padding(.vertical, 10)
                    .background(volCoral, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .padding(.top, 4)
            }
        }
        .frame(maxWidth: 300)
        .padding(.horizontal, 32)
        .padding(.top, 48)
        .frame(maxWidth: .infinity)
    }
}

/// One mission card in the feed.
struct MissionCard: View {
    let mission: Mission
    var hot: Bool = false

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VolMissionThumb(mission: mission)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    VolBadge(text: mission.kind.label.uppercased(), tint: mission.kind.tint, systemImage: mission.kind.icon)
                    if mission.urgency == .high {
                        VolBadge(text: t("volunteer.badgeUrgent", "СРОЧНО"), tint: mission.urgency.tint, solid: true)
                    }
                }
                Text(mission.title)
                    .font(.system(size: 15.5, weight: .black))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                HStack(spacing: 12) {
                    if !mission.city.isEmpty {
                        metaItem(icon: "mappin.and.ellipse", text: mission.city, tint: .secondary)
                    }
                    if mission.applicationsCount > 0 {
                        metaItem(icon: "person.2.fill",
                                 text: "\(mission.applicationsCount) " + pluralRu(mission.applicationsCount, t("volunteer.pl.appOne", "отклик"), t("volunteer.pl.appFew", "отклика"), t("volunteer.pl.appMany", "откликов")),
                                 tint: Color(red: 0.49, green: 0.36, blue: 0.99))
                    }
                    if mission.hasApplied {
                        metaItem(icon: "checkmark", text: t("volunteer.youApplied", "Вы откликнулись"), tint: Color(red: 0.06, green: 0.73, blue: 0.51))
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(hot ? Color(red: 1.0, green: 0.72, blue: 0.60) : Color.primary.opacity(0.05), lineWidth: 1)
        )
        .shadow(color: hot ? volCoral.opacity(0.18) : .black.opacity(0.04), radius: hot ? 12 : 6, y: hot ? 5 : 2)
    }

    private func metaItem(icon: String, text: String, tint: Color) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon).font(.system(size: 11))
            Text(text).font(.system(size: 11.5, weight: .bold))
        }
        .foregroundStyle(tint)
    }
}
