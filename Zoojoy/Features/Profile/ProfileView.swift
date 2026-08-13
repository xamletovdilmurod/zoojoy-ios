import SwiftUI

/// Loads + caches the full `/users/me/` profile for the Profile domain.
/// Held as a `@StateObject` by `ProfileView` and passed down via
/// `@EnvironmentObject` so the edit / settings / premium screens can
/// read and refresh the same source of truth.
@MainActor
final class ProfileStore: ObservableObject {
    @Published var me: MeDetail?
    @Published var loading = false
    @Published var error: String?
    /// Live counts for the stat tiles — fetched like RN (animals/?mine=1 and
    /// adoption-requests/?role=all) so they reflect ALL the user's listings
    /// (not just the serializer's active-only listings_count) and real requests.
    @Published var listingsCountLive: Int?
    @Published var requestsCountLive: Int?

    func loadCounts() async {
        async let listings: [Animal] = (try? await APIClient.shared.requestListCached(
            "animals/", query: ["mine": "1"], cacheKey: "animals.mine")) ?? []
        async let requests: [AdoptionRequest] = (try? await APIClient.shared.requestListCached(
            "adoption-requests/", query: ["role": "all"], cacheKey: "adoption.requests.all")) ?? []
        let l = await listings, r = await requests
        listingsCountLive = l.count
        requestsCountLive = r.count
    }

    func load(force: Bool = false) async {
        if me != nil && !force { return }
        loading = true
        error = nil
        if me == nil, let cached: MeDetail = ResponseCache.shared.object(for: ProfileCacheKey.me) {
            me = cached
        }
        do {
            me = try await ProfileAPI.fetchMe()
        } catch {
            if me == nil { self.error = zjErrorMessage(error) }
        }
        loading = false
    }

    func refresh() async {
        do { me = try await ProfileAPI.fetchMe() }
        catch { /* keep last-known profile on a transient refresh failure */ }
    }
}

/// Own-profile screen. Gradient hero with avatar, stat tiles (listings /
/// requests / paws), premium status, grouped settings sections, referral
/// card, and logout. Mirrors RN `app/(app)/profile.tsx`.
struct ProfileView: View {
    /// Session-level staff hint so the staff sections don't blink in after
    /// /users/me/ loads (the tab shell already knows the signed-in user).
    var staffHint: Bool = false
    @EnvironmentObject private var auth: AuthStore
    @EnvironmentObject private var realtime: RealtimeStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var store = ProfileStore()
    @State private var showLogoutConfirm = false
    /// Drives the staggered section entrance on first appear.
    @State private var appeared = false
    /// Full-screen experiences folded in from the former «Ещё» hub.
    @State private var showZooQuest = false
    @State private var showWork = false

    private var me: MeDetail? { store.me }
    private var isStaff: Bool { staffHint || me?.isStaff == true || me?.isSuperuser == true }
    private var isPremium: Bool { me?.hasPremiumFeatures == true }
    private var canSeePremiumUpsell: Bool { me?.isStaff == true || me?.isSuperuser == true }

    /// Device top safe-area inset (status bar / Dynamic Island). The profile
    /// Builds the referral invite URL with the code safely percent-encoded
    /// as a query item, so a code with reserved characters can never make
    /// `URL(string:)` return nil (which a force-unwrap would have crashed on).
    static func referralURL(code: String) -> URL? {
        var components = URLComponents(string: "https://www.zoojoy.uz/accounts/register/")
        components?.queryItems = [URLQueryItem(name: "ref", value: code)]
        return components?.url
    }

    var body: some View {
            ScrollView {
                if store.loading && me == nil {
                    ProfileSkeleton()
                } else if let error = store.error, me == nil {
                    LoadFailureView(message: error) { Task { await store.load(force: true) } }
                        .frame(minHeight: 400)
                } else {
                    content
                }
            }
            .background(Color.zjGroupedBackground)
            .zjScreen()
            // System nav bar hidden (like Home); two glass controls float over the
            // hero card. No scroll-driven collapse or avatar shrink — the hero is
            // just the first item and scrolls away, so there's zero per-frame jank.
            .toolbar(.hidden, for: .navigationBar)
        .environmentObject(store)
        .task { await store.load(); await store.loadCounts() }
        // Re-fetch /users/me/ each time the profile appears so the listings /
        // requests counts (and balance) reflect anything posted since.
        .onAppear { Task { await store.load(force: true) } }
        // Live: a counts event (new listing/application) refreshes immediately.
        .onChange(of: realtime.countsTick) { _, _ in Task { await store.load(force: true) } }
        .refreshable { await store.refresh(); await store.loadCounts() }
        .confirmationDialog(t("profileOwner.logoutConfirm", "Выйти из аккаунта?"), isPresented: $showLogoutConfirm, titleVisibility: .visible) {
            Button(t("profile.logout", "Выйти"), role: .destructive) { Task { await auth.logout() } }
            Button(t("common.cancel", "Отмена"), role: .cancel) {}
        }
        .fullScreenCover(isPresented: $showZooQuest) { ZooQuestView() }
        .fullScreenCover(isPresented: $showWork) { WorkMiniAppView() }
    }

    @ViewBuilder private var content: some View {
        VStack(spacing: 0) {
            heroCard
            rise(0) { statsBar }
            if isPremium || canSeePremiumUpsell { rise(1) { premiumRow } }
            if !isPremium, canSeePremiumUpsell { rise(1) { premiumCTA } }
            rise(2) { communitySection }
            rise(3) { shopSection }
            rise(4) { infoSection }
            rise(5) { activitySection }
            rise(6) { accountSection }
            rise(7) { settingsSection }
            if isStaff { rise(8) { staffSection } }
            if let code = me?.referralCode, !code.isEmpty { rise(9) { referralCard(code: code) } }
            rise(10) { logoutButton }
        }
        .padding(.bottom, 32)
        .onAppear {
            guard !appeared else { return }
            if reduceMotion { appeared = true }
            else { withAnimation(.spring(response: 0.5, dampingFraction: 0.9)) { appeared = true } }
        }
    }

    /// Staggered entrance: each block fades in and rises a touch, one after
    /// another, the first time the profile appears.
    @ViewBuilder private func rise<V: View>(_ index: Int, @ViewBuilder _ view: () -> V) -> some View {
        view()
            .opacity(appeared ? 1 : 0)
            .offset(y: appeared ? 0 : 16)
            .animation(reduceMotion ? nil
                       : .spring(response: 0.5, dampingFraction: 0.88).delay(Double(index) * 0.045),
                       value: appeared)
    }

    // MARK: Hero card

    /// A single premium "membership card" hero: rich brand gradient with a
    /// faint watermark of the chosen icon, a glowing avatar, the identity, and
    /// a glass role pill. The settings + edit controls live ON the card, so they
    /// scroll away WITH it — nothing pins over the content, and there's no
    /// collapse state, no per-frame avatar shrink, no jank.
    private var heroCard: some View {
        VStack(spacing: 12) {
            HStack {
                RouterLink {
                    SettingsView().environmentObject(store)
                } label: { topChip(systemName: "gearshape") }
                Spacer()
                RouterLink {
                    EditProfileView().environmentObject(store)
                } label: { topChip(systemName: "square.and.pencil") }
            }

            ProfileAvatar(url: me?.avatarURL, initials: me?.initials ?? "?", size: 106, corner: 53)
                .overlay(Circle().strokeBorder(.white.opacity(0.92), lineWidth: 4))
                .background(Circle().fill(.white.opacity(0.30)).blur(radius: 14).padding(-8))
                .shadow(color: .black.opacity(0.35), radius: 18, y: 9)
                .padding(.top, 2)

            VStack(spacing: 6) {
                HStack(spacing: 7) {
                    Text(me?.displayName ?? me?.name ?? t("tabs.profile", "Профиль"))
                        .font(.system(size: 25, weight: .heavy))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.65)
                    if let icon = me?.emojiStatusIcon?.imageURL {
                        AnimatedImage(url: icon, contentMode: .fit).frame(width: 24, height: 24)
                    }
                    if me?.isVerified == true {
                        Image(systemName: "checkmark.seal.fill")
                            .foregroundStyle(.white)
                            .font(.system(size: 18, weight: .bold))
                    }
                }
                .shadow(color: .black.opacity(0.25), radius: 6, y: 2)

                Text("@\(me?.username ?? "")" + (me?.city.map { $0.isEmpty ? "" : "  ·  \($0)" } ?? ""))
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(.white.opacity(0.82))
                    .lineLimit(1)
                    .shadow(color: .black.opacity(0.2), radius: 4, y: 1)

                if isStaff { staffPill.padding(.top, 6) }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 14)
        .padding(.bottom, 30)
        .padding(.horizontal, 18)
        .background { heroBackground }
        .clipShape(RoundedRectangle(cornerRadius: 34, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 34, style: .continuous)
            .strokeBorder(.white.opacity(0.14), lineWidth: 1))
        .shadow(color: .black.opacity(0.22), radius: 22, y: 12)
        .padding(.horizontal, 12)
        .padding(.top, 6)
    }

    /// The hero gradient: the user's chosen colour (if any) or the brand
    /// coral→violet, lifted with two soft brand glows and a top sheen.
    private var heroBackground: some View {
        let picked = (me?.profileBackgroundColor).flatMap {
            $0.isEmpty ? nil : Color(profileHex: $0)
        }
        return ZStack {
            if let c = picked {
                LinearGradient(colors: [c.opacity(0.96), c],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            } else {
                LinearGradient(colors: [profileViolet, profileCoral, profileCoralLight],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            }
            RadialGradient(colors: [profileCoral.opacity(0.55), .clear],
                           center: UnitPoint(x: 0.12, y: -0.05), startRadius: 0, endRadius: 340)
            RadialGradient(colors: [profileViolet.opacity(0.45), .clear],
                           center: UnitPoint(x: 1.02, y: 0.55), startRadius: 0, endRadius: 320)
            heroPattern   // the chosen icon, faint, as a woven watermark
            LinearGradient(colors: [.white.opacity(0.16), .clear],
                           startPoint: .top, endPoint: .center)
                .allowsHitTesting(false)
        }
    }

    /// The user's chosen background icon tiled as a faint watermark across the
    /// card. On the vibrant gradient a low-opacity glyph reads as texture (like
    /// Telegram's pattern fills), not the busy grid it was on a flat fill.
    @ViewBuilder private var heroPattern: some View {
        if let slug = me?.profileBackgroundText, !slug.isEmpty {
            let kind = ProfileBackgroundIcon.kind(for: slug)
            GeometryReader { geo in
                let cell: CGFloat = 60
                let cols = max(2, Int((geo.size.width / cell).rounded(.up)) + 1)
                let rows = max(2, Int((geo.size.height / cell).rounded(.up)) + 1)
                let cw = geo.size.width / CGFloat(cols)
                let ch = geo.size.height / CGFloat(rows)
                ZStack {
                    ForEach(0..<rows, id: \.self) { row in
                        ForEach(0..<cols, id: \.self) { col in
                            let offset = row % 2 == 0 ? 0 : cw / 2
                            patternTile(kind)
                                .position(x: cw * (CGFloat(col) + 0.5) + offset,
                                          y: ch * (CGFloat(row) + 0.5))
                        }
                    }
                }
            }
            .allowsHitTesting(false)
            .clipped()
        }
    }

    @ViewBuilder private func patternTile(_ kind: ProfileBackgroundIcon.Kind) -> some View {
        switch kind {
        case .emoji(let char):
            Text(char).font(.system(size: 22)).opacity(0.10)
        case .symbol(let name):
            Image(systemName: name)
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(.white)
                .opacity(0.09)
        }
    }

    /// Glass role pill for staff / admins, styled to sit on the gradient.
    private var staffPill: some View {
        HStack(spacing: 6) {
            Image(systemName: me?.isSuperuser == true ? "shield.lefthalf.filled" : "eye.fill")
            Text(me?.isSuperuser == true ? t("dashboard.admin", "АДМИН") : t("profileOwner.badgeMod", "МОДЕРАТОР"))
        }
        .font(.system(size: 11, weight: .heavy))
        .tracking(1.2)
        .foregroundStyle(.white)
        .padding(.horizontal, 14).padding(.vertical, 6)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(.white.opacity(0.35), lineWidth: 1))
    }

    private func topChip(systemName: String) -> some View {
        Image(systemName: systemName)
            .font(.system(size: 18, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 42, height: 42)
            .background(.ultraThinMaterial, in: Circle())
            .overlay(Circle().strokeBorder(.white.opacity(0.25), lineWidth: 1))
            .shadow(color: .black.opacity(0.20), radius: 6, y: 3)
    }

    // MARK: Stats bar

    /// One unified glass stats strip (Объявления · Заявки · Лапки), each
    /// segment individually tappable — replaces the three detached tiles.
    private var statsBar: some View {
        HStack(spacing: 0) {
            RouterLink { MyAnimalsView() } label: {
                statSegment(icon: "square.stack.3d.up.fill", tint: profileCoral,
                            value: String(me?.listingsCount ?? store.listingsCountLive ?? 0),
                            label: t("profileOwner.statListings", "Объявления"))
            }
            statDivider
            RouterLink { AdoptionListView() } label: {
                statSegment(icon: "doc.text.fill", tint: profileViolet,
                            value: String(me?.requestsCount ?? store.requestsCountLive ?? 0),
                            label: t("profileOwner.statRequests", "Заявки"))
            }
            statDivider
            RouterLink { PawsView().environmentObject(store) } label: {
                statSegment(icon: "pawprint.fill", tint: profileCoralLight,
                            value: String(me?.pawsBalance ?? 0),
                            label: t("profileOwner.statPaws", "Лапки"))
            }
        }
        .buttonStyle(.plain)
        .background(Color.zjGroupedElevated,
                    in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous)
            .strokeBorder(.primary.opacity(0.06), lineWidth: 1))
        .padding(.horizontal, 12)
        .padding(.top, 14)
    }

    private func statSegment(icon: String, tint: Color, value: String, label: String) -> some View {
        VStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(tint)
            Text(value)
                .font(.system(size: 22, weight: .black))
                .foregroundStyle(.primary)
                .lineLimit(1).minimumScaleFactor(0.55)
            Text(label.uppercased())
                .font(.system(size: 9.5, weight: .bold))
                .tracking(0.4)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 16)
        .contentShape(Rectangle())
    }

    private var statDivider: some View {
        Rectangle().fill(.primary.opacity(0.08)).frame(width: 1, height: 36)
    }

    private var premiumRow: some View {
        RouterLink {
            PremiumView().environmentObject(store)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: isPremium ? "rosette" : "star")
                    .foregroundStyle(isPremium ? profileGold : .secondary)
                Text(isPremium ? t("profileOwner.premiumAccount", "Premium-аккаунт") : t("profileOwner.basicAccount", "Базовый аккаунт"))
                    .font(.subheadline.weight(.bold))
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(.tertiary).font(.footnote)
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
            .background(Color.zjGroupedElevated,
                        in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(isPremium ? profileGold : .clear, lineWidth: 1))
            .padding(.horizontal, 16).padding(.top, 12)
        }
        .buttonStyle(.plain)
    }

    /// Dark gradient Premium upsell — staff/mod preview only (Apple 2.1(b)
    /// hides the acquisition prompt from regular users). Mirrors the RN
    /// premium CTA card.
    private var premiumCTA: some View {
        RouterLink {
            PremiumView().environmentObject(store)
        } label: {
            HStack(spacing: 14) {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(profileGold.opacity(0.18))
                    .frame(width: 46, height: 46)
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(profileGold.opacity(0.55), lineWidth: 1))
                    .overlay(Image(systemName: "rosette").foregroundStyle(profileGold).font(.title3))
                VStack(alignment: .leading, spacing: 2) {
                    Text(t("profileOwner.premiumCtaTitle", "Откройте Premium"))
                        .font(.system(size: 15, weight: .black)).foregroundStyle(.white)
                    Text(t("profileOwner.premiumCtaSub", "Рамка, эмодзи-статус и ранние функции"))
                        .font(.caption2).foregroundStyle(.white.opacity(0.65))
                }
                Spacer(minLength: 8)
                Text(t("profileOwner.premiumCtaMore", "Подробнее"))
                    .font(.caption.weight(.black)).foregroundStyle(.black)
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .background(profileGold, in: Capsule())
            }
            .padding(16)
            .background(LinearGradient(colors: [Color(white: 0.10), Color(red: 0.18, green: 0.14, blue: 0.13)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing),
                        in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .padding(.horizontal, 16).padding(.top, 16)
        }
        .buttonStyle(.plain)
    }

    // MARK: Sections

    /// Community — folded in from the former «Ещё» tab (Telegram keeps
    /// everything reachable from the profile).
    private var communitySection: some View {
        ProfileSection(title: t("more.section.community", "Сообщество")) {
            SectionLink { SheltersListView() } label: {
                ProfileNavRow(icon: "house.lodge.fill", tint: profileCoral, title: t("profile.shelters", "Приюты"))
            }
            SectionLink { LostAnimalsView() } label: {
                ProfileNavRow(icon: "exclamationmark.magnifyingglass", tint: .orange, title: t("home.shortLostPets", "Потеряшки"))
            }
            SectionLink { VolunteerView() } label: {
                ProfileNavRow(icon: "hand.raised.fill", tint: .green, title: t("more.volunteer", "Волонтёрство"))
            }
            SectionLink { CuratorsView() } label: {
                ProfileNavRow(icon: "heart.text.square.fill", tint: profileViolet, title: t("more.curators", "Кураторство"))
            }
            SectionLink { ChannelsListView() } label: {
                ProfileNavRow(icon: "megaphone.fill", tint: .blue, title: t("home.channelsTitle", "Каналы"))
            }
        }
    }

    private var shopSection: some View {
        ProfileSection(title: t("profileOwner.sectionShopPlay", "Магазин и игры")) {
            SectionLink { ShopView() } label: {
                ProfileNavRow(icon: "bag.fill", tint: profileCoralLight, title: t("more.shop", "Магазин товаров"))
            }
            SectionLink { SellersListView() } label: {
                ProfileNavRow(icon: "storefront.fill", tint: .teal, title: t("more.sellers", "Продавцы"))
            }
            Button { showZooQuest = true } label: {
                ProfileNavRow(icon: "map.circle.fill", tint: .green, title: "ZooQuest",
                              subtitle: t("profileOwner.zooquestSub", "Исследуйте город и находите животных"))
            }
        }
    }

    private var infoSection: some View {
        ProfileSection(title: t("more.section.info", "Информация")) {
            SectionLink { DirectoryView() } label: {
                ProfileNavRow(icon: "book.closed.fill", tint: .brown, title: t("home.directoryTitle", "Справочник"))
            }
            SectionLink { ArticlesView() } label: {
                ProfileNavRow(icon: "doc.richtext.fill", tint: profileViolet, title: t("more.articles", "Статьи"))
            }
            SectionLink { ClinicsView() } label: {
                ProfileNavRow(icon: "cross.case.fill", tint: .red, title: t("more.clinics", "Клиники 24/7"))
            }
            SectionLink { ContactsView() } label: {
                ProfileNavRow(icon: "phone.fill", tint: .green, title: t("more.contacts", "Контакты"))
            }
        }
    }

    private var staffSection: some View {
        ProfileSection(title: t("more.section.staff", "Персонал")) {
            Button { showWork = true } label: {
                ProfileNavRow(icon: "checklist", tint: profileCoral,
                              title: t("work.title", "Работа"), subtitle: t("profileOwner.workSub", "Рабочее пространство команды"))
            }
            SectionLink { AdminHomeView() } label: {
                ProfileNavRow(icon: "lock.shield.fill", tint: .red, title: t("more.admin", "Админ-панель"))
            }
        }
    }

    private var accountSection: some View {
        ProfileSection(title: t("profileOwner.sectionAccountTitle", "Аккаунт")) {
            RouterLink { SecurityView().environmentObject(store) } label: {
                ProfileNavRow(icon: "shield.fill", tint: .green,
                              title: t("profile.security", "Безопасность"), subtitle: t("profileOwner.securitySub", "Пароль · 2FA · резервный email"))
            }
            RouterLink { BlockedUsersView() } label: {
                ProfileNavRow(icon: "person.crop.circle.badge.xmark", tint: profileViolet,
                              title: t("profileOwner.rowPrivacy", "Конфиденциальность"), subtitle: t("profileOwner.privacySub", "Заблокированные пользователи"))
            }
            RouterLink { DevicesView() } label: {
                ProfileNavRow(icon: "iphone", tint: .blue,
                              title: t("profileOwner.devices", "Устройства"), subtitle: t("profile.devicesSub", "Активные сессии"))
            }
            SectionLink { NotificationsView() } label: {
                ProfileNavRow(icon: "bell.fill", tint: .orange, title: t("notifications.title", "Уведомления"))
            }
        }
    }

    private var activitySection: some View {
        ProfileSection(title: t("profileOwner.sectionActivityTitle", "Активность")) {
            RouterLink { AdoptionListView() } label: {
                ProfileNavRow(icon: "doc.text.fill", tint: profileCoral, title: t("profileOwner.rowMyRequests", "Мои заявки"))
            }
            RouterLink { MyAnimalsView() } label: {
                ProfileNavRow(icon: "list.bullet", tint: profileCoralLight, title: t("profileOwner.rowMyListings", "Мои объявления"))
            }
            RouterLink { SavedView() } label: {
                ProfileNavRow(icon: "heart.fill", tint: profileCoral, title: t("tabs.saved", "Избранное"))
            }
            SectionLink { SearchView() } label: {
                ProfileNavRow(icon: "magnifyingglass", tint: .cyan, title: t("more.search", "Поиск"))
            }
        }
    }

    private var settingsSection: some View {
        ProfileSection(title: t("profileOwner.sectionSupport", "Оформление и поддержка")) {
            RouterLink { SettingsView().environmentObject(store) } label: {
                ProfileNavRow(icon: "slider.horizontal.3", tint: profileCoral,
                              title: t("profile.settings", "Настройки"), subtitle: t("profileOwner.settingsSub", "Язык · тема · приватность"))
            }
            RouterLink { DataStorageView() } label: {
                ProfileNavRow(icon: "arrow.down.circle.fill", tint: .cyan,
                              title: t("profileOwner.rowData", "Данные и память"), subtitle: t("profileOwner.dataSub", "Авто-загрузка · кэш"))
            }
            RouterLink { SupportView().environmentObject(store) } label: {
                ProfileNavRow(icon: "questionmark.circle.fill", tint: .green,
                              title: t("profile.supportLabel", "Поддержка"), subtitle: t("profileOwner.supportSub", "Напишите команде Zoojoy"))
            }
        }
    }

    private func referralCard(code: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                ProfileIconChip(systemName: "person.badge.plus", tint: profileCoral, size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(t("profileOwner.inviteTitle", "Пригласите друзей")).font(.subheadline.weight(.heavy))
                    Text(t("profileOwner.inviteSub", "Поделитесь ссылкой — вы оба получите бонусы."))
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 8) {
                Text("zoojoy.uz/…?ref=\(code)")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                if let url = Self.referralURL(code: code) {
                    ShareLink(item: url) {
                        Label(t("publicProfile.share", "Поделиться"), systemImage: "square.and.arrow.up")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12).padding(.vertical, 6)
                            .background(profileCoral, in: Capsule())
                    }
                }
            }
            .padding(10)
            .background(Color.zjGroupedElevated,
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .padding(14)
        .background(profileCoral.opacity(0.08),
                    in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .padding(.horizontal, 16).padding(.top, 20)
    }

    private var logoutButton: some View {
        Button(role: .destructive) {
            showLogoutConfirm = true
        } label: {
            Label(t("profile.logout", "Выйти"), systemImage: "rectangle.portrait.and.arrow.right")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(.red)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(Color.red.opacity(0.22), lineWidth: 1))
        }
        .pressable(scale: 0.98)
        .padding(.horizontal, 16).padding(.top, 20)
    }
}

/// Grouped, titled card section used on the Profile screen.
struct ProfileSection<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased())
                .font(.system(size: 10.5, weight: .black))
                .tracking(1.4)
                .foregroundStyle(.secondary)
                .padding(.leading, 4)
            VStack(spacing: 0) {
                content
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 16)
            .padding(.vertical, 4)
            .background(Color.zjGroupedElevated,
                        in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .padding(.horizontal, 16)
        .padding(.top, 22)
    }
}

/// Cold-load placeholder for the Profile screen — mirrors the real
/// layout (hero band, avatar, identity, stat tiles, two grouped
/// sections) so data swaps in without a shift. Shown only when there's
/// no cached profile to paint instantly.
private struct ProfileSkeleton: View {
    var body: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .bottomLeading) {
                Rectangle().fill(profileSkeletonFill).frame(height: 150)
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .fill(profileSkeletonFill)
                    .frame(width: 96, height: 96)
                    .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous)
                        .stroke(Color.zjBackground, lineWidth: 4))
                    .padding(.leading, 20)
                    .offset(y: 36)
            }
            .padding(.bottom, 36)

            VStack(alignment: .leading, spacing: 8) {
                SkeletonBar(width: 160, height: 18)
                SkeletonBar(width: 110, height: 12)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 124).padding(.trailing, 20).padding(.top, 8)

            HStack(spacing: 10) {
                ForEach(0..<3, id: \.self) { _ in
                    VStack(alignment: .leading, spacing: 8) {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(profileSkeletonFill).frame(width: 30, height: 30)
                        SkeletonBar(width: 40, height: 22)
                        SkeletonBar(width: 60, height: 10)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(Color.zjGroupedElevated,
                                in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
            }
            .padding(.horizontal, 16).padding(.top, 18)

            ForEach(0..<2, id: \.self) { _ in
                VStack(alignment: .leading, spacing: 8) {
                    SkeletonBar(width: 90, height: 11).padding(.leading, 4)
                    VStack(spacing: 0) {
                        ForEach(0..<3, id: \.self) { _ in SkeletonRow(avatar: true, lines: 2) }
                    }
                    .padding(.horizontal, 16)
                    .background(Color.zjGroupedElevated,
                                in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .padding(.horizontal, 16).padding(.top, 22)
            }
        }
        .shimmering()
        .accessibilityHidden(true)
    }
}

// MARK: - Cross-domain placeholders

/// Cross-domain: the user's own listings live in the Animals domain.
private struct MyListingsPlaceholderView: View {
    var body: some View {
        ContentUnavailableView {
            Label(t("profileOwner.rowMyListings", "Мои объявления"), systemImage: "list.bullet")
        } description: {
            Text(t("profileOwner.myListingsEmpty", "Ваши опубликованные объявления появятся здесь."))
        }
        .navigationTitle(t("profileOwner.rowMyListings", "Мои объявления"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Cross-domain: adoption requests live in the Animals domain.
private struct RequestsPlaceholderView: View {
    var body: some View {
        ContentUnavailableView {
            Label(t("profileOwner.rowMyRequests", "Мои заявки"), systemImage: "doc.text")
        } description: {
            Text(t("profileOwner.myRequestsEmpty", "Заявки на пристройство, которые вы отправили, появятся здесь."))
        }
        .navigationTitle(t("profileOwner.statRequests", "Заявки"))
        .navigationBarTitleDisplayMode(.inline)
    }
}
