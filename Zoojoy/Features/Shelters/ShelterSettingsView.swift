import SwiftUI
import PhotosUI

@MainActor
final class ShelterSettingsViewModel: ObservableObject {
    @Published var profile: ShelterDashboard.Profile?
    @Published var members: [ShelterMember] = []
    @Published var loading = false
    @Published var error: String?
    @Published var actionError: String?

    func load() async {
        loading = true
        error = nil
        if profile == nil, let cached: ShelterDashboard = ResponseCache.shared.object(for: SheltersAPI.CacheKey.dashboard) {
            profile = cached.shelter
        }
        if members.isEmpty, let cached: [ShelterMember] = ResponseCache.shared.list(for: SheltersAPI.CacheKey.members) {
            members = cached
        }
        do {
            async let d = SheltersAPI.getShelterDashboard()
            async let m = (try? await SheltersAPI.getShelterMembers()) ?? []
            profile = try await d.shelter
            members = await m
        } catch {
            if profile == nil { self.error = zjErrorMessage(error) }
        }
        loading = false
    }

    func updateMember(_ member: ShelterMember, _ patch: SheltersAPI.ShelterMemberPatch) async {
        guard let idx = members.firstIndex(where: { $0.id == member.id }) else { return }
        let snapshot = members[idx]
        var optimistic = snapshot
        if let role = patch.role { optimistic.role = ShelterMemberRole(rawValue: role) ?? snapshot.role }
        if let v = patch.canPostStories { optimistic.canPostStories = v }
        if let v = patch.canManageAnimals { optimistic.canManageAnimals = v }
        if let v = patch.canManageChats { optimistic.canManageChats = v }
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
            members[idx] = optimistic
        }
        do {
            let updated = try await SheltersAPI.updateShelterMember(id: member.id, patch)
            if let i = members.firstIndex(where: { $0.id == member.id }) {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { members[i] = updated }
            }
        } catch {
            if let i = members.firstIndex(where: { $0.id == member.id }) {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { members[i] = snapshot }
            }
            self.actionError = zjErrorMessage(error)
        }
    }

    func removeMember(_ member: ShelterMember) async {
        guard let idx = members.firstIndex(where: { $0.id == member.id }) else { return }
        let snapshot = members
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
            members.remove(at: idx)
        }
        do {
            try await SheltersAPI.removeShelterMember(id: member.id)
        } catch {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { members = snapshot }
            self.actionError = zjErrorMessage(error)
        }
    }
}

/// Shelter settings — profile editor, team management, account. Mirrors
/// `app/(shelter)/settings.tsx`.
struct ShelterSettingsView: View {
    @StateObject private var model = ShelterSettingsViewModel()
    @EnvironmentObject private var auth: AuthStore
    @State private var showEditor = false
    @State private var showAddMember = false
    @State private var pendingRemove: ShelterMember?

    var body: some View {
        Group {
            if let profile = model.profile {
                content(profile)
            } else if let error = model.error {
                LoadFailureView(message: error) { Task { await model.load() } }
            } else {
                ScrollView { SkeletonList(count: 5, style: .row).padding(.top, 8) }
            }
        }
        .navigationTitle(t("shelterSettings.title", "Настройки приюта"))
        .navigationBarTitleDisplayMode(.inline)
        .task { if model.profile == nil { await model.load() } }
        .sheet(isPresented: $showEditor) {
            if let profile = model.profile {
                ShelterProfileEditorView(profile: profile) {
                    showEditor = false
                    Task { await model.load() }
                }
            }
        }
        .sheet(isPresented: $showAddMember) {
            ShelterAddMemberView {
                showAddMember = false
                Task { await model.load() }
            }
        }
        .alert(t("common.error", "Ошибка"), isPresented: Binding(
            get: { model.actionError != nil },
            set: { if !$0 { model.actionError = nil } }
        )) { Button(t("common.ok", "OK"), role: .cancel) {} } message: { Text(model.actionError ?? "") }
        .confirmationDialog(t("shelterSettings.removeMemberConfirm", "Удалить участника?"), isPresented: Binding(
            get: { pendingRemove != nil }, set: { if !$0 { pendingRemove = nil } }
        ), titleVisibility: .visible) {
            Button(t("common.delete", "Удалить"), role: .destructive) {
                if let member = pendingRemove { Task { await model.removeMember(member) } }
            }
            Button(t("common.cancel", "Отмена"), role: .cancel) {}
        } message: {
            Text(t("shelterSettings.removeMemberMessage", "Участник потеряет доступ к приюту. Это действие нельзя отменить."))
        }
    }

    private func content(_ profile: ShelterDashboard.Profile) -> some View {
        List {
            Section(t("tabs.profile", "Профиль")) {
                HStack(spacing: 12) {
                    ShelterAvatar(url: profile.logoURL, name: profile.name, size: 52)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(profile.name.isEmpty ? t("volunteer.shelterFallback", "Приют") : profile.name)
                            .font(.headline)
                        Label(profile.city.isEmpty ? t("shelterSettings.cityUnset", "Город не указан") : profile.city,
                              systemImage: "mappin.and.ellipse")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Button {
                    showEditor = true
                } label: { Label(t("common.edit", "Редактировать"), systemImage: "pencil") }
            }

            Section {
                if model.members.isEmpty {
                    Text(t("shelterSettings.teamEmpty", "В команде пока только вы. Добавьте участника ниже."))
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    ForEach(model.members) { member in
                        memberRow(member)
                    }
                }
                Button {
                    showAddMember = true
                } label: { Label(t("shelterSettings.addMember", "Добавить участника"), systemImage: "person.badge.plus") }
            } header: {
                Text(t("shelterSettings.team", "Команда"))
            }

            Section(t("shelterSettings.account", "Аккаунт")) {
                if let url = URL(string: "https://t.me/zoojoy_support") {
                    Link(destination: url) { Label(t("dashboard.support", "Помощь"), systemImage: "questionmark.circle") }
                }
                Button(role: .destructive) {
                    Task { await auth.logout() }
                } label: { Label(t("profile.logout", "Выйти"), systemImage: "rectangle.portrait.and.arrow.right") }
            }
        }
        .zjScreen()
    }

    private func memberRow(_ member: ShelterMember) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                ShelterAvatar(url: member.avatarURL, name: member.name, size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(member.name).font(.subheadline.weight(.semibold))
                    Text("@\(member.username)").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                ShelterStatusPill(text: member.role.label, color: member.role == .manager ? .pink : .indigo)
            }
            Toggle(t("shelterSettings.permStories", "Истории"), isOn: Binding(
                get: { member.canPostStories },
                set: { v in Task { await model.updateMember(member, .init(canPostStories: v)) } }))
            Toggle(t("shelterSettings.permAnimals", "Питомцы"), isOn: Binding(
                get: { member.canManageAnimals },
                set: { v in Task { await model.updateMember(member, .init(canManageAnimals: v)) } }))
            Toggle(t("shelterSettings.permChats", "Чаты"), isOn: Binding(
                get: { member.canManageChats },
                set: { v in Task { await model.updateMember(member, .init(canManageChats: v)) } }))
        }
        .padding(.vertical, 4)
        .swipeActions {
            Button(role: .destructive) {
                pendingRemove = member
            } label: { Label(t("common.delete", "Удалить"), systemImage: "trash") }
        }
    }
}

// MARK: - Profile editor sheet

@MainActor
final class ShelterProfileEditorViewModel: ObservableObject {
    @Published var name: String
    @Published var description: String
    @Published var city: String
    @Published var address: String
    @Published var phone: String
    @Published var telegram: String
    @Published var instagram: String
    @Published var website: String
    @Published var logoItem: PhotosPickerItem?
    @Published var coverItem: PhotosPickerItem?
    @Published var saving = false
    @Published var error: String?

    init(profile: ShelterDashboard.Profile) {
        name = profile.name
        description = profile.description
        city = profile.city
        address = profile.address
        phone = profile.phone
        telegram = profile.telegram
        instagram = profile.instagram
        website = profile.website
    }

    func save(onDone: @escaping () -> Void) async {
        saving = true
        defer { saving = false }
        var patch = SheltersAPI.ShelterProfilePatch(
            name: name.trimmingCharacters(in: .whitespaces),
            description: description,
            city: city.trimmingCharacters(in: .whitespaces),
            address: address,
            phone: phone.trimmingCharacters(in: .whitespaces),
            telegram: telegram.trimmingCharacters(in: .whitespaces),
            instagram: instagram.trimmingCharacters(in: .whitespaces),
            website: website.trimmingCharacters(in: .whitespaces))
        if let logo = logoItem, let img = await PhotoLoader.load([logo]).first {
            patch.logo = ShelterUploadFile(field: "logo", data: img.data, filename: img.filename, mime: img.mime)
        }
        if let cover = coverItem, let img = await PhotoLoader.load([cover]).first {
            patch.cover = ShelterUploadFile(field: "cover", data: img.data, filename: img.filename, mime: img.mime)
        }
        do {
            _ = try await SheltersAPI.updateMyShelter(patch)
            onDone()
        } catch {
            self.error = zjErrorMessage(error)
        }
    }
}

struct ShelterProfileEditorView: View {
    @StateObject private var model: ShelterProfileEditorViewModel
    @Environment(\.dismiss) private var dismiss
    let onDone: () -> Void

    init(profile: ShelterDashboard.Profile, onDone: @escaping () -> Void) {
        _model = StateObject(wrappedValue: ShelterProfileEditorViewModel(profile: profile))
        self.onDone = onDone
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    PhotosPicker(selection: $model.coverItem, matching: .images) {
                        Label(model.coverItem == nil ? t("shelterSettings.cover", "Обложка") : t("shelterSettings.coverPicked", "Обложка выбрана"), systemImage: "photo")
                    }
                    PhotosPicker(selection: $model.logoItem, matching: .images) {
                        Label(model.logoItem == nil ? t("shelterSettings.logo", "Логотип") : t("shelterSettings.logoPicked", "Логотип выбран"), systemImage: "person.crop.square")
                    }
                }
                Section {
                    TextField(t("shelterSettings.shelterName", "Название приюта"), text: $model.name)
                    TextField(t("volunteer.descLabel", "Описание"), text: $model.description, axis: .vertical).lineLimit(3...6)
                    TextField(t("create.cityLabel", "Город"), text: $model.city)
                    TextField(t("shelterSettings.phone", "Телефон"), text: $model.phone).keyboardType(.phonePad)
                    TextField(t("shelterSettings.address", "Адрес"), text: $model.address)
                    TextField("Telegram", text: $model.telegram).textInputAutocapitalization(.never)
                    TextField("Instagram", text: $model.instagram).textInputAutocapitalization(.never)
                    TextField(t("shelterSettings.website", "Сайт"), text: $model.website).textInputAutocapitalization(.never)
                }
                Section {
                    Button {
                        Task { await model.save(onDone: onDone) }
                    } label: {
                        HStack {
                            if model.saving { ProgressView() }
                            Text(t("shelterSettings.saveChanges", "Сохранить изменения"))
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .disabled(model.saving)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .dismissKeyboardOnTap()
            .navigationTitle(t("profile.editProfile", "Редактировать профиль"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(t("common.cancel", "Отмена")) { dismiss() }
                }
            }
            .alert(t("shelterSettings.saveFailed", "Не удалось сохранить"), isPresented: Binding(
                get: { model.error != nil }, set: { if !$0 { model.error = nil } }
            )) {
                Button(t("common.ok", "OK"), role: .cancel) {}
            } message: { Text(model.error ?? "") }
        }
    }
}

// MARK: - Add member sheet

@MainActor
final class ShelterAddMemberViewModel: ObservableObject {
    @Published var username = ""
    @Published var role: ShelterMemberRole = .volunteer
    @Published var canPostStories = false
    @Published var canManageAnimals = false
    @Published var canManageChats = false
    @Published var busy = false
    @Published var error: String?

    func add(onDone: @escaping () -> Void) async {
        let handle = username.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "@", with: "")
        guard !handle.isEmpty else { error = t("shelterSettings.enterUsername", "Введите имя пользователя."); return }
        busy = true
        defer { busy = false }
        do {
            _ = try await SheltersAPI.addShelterMember(
                username: handle, role: role,
                flags: .init(canPostStories: canPostStories,
                             canManageAnimals: canManageAnimals,
                             canManageChats: canManageChats))
            onDone()
        } catch {
            self.error = zjErrorMessage(error)
        }
    }
}

struct ShelterAddMemberView: View {
    @StateObject private var model = ShelterAddMemberViewModel()
    @Environment(\.dismiss) private var dismiss
    let onDone: () -> Void

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(t("shelterSettings.username", "Имя пользователя"), text: $model.username)
                        .textInputAutocapitalization(.never)
                    Picker(t("shelterSettings.role", "Роль"), selection: $model.role) {
                        Text(t("shelterSettings.roleManager", "Менеджер")).tag(ShelterMemberRole.manager)
                        Text(t("home.shortVolunteer", "Волонтёр")).tag(ShelterMemberRole.volunteer)
                    }
                }
                Section(t("shelterSettings.permissions", "Права")) {
                    Toggle(t("shelterSettings.permStories", "Истории"), isOn: $model.canPostStories)
                    Toggle(t("shelterSettings.permAnimals", "Питомцы"), isOn: $model.canManageAnimals)
                    Toggle(t("shelterSettings.permChats", "Чаты"), isOn: $model.canManageChats)
                }
                Section {
                    Button {
                        Task { await model.add(onDone: onDone) }
                    } label: {
                        HStack {
                            if model.busy { ProgressView() }
                            Text(t("create.addPhoto", "Добавить"))
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .disabled(model.busy)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .dismissKeyboardOnTap()
            .navigationTitle(t("shelterSettings.newMember", "Новый участник"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(t("common.cancel", "Отмена")) { dismiss() }
                }
            }
            .alert(t("shelterSettings.addFailed", "Не удалось добавить"), isPresented: Binding(
                get: { model.error != nil }, set: { if !$0 { model.error = nil } }
            )) {
                Button(t("common.ok", "OK"), role: .cancel) {}
            } message: { Text(model.error ?? "") }
        }
    }
}
