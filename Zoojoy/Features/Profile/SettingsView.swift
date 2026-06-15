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

    @AppStorage("pref.lang") private var lang = "ru"
    @AppStorage("pref.theme") private var theme = "system"
    @AppStorage("pref.autoDownloadCircle") private var autoDownloadCircle = false

    @State private var emojiPickerOpen = false
    @State private var showLogoutConfirm = false
    @State private var dmPrivacyOptimistic: String?

    private var me: MeDetail? { store.me }
    private var dmPrivacySelected: String { dmPrivacyOptimistic ?? me?.dmPrivacy ?? "everyone" }
    private var canUsePremiumDecor: Bool { me?.isStaff == true || me?.isSuperuser == true }

    private let dmOptions: [(key: String, icon: String, label: String, sub: String)] = [
        ("everyone", "globe", "Все", "Любой пользователь может написать вам"),
        ("requests", "person.crop.circle.badge.plus", "По заявкам", "Незнакомцы сначала отправляют запрос"),
        ("nobody",   "lock.fill", "Никто", "Только существующие переписки"),
    ]

    private let ringChoices: [(key: String, colors: [Color], label: String)] = [
        ("none",   [Color(white: 0.23)],                              "Нет"),
        ("gold",   [ringHex("#FFD700"), ringHex("#D97706")],          "Золотая"),
        ("blue",   [ringHex("#5EBAFF"), ringHex("#1E7FAA")],          "Синяя"),
        ("green",  [ringHex("#34D399"), ringHex("#047857")],          "Зелёная"),
        ("purple", [ringHex("#C084FC"), ringHex("#6B21A8")],          "Фиолетовая"),
        ("fire",   [ringHex("#FBBF24"), ringHex("#EF4444")],          "Огонь"),
        ("sunset", [ringHex("#F472B6"), ringHex("#FB923C")],          "Закат"),
        ("mint",   [ringHex("#A7F3D0"), ringHex("#0F766E")],          "Мята"),
        ("ocean",  [ringHex("#22D3EE"), ringHex("#1E3A8A")],          "Океан"),
    ]

    var body: some View {
        Form {
            languageSection
            themeSection
            downloadsSection
            if canUsePremiumDecor { decorSection }
            dmSection
            logoutSection
        }
        .navigationTitle("Настройки")
        .navigationBarTitleDisplayMode(.inline)
        .task { if canUsePremiumDecor { await model.loadEmojiStatuses() } }
        .sheet(isPresented: $emojiPickerOpen) {
            EmojiStatusPicker(statuses: model.emojiStatuses,
                              currentId: me?.emojiStatusIcon?.id) { id in
                selectEmoji(id)
            }
        }
        .confirmationDialog("Выйти из аккаунта?", isPresented: $showLogoutConfirm, titleVisibility: .visible) {
            Button("Выйти", role: .destructive) { Task { await auth.logout() } }
            Button("Отмена", role: .cancel) {}
        }
        .alert("Ошибка", isPresented: .init(get: { model.error != nil },
                                            set: { if !$0 { model.error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(model.error ?? "") }
    }

    private var languageSection: some View {
        Section("Язык") {
            Picker("Язык", selection: $lang) {
                Text("🇷🇺 Русский").tag("ru")
                Text("🇺🇿 O'zbek").tag("uz")
            }
            .pickerStyle(.inline)
            .labelsHidden()
        }
    }

    private var themeSection: some View {
        Section("Тема") {
            Picker("Тема", selection: $theme) {
                Label("Светлая", systemImage: "sun.max").tag("light")
                Label("Тёмная", systemImage: "moon").tag("dark")
                Label("Системная", systemImage: "iphone").tag("system")
            }
            .pickerStyle(.inline)
            .labelsHidden()
        }
    }

    private var downloadsSection: some View {
        Section {
            Toggle(isOn: $autoDownloadCircle) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Авто-загрузка кружков")
                    Text("Видео-кружки будут скачиваться автоматически.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        } header: { Text("Загрузки") }
    }

    private var decorSection: some View {
        Section("Оформление профиля") {
            VStack(alignment: .leading, spacing: 8) {
                Text("Рамка").font(.caption.weight(.bold)).foregroundStyle(.secondary)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(ringChoices, id: \.key) { ring in
                            let active = (me?.profileRing ?? "none") == ring.key
                            VStack(spacing: 4) {
                                Circle()
                                    .fill(LinearGradient(colors: ring.colors,
                                                         startPoint: .top, endPoint: .bottom))
                                    .frame(width: 40, height: 40)
                                    .overlay(Circle().fill(profileCoralLight).frame(width: 28, height: 28))
                                    .overlay(Circle().stroke(profileCoral, lineWidth: active ? 2 : 0).frame(width: 46, height: 46))
                                Text(ring.label).font(.system(size: 10, weight: .bold)).lineLimit(1)
                            }
                            .frame(width: 60)
                            .onTapGesture {
                                selectRing(ring.key)
                            }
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
                        Text(me?.emojiStatusIcon?.name ?? "Выбрать эмодзи").foregroundStyle(.primary)
                        Text("Виден всем рядом с вашим именем").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.tertiary)
                }
            }
        }
    }

    private var dmSection: some View {
        Section("Кто может писать") {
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
                        }
                    }
                }
            }
        }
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
                model.error = "Не удалось изменить рамку профиля"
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
                model.error = "Не удалось изменить эмодзи-статус"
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
                model.error = "Не удалось изменить настройку приватности"
            }
        }
    }

    private var logoutSection: some View {
        Section {
            Button(role: .destructive) { showLogoutConfirm = true } label: {
                Label("Выйти", systemImage: "rectangle.portrait.and.arrow.right")
                    .frame(maxWidth: .infinity)
            }
        }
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
            .navigationTitle("Эмодзи-статус")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}
