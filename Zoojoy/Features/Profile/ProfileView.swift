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
    @EnvironmentObject private var auth: AuthStore
    @StateObject private var store = ProfileStore()
    @State private var showLogoutConfirm = false

    private var me: MeDetail? { store.me }
    private var isStaff: Bool { me?.isStaff == true || me?.isSuperuser == true }
    private var isPremium: Bool { me?.isPremiumActive == true }
    private var canSeePremiumUpsell: Bool { me?.isStaff == true || me?.isSuperuser == true }

    /// Builds the referral invite URL with the code safely percent-encoded
    /// as a query item, so a code with reserved characters can never make
    /// `URL(string:)` return nil (which a force-unwrap would have crashed on).
    static func referralURL(code: String) -> URL? {
        var components = URLComponents(string: "https://www.zoojoy.uz/accounts/register/")
        components?.queryItems = [URLQueryItem(name: "ref", value: code)]
        return components?.url
    }

    var body: some View {
        NavigationStack {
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
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Профиль")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if let code = me?.referralCode, !code.isEmpty,
                   let url = Self.referralURL(code: code) {
                    ToolbarItem(placement: .topBarTrailing) {
                        ShareLink(item: url,
                                  message: Text("Присоединяйтесь к Zoojoy — находите питомцев и помогайте приютам.")) {
                            Image(systemName: "square.and.arrow.up")
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink {
                        EditProfileView().environmentObject(store)
                    } label: {
                        Image(systemName: "square.and.pencil")
                    }
                }
                ToolbarItem(placement: .topBarLeading) {
                    NavigationLink {
                        SettingsView().environmentObject(store)
                    } label: {
                        Image(systemName: "gearshape")
                    }
                }
            }
        }
        .environmentObject(store)
        .task { await store.load(); await store.loadCounts() }
        .refreshable { await store.refresh(); await store.loadCounts() }
        .confirmationDialog("Выйти из аккаунта?", isPresented: $showLogoutConfirm, titleVisibility: .visible) {
            Button("Выйти", role: .destructive) { Task { await auth.logout() } }
            Button("Отмена", role: .cancel) {}
        }
    }

    @ViewBuilder private var content: some View {
        VStack(spacing: 0) {
            hero
            identity
            statTiles
            if isPremium || canSeePremiumUpsell { premiumRow }
            if !isPremium, canSeePremiumUpsell { premiumCTA }
            accountSection
            activitySection
            settingsSection
            if let code = me?.referralCode, !code.isEmpty { referralCard(code: code) }
            logoutButton
        }
        .padding(.bottom, 32)
    }

    // MARK: Hero

    private var hero: some View {
        ZStack(alignment: .bottomLeading) {
            ProfileHeroBackground(colorHex: me?.profileBackgroundColor, iconSlug: me?.profileBackgroundText)
                .frame(height: 150)
                .overlay(alignment: .topTrailing) {
                    Text("АККАУНТ")
                        .font(.system(size: 11, weight: .black))
                        .tracking(1.4)
                        .foregroundStyle(.white.opacity(0.85))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 20)
                        .padding(.top, 18)
                }
            ProfileAvatar(url: me?.avatarURL, initials: me?.initials ?? "?")
                .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .stroke(Color(.systemBackground), lineWidth: 4))
                .padding(.leading, 20)
                .offset(y: 36)
        }
        .padding(.bottom, 36)
    }

    private var identity: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(me?.displayName ?? me?.name ?? "Профиль")
                    .font(.title3.weight(.black))
                    .lineLimit(1)
                if let icon = me?.emojiStatusIcon?.imageURL {
                    AsyncImage(url: icon) { $0.resizable().scaledToFit() } placeholder: { Color.clear }
                        .frame(width: 20, height: 20)
                }
                if me?.isVerified == true {
                    Image(systemName: "checkmark.seal.fill").foregroundStyle(.blue).font(.footnote)
                }
            }
            Text("@\(me?.username ?? "")" + (me?.city.map { $0.isEmpty ? "" : " · \($0)" } ?? ""))
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            if isStaff {
                HStack(spacing: 6) {
                    Image(systemName: me?.isSuperuser == true ? "shield.fill" : "eye.fill")
                    Text(me?.isSuperuser == true ? "АДМИН" : "МОДЕРАТОР")
                }
                .font(.system(size: 10, weight: .black))
                .tracking(1)
                .foregroundStyle(me?.isSuperuser == true ? .red : .orange)
                .padding(.horizontal, 10).padding(.vertical, 4)
                .background((me?.isSuperuser == true ? Color.red : Color.orange).opacity(0.1),
                            in: Capsule())
                .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, 124)
        .padding(.trailing, 20)
        .padding(.top, 8)
    }

    // MARK: Stat tiles

    private var statTiles: some View {
        HStack(spacing: 10) {
            NavigationLink {
                MyAnimalsView()
            } label: {
                StatTile(icon: "square.stack.3d.up.fill",
                         value: String(store.listingsCountLive ?? me?.listingsCount ?? 0), label: "Объявления", tint: profileCoral)
            }
            NavigationLink {
                AdoptionListView()
            } label: {
                StatTile(icon: "doc.text.fill",
                         value: String(store.requestsCountLive ?? 0), label: "Заявки", tint: profileViolet)
            }
            NavigationLink {
                PawsView().environmentObject(store)
            } label: {
                StatTile(icon: "pawprint.fill",
                         value: String(me?.pawsBalance ?? 0), label: "Лапки", tint: profileCoral)
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
        .padding(.top, 18)
    }

    private struct StatTile: View {
        let icon: String, value: String, label: String, tint: Color
        var body: some View {
            VStack(alignment: .leading, spacing: 6) {
                ProfileIconChip(systemName: icon, tint: tint, size: 30)
                Text(value).font(.system(size: 22, weight: .black))
                Text(label.uppercased())
                    .font(.system(size: 10.5, weight: .bold))
                    .tracking(0.6)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(Color(.secondarySystemGroupedBackground),
                        in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }

    private var premiumRow: some View {
        NavigationLink {
            PremiumView().environmentObject(store)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: isPremium ? "rosette" : "star")
                    .foregroundStyle(isPremium ? profileGold : .secondary)
                Text(isPremium ? "Premium-аккаунт" : "Базовый аккаунт")
                    .font(.subheadline.weight(.bold))
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(.tertiary).font(.footnote)
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
            .background(Color(.secondarySystemGroupedBackground),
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
        NavigationLink {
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
                    Text("Откройте Premium")
                        .font(.system(size: 15, weight: .black)).foregroundStyle(.white)
                    Text("Рамка, эмодзи-статус и ранние функции")
                        .font(.caption2).foregroundStyle(.white.opacity(0.65))
                }
                Spacer(minLength: 8)
                Text("Подробнее")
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

    private var accountSection: some View {
        ProfileSection(title: "Аккаунт") {
            NavigationLink { SecurityView().environmentObject(store) } label: {
                ProfileNavRow(icon: "shield.fill", tint: .green,
                              title: "Безопасность", subtitle: "Пароль · 2FA · резервный email")
            }
            NavigationLink { BlockedUsersView() } label: {
                ProfileNavRow(icon: "person.crop.circle.badge.xmark", tint: profileViolet,
                              title: "Конфиденциальность", subtitle: "Заблокированные пользователи")
            }
            NavigationLink { DevicesView() } label: {
                ProfileNavRow(icon: "iphone", tint: .blue,
                              title: "Устройства", subtitle: "Активные сессии")
            }
        }
    }

    private var activitySection: some View {
        ProfileSection(title: "Активность") {
            NavigationLink { AdoptionListView() } label: {
                ProfileNavRow(icon: "doc.text.fill", tint: profileCoral, title: "Мои заявки")
            }
            NavigationLink { MyAnimalsView() } label: {
                ProfileNavRow(icon: "list.bullet", tint: profileCoralLight, title: "Мои объявления")
            }
            NavigationLink { SavedView() } label: {
                ProfileNavRow(icon: "heart.fill", tint: profileCoral, title: "Избранное")
            }
        }
    }

    private var settingsSection: some View {
        ProfileSection(title: "Оформление и поддержка") {
            NavigationLink { SettingsView().environmentObject(store) } label: {
                ProfileNavRow(icon: "slider.horizontal.3", tint: profileCoral,
                              title: "Настройки", subtitle: "Язык · тема · приватность")
            }
            NavigationLink { DataStorageView() } label: {
                ProfileNavRow(icon: "arrow.down.circle.fill", tint: .cyan,
                              title: "Данные и память", subtitle: "Авто-загрузка · кэш")
            }
            NavigationLink { SupportView().environmentObject(store) } label: {
                ProfileNavRow(icon: "questionmark.circle.fill", tint: .green,
                              title: "Поддержка", subtitle: "Напишите команде Zoojoy")
            }
        }
    }

    private func referralCard(code: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                ProfileIconChip(systemName: "person.badge.plus", tint: profileCoral, size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Пригласите друзей").font(.subheadline.weight(.heavy))
                    Text("Поделитесь ссылкой — вы оба получите бонусы.")
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 8) {
                Text("zoojoy.uz/…?ref=\(code)")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                if let url = Self.referralURL(code: code) {
                    ShareLink(item: url) {
                        Label("Поделиться", systemImage: "square.and.arrow.up")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12).padding(.vertical, 6)
                            .background(profileCoral, in: Capsule())
                    }
                }
            }
            .padding(10)
            .background(Color(.secondarySystemGroupedBackground),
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
            Label("Выйти", systemImage: "rectangle.portrait.and.arrow.right")
                .font(.subheadline.weight(.bold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(Color.red.opacity(0.22), lineWidth: 1))
        }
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
            .background(Color(.secondarySystemGroupedBackground),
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
                        .stroke(Color(.systemBackground), lineWidth: 4))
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
                    .background(Color(.secondarySystemGroupedBackground),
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
                    .background(Color(.secondarySystemGroupedBackground),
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
            Label("Мои объявления", systemImage: "list.bullet")
        } description: {
            Text("Ваши опубликованные объявления появятся здесь.")
        }
        .navigationTitle("Мои объявления")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Cross-domain: adoption requests live in the Animals domain.
private struct RequestsPlaceholderView: View {
    var body: some View {
        ContentUnavailableView {
            Label("Мои заявки", systemImage: "doc.text")
        } description: {
            Text("Заявки на пристройство, которые вы отправили, появятся здесь.")
        }
        .navigationTitle("Заявки")
        .navigationBarTitleDisplayMode(.inline)
    }
}
