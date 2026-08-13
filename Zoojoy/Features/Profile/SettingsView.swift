import SwiftUI

/// Safe hex → Color for the profile-ring palette. Falls back to gray so a
/// malformed literal can never become a force-unwrap crash.
private func ringHex(_ s: String) -> Color { Color(profileHex: s) ?? .gray }

@MainActor
final class SettingsViewModel: ObservableObject {
    @Published var emojiStatuses: [EmojiStatusIcon] = []
    @Published var savingDecor = false
    @Published var error: String?

    func loadEmojiStatuses() async {
        guard emojiStatuses.isEmpty else { return }
        emojiStatuses = (try? await ProfileAPI.listEmojiStatuses()) ?? []
    }

    /// PATCH /users/me/ { dm_privacy }.
    func setDMPrivacy(_ value: String) async -> MeDetail? {
        try? await ProfileAPI.updateProfile(["dm_privacy": value])
    }

    /// PATCH /users/me/ { profile_ring }.
    func setRing(_ value: String) async -> MeDetail? {
        try? await ProfileAPI.updateProfile(["profile_ring": value])
    }

    /// PATCH /users/me/ { emoji_status_icon_id }.
    func setEmoji(_ id: Int?) async -> MeDetail? {
        try? await ProfileAPI.updateProfile(idField: "emoji_status_icon_id", value: id)
    }
}

/// App settings. Mirrors RN `app/profile/settings.tsx`: language, theme,
/// auto-download data saver, premium decorations (ring + emoji,
/// staff-only), DM privacy, logout.
///
/// Language + theme are device-local preferences here (RN keeps them in a
/// local prefs store), persisted via `@AppStorage`.
struct SettingsView: View {
    @EnvironmentObject private var store: ProfileStore
    @EnvironmentObject private var auth: AuthStore
    @StateObject private var model = SettingsViewModel()

    @EnvironmentObject private var loc: LocStore
    @AppStorage("pref.theme") private var theme = "system"
    @AppStorage("pref.autoDownloadCircle") private var autoDownloadCircle = false

    @State private var emojiPickerOpen = false
    @State private var showLogoutConfirm = false
    @State private var dmPrivacyOptimistic: String?
    @State private var showZoya = false
    @State private var confirmClearZoya = false

    private var me: MeDetail? { store.me }
    private var dmPrivacySelected: String { dmPrivacyOptimistic ?? me?.dmPrivacy ?? "everyone" }
    private var canUsePremiumDecor: Bool { me?.hasPremiumFeatures == true }

    private var dmOptions: [(key: String, icon: String, label: String, sub: String)] {
        [
            ("everyone", "globe", t("catalog.all", "Все"), t("settings.dm.everyoneSub", "Любой пользователь может написать вам")),
            ("requests", "person.crop.circle.badge.plus", t("settings.dm.requests", "По заявкам"), t("settings.dm.requestsSub", "Незнакомцы сначала отправляют запрос")),
            ("nobody",   "lock.fill", t("settings2.dmNobody", "Никто"), t("settings.dm.nobodySub", "Только существующие переписки")),
        ]
    }

    private var ringChoices: [(key: String, colors: [Color], label: String)] {
        [
            ("none",   [Color(white: 0.23)],                              t("common.no", "Нет")),
            ("gold",   [ringHex("#FFD700"), ringHex("#D97706")],          t("settings.ring.gold", "Золотая")),
            ("blue",   [ringHex("#5EBAFF"), ringHex("#1E7FAA")],          t("settings.ring.blue", "Синяя")),
            ("green",  [ringHex("#34D399"), ringHex("#047857")],          t("settings.ring.green", "Зелёная")),
            ("purple", [ringHex("#C084FC"), ringHex("#6B21A8")],          t("settings.ring.purple", "Фиолетовая")),
            ("fire",   [ringHex("#FBBF24"), ringHex("#EF4444")],          t("settings.ring.fire", "Огонь")),
            ("sunset", [ringHex("#F472B6"), ringHex("#FB923C")],          t("settings.ring.sunset", "Закат")),
            ("mint",   [ringHex("#A7F3D0"), ringHex("#0F766E")],          t("settings.ring.mint", "Мята")),
            ("ocean",  [ringHex("#22D3EE"), ringHex("#1E3A8A")],          t("settings.ring.ocean", "Океан")),
        ]
    }

    var body: some View {
        Form {
            languageSection
            themeSection
            downloadsSection
            if canUsePremiumDecor { decorSection }
            dmSection
            zoyaSection
            logoutSection
            creditsSection
        }
        .navigationTitle(t("profile.settings", "Настройки"))
        .navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(isPresented: $showZoya) { ZoyaChatView() }
        .confirmationDialog(t("settings.zoya.clearTitle", "Очистить чат с Zoya?"),
                            isPresented: $confirmClearZoya, titleVisibility: .visible) {
            Button(t("settings.zoya.clear", "Очистить"), role: .destructive) { ZoyaChatModel.shared.clearHistory() }
            Button(t("common.cancel", "Отмена"), role: .cancel) {}
        }
        .task { if canUsePremiumDecor { await model.loadEmojiStatuses() } }
        .sheet(isPresented: $emojiPickerOpen) {
            EmojiStatusPicker(statuses: model.emojiStatuses,
                              currentId: me?.emojiStatusIcon?.id) { id in
                selectEmoji(id)
            }
        }
        .confirmationDialog(t("settings.logoutConfirm", "Выйти из аккаунта?"), isPresented: $showLogoutConfirm, titleVisibility: .visible) {
            Button(t("profile.logout", "Выйти"), role: .destructive) { Task { await auth.logout() } }
            Button(t("common.cancel", "Отмена"), role: .cancel) {}
        }
        .alert(t("common.error", "Ошибка"), isPresented: .init(get: { model.error != nil },
                                            set: { if !$0 { model.error = nil } })) {
            Button(t("common.ok", "OK"), role: .cancel) {}
        } message: { Text(model.error ?? "") }
        .zjScreen()
    }

    private var languageSection: some View {
        Section(t("profile.language", "Язык")) {
            Picker(t("profile.language", "Язык"), selection: $loc.lang) {
                Text("🇷🇺 Русский").tag("ru")
                Text("🇺🇿 O'zbek").tag("uz")
            }
            .pickerStyle(.inline)
            .labelsHidden()
        }
    }

    private var themeSection: some View {
        Section(t("profile.theme", "Тема")) {
            Picker(t("profile.theme", "Тема"), selection: $theme) {
                Label(t("profile.light", "Светлая"), systemImage: "sun.max").tag("light")
                Label(t("profile.dark", "Тёмная"), systemImage: "moon").tag("dark")
                Label(t("profile.system", "Системная"), systemImage: "iphone").tag("system")
            }
            .pickerStyle(.inline)
            .labelsHidden()
        }
    }

    private var downloadsSection: some View {
        Section {
            Toggle(isOn: $autoDownloadCircle) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(t("settings2.autoCircleTitle", "Авто-загрузка кружков"))
                    Text(t("settings.autoCircleSub", "Видео-кружки будут скачиваться автоматически."))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        } header: { Text(t("settings2.sectionDownloads", "Загрузки")) }
    }

    private var decorSection: some View {
        Section(t("settings2.sectionDecor", "Оформление профиля")) {
            VStack(alignment: .leading, spacing: 8) {
                Text(t("settings.decor.ring", "Рамка")).font(.caption.weight(.bold)).foregroundStyle(.secondary)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(ringChoices, id: \.key) { ring in
                            let active = (me?.profileRing ?? "none") == ring.key
                            Button {
                                selectRing(ring.key)
                            } label: {
                                VStack(spacing: 4) {
                                    Circle()
                                        .fill(LinearGradient(colors: ring.colors,
                                                             startPoint: .top, endPoint: .bottom))
                                        .frame(width: 40, height: 40)
                                        .overlay(Circle().fill(profileCoralLight).frame(width: 28, height: 28))
                                        .overlay(Circle().stroke(profileCoral, lineWidth: active ? 2 : 0).frame(width: 46, height: 46))
                                        .scaleEffect(active ? 1.07 : 1)
                                    Text(ring.label).font(.system(size: 10, weight: .bold)).lineLimit(1)
                                        .foregroundStyle(active ? profileCoral : Color.primary)
                                }
                                .frame(width: 60)
                            }
                            .pressable(scale: 0.9)
                        }
                    }
                }
            }
            Button {
                emojiPickerOpen = true
            } label: {
                HStack(spacing: 12) {
                    if let icon = me?.emojiStatusIcon?.imageURL {
                        AsyncImage(url: icon) { $0.resizable().scaledToFit() } placeholder: { Color.clear }
                            .frame(width: 28, height: 28)
                    } else {
                        ProfileIconChip(systemName: "plus", tint: profileCoral, size: 32)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(me?.emojiStatusIcon?.name ?? t("settings.decor.pickEmoji", "Выбрать эмодзи")).foregroundStyle(.primary)
                        Text(t("settings.decor.emojiSub", "Виден всем рядом с вашим именем")).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.tertiary)
                }
            }
        }
    }

    private var dmSection: some View {
        Section(t("settings.dm.section", "Кто может писать")) {
            ForEach(dmOptions, id: \.key) { opt in
                Button {
                    selectDMPrivacy(opt.key)
                } label: {
                    HStack(spacing: 12) {
                        ProfileIconChip(systemName: opt.icon, tint: profileCoral)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(opt.label).foregroundStyle(.primary)
                            Text(opt.sub).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if dmPrivacySelected == opt.key {
                            Image(systemName: "checkmark").foregroundStyle(profileCoral)
                                .transition(.scale.combined(with: .opacity))
                        }
                    }
                }
            }
        }
        .sensoryFeedback(.selection, trigger: dmPrivacySelected)
    }

    private func selectRing(_ key: String) {
        let snapshot = store.me?.profileRing
        guard key != (snapshot ?? "none") else { return }
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
            store.me?.profileRing = key
        }
        Task {
            if let updated = await model.setRing(key) {
                store.me = updated
            } else {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                    store.me?.profileRing = snapshot
                }
                model.error = t("settings.error.ring", "Не удалось изменить рамку профиля")
            }
        }
    }

    private func selectEmoji(_ id: Int?) {
        let snapshot = store.me?.emojiStatusIcon
        let picked = id.flatMap { wanted in model.emojiStatuses.first { $0.id == wanted } }
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
            store.me?.emojiStatusIcon = picked
        }
        emojiPickerOpen = false
        Task {
            if let updated = await model.setEmoji(id) {
                store.me = updated
            } else {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                    store.me?.emojiStatusIcon = snapshot
                }
                model.error = t("settings.error.emoji", "Не удалось изменить эмодзи-статус")
            }
        }
    }

    private func selectDMPrivacy(_ key: String) {
        let previous = dmPrivacySelected
        guard key != previous else { return }
        withAnimation(.easeInOut(duration: 0.2)) { dmPrivacyOptimistic = key }
        Task {
            if let updated = await model.setDMPrivacy(key) {
                store.me = updated
                dmPrivacyOptimistic = nil
            } else {
                withAnimation(.easeInOut(duration: 0.2)) { dmPrivacyOptimistic = previous }
                model.error = t("settings.error.privacy", "Не удалось изменить настройку приватности")
            }
        }
    }

    private var zoyaSection: some View {
        Section(t("settings.zoya.section", "AI-помощник")) {
            ZoyaOfflineModelRow()
            Button { showZoya = true } label: {
                Label(t("settings.zoya.open", "Открыть чат с Zoya"), systemImage: "bubbles.and.sparkles.fill")
            }
            Button(role: .destructive) { confirmClearZoya = true } label: {
                Label(t("settings.zoya.clear", "Очистить историю с Zoya"), systemImage: "trash")
            }
        }
    }

    /// Attribution required by our Telegram licence — some chat interactions
    /// (composer, voice / round-video recording, media picker) are modeled on
    /// Telegram's UX.
    private var creditsSection: some View {
        Section {
            Text(t("settings.about.credits",
                   "Некоторые функции чата вдохновлены Telegram."))
                .font(.footnote)
                .foregroundStyle(.secondary)
        } header: {
            Text(t("settings.about.section", "О приложении"))
        }
    }

    private var logoutSection: some View {
        Section {
            Button(role: .destructive) { showLogoutConfirm = true } label: {
                Label(t("profile.logout", "Выйти"), systemImage: "rectangle.portrait.and.arrow.right")
                    .frame(maxWidth: .infinity)
            }
        }
    }
}

/// Offline-AI (on-device Zoya) download entry for Settings — mirrors the chat
/// banner's state machine as a grouped settings row: download + size when not
/// downloaded, live progress while downloading, "Готов" once on disk, retry on
/// failure, and nothing on devices too small to run a local model.
private struct ZoyaOfflineModelRow: View {
    @ObservedObject private var local = ZoyaLocalEngine.shared
    @ObservedObject private var store = ZoyaLocalEngine.shared.store
    @State private var confirmDownload = false

    var body: some View {
        content
            .confirmationDialog(
                t("zoya.dlConfirmTitle", "Скачать офлайн-ИИ?"),
                isPresented: $confirmDownload, titleVisibility: .visible
            ) {
                Button(String(format: t("zoya.dlConfirmAction", "Скачать · ~%@"), sizeText)) {
                    Task { await local.download() }
                }
                Button(t("common.cancel", "Отмена"), role: .cancel) {}
            } message: {
                Text(String(format: t("zoya.dlConfirmMsg",
                    "Модель ИИ займёт ~%@ и загрузится один раз. Загрузка может использовать мобильный трафик."),
                    sizeText))
            }
    }

    @ViewBuilder
    private var content: some View {
        switch store.state {
        case .unsupported:
            EmptyView()

        case .notDownloaded:
            Button { confirmDownload = true } label: {
                HStack(spacing: 12) {
                    ProfileIconChip(systemName: "arrow.down.circle.fill", tint: profileCoral)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(t("settings.zoya.dlTitle", "Скачать офлайн-ИИ")).foregroundStyle(.primary)
                        Text("\(store.spec?.name ?? "Qwen") · ~\(sizeText) · \(t("zoya.dlSub", "без интернета"))")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    Text(t("zoya.dlAction", "Скачать"))
                        .font(.caption.weight(.bold)).foregroundStyle(.white)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(profileCoral, in: Capsule())
                }
            }

        case .downloading(let p):
            HStack(spacing: 12) {
                ProfileIconChip(systemName: "arrow.down.circle", tint: profileCoral)
                VStack(alignment: .leading, spacing: 5) {
                    Text(String(format: t("zoya.dlProgress", "Загрузка ИИ… %d%%"), Int(p * 100)))
                        .font(.subheadline)
                    ProgressView(value: p).tint(profileCoral)
                }
            }

        case .ready:
            HStack(spacing: 12) {
                ProfileIconChip(systemName: "checkmark.seal.fill", tint: .green)
                Text(t("settings.zoya.ready", "Офлайн-ИИ готов")).foregroundStyle(.primary)
                Spacer()
            }

        case .failed:
            Button { confirmDownload = true } label: {
                HStack(spacing: 12) {
                    ProfileIconChip(systemName: "exclamationmark.triangle.fill", tint: .orange)
                    Text(t("settings.zoya.dlFailed", "Не удалось скачать — повторить")).foregroundStyle(.primary)
                    Spacer()
                }
            }
        }
    }

    private var sizeText: String {
        String(format: "%.1f ГБ", Double(store.spec?.approxBytes ?? 0) / 1_073_741_824)
    }
}

/// Curated emoji-status icon picker sheet (GET /emoji-statuses/).
struct EmojiStatusPicker: View {
    let statuses: [EmojiStatusIcon]
    let currentId: Int?
    let onPick: (Int?) -> Void
    @Environment(\.dismiss) private var dismiss

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 12), count: 5)

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: columns, spacing: 16) {
                    Button { onPick(nil) } label: {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(Color(.secondarySystemFill))
                            .frame(height: 56)
                            .overlay(Image(systemName: "xmark").foregroundStyle(.secondary))
                            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .stroke(profileCoral, lineWidth: currentId == nil ? 2 : 0))
                    }
                    ForEach(statuses) { s in
                        Button { onPick(s.id) } label: {
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(Color(.secondarySystemFill))
                                .frame(height: 56)
                                .overlay {
                                    AsyncImage(url: s.imageURL) { $0.resizable().scaledToFit().padding(10) }
                                        placeholder: { ProgressView() }
                                }
                                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .stroke(profileCoral, lineWidth: currentId == s.id ? 2 : 0))
                        }
                    }
                }
                .padding()
            }
            .navigationTitle(t("settings.emojiStatus.title", "Эмодзи-статус"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(t("common.close", "Закрыть")) { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}
