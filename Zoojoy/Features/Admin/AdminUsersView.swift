import SwiftUI

@MainActor
final class AdminUsersViewModel: ObservableObject {
    @Published var users: [AdminUser] = []
    @Published var loading = false
    @Published var error: String?
    @Published var query = ""
    @Published var onlyBanned = false
    @Published var busy = false

    /// True once we've matched the signed-in user's own row and seen the
    /// superuser flag — gates the role controls. The Animals-domain
    /// `User` has no `isSuperuser`, so we read it off the admin row.
    let meId: Int
    @Published var meIsSuperuser = false

    init(meId: Int) { self.meId = meId }

    /// Cache only the default unfiltered/unsearched list — search results
    /// and the banned-only view are transient and shouldn't paint stale.
    private var cacheKey: String? {
        (query.isEmpty && !onlyBanned) ? "admin.users.all" : nil
    }

    func load() async {
        loading = true; error = nil
        if users.isEmpty, let key = cacheKey, let cached: [AdminUser] = ResponseCache.shared.list(for: key) {
            users = cached
            if let me = users.first(where: { $0.id == meId }) { meIsSuperuser = me.isSuperuser }
        }
        do {
            users = try await AdminAPI.listUsers(q: query, onlyBanned: onlyBanned, cacheKey: cacheKey ?? "admin.users.scratch")
            if let me = users.first(where: { $0.id == meId }) { meIsSuperuser = me.isSuperuser }
        } catch { if users.isEmpty { self.error = zjErrorMessage(error) } }
        loading = false
    }

    func ban(_ user: AdminUser, hours: Int) async {
        await run { try await AdminAPI.banUser(user.id, hours: hours) }
    }
    func unban(_ user: AdminUser) async {
        await run { try await AdminAPI.unbanUser(user.id) }
    }
    func setRole(_ user: AdminUser, role: AdminRole) async {
        await run { try await AdminAPI.setRole(user.id, role: role) }
    }

    private func run(_ op: () async throws -> Void) async {
        busy = true; defer { busy = false }
        do { try await op(); await load() }
        catch { self.error = zjErrorMessage(error) }
    }
}

struct AdminUsersView: View {
    @StateObject private var model: AdminUsersViewModel
    @State private var selected: AdminUser?

    init(meId: Int) {
        _model = StateObject(wrappedValue: AdminUsersViewModel(meId: meId))
    }

    var body: some View {
        VStack(spacing: 0) {
            Toggle(t("admin.users.onlyBanned", "Только забаненные"), isOn: $model.onlyBanned)
                .padding(.horizontal).padding(.vertical, 8)
                .onChange(of: model.onlyBanned) {
                    model.users = []
                    Task { await model.load() }
                }

            Group {
                if model.loading && model.users.isEmpty {
                    ScrollView { SkeletonList(count: 8, style: .row).padding(.top, 8) }
                } else if let error = model.error, model.users.isEmpty {
                    LoadFailureView(message: error) { Task { await model.load() } }
                } else if model.users.isEmpty {
                    AdmEmpty(title: t("admin.users.emptyTitle", "Никого не найдено"), systemImage: "person.slash")
                } else {
                    List(model.users) { user in
                        Button { selected = user } label: { UserRow(user: user) }
                            .buttonStyle(.plain)
                            .zjRow()
                    }
                    .listStyle(.plain)
                    .refreshable { await model.load() }
                }
            }
            .zjScreen()
        }
        .navigationTitle(t("admin.users.title", "Пользователи"))
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $model.query, prompt: t("admin.users.searchPrompt", "Имя, email, юзернейм…"))
        .onSubmit(of: .search) {
            model.users = []
            Task { await model.load() }
        }
        .task { if model.users.isEmpty { await model.load() } }
        .sheet(item: $selected) { user in
            UserDetailSheet(user: user, model: model) { selected = nil }
        }
    }
}

@MainActor
private func roleBadge(_ u: AdminUser) -> (String, Color) {
    if u.isSuperuser { return (t("admin.users.roleAdmin", "Админ"), .red) }
    if u.isStaff { return (t("admin.users.roleModerator", "Модератор"), .orange) }
    return (t("chatDetail.composerUserFallback", "Пользователь"), .gray)
}

private struct UserRow: View {
    let user: AdminUser
    var body: some View {
        HStack(spacing: 12) {
            AdmAvatar(url: user.avatarURL, initial: user.initial, size: 44)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(user.displayName).font(.subheadline.bold()).lineLimit(1)
                    if user.isBanned { AdmStatusPill(text: t("admin.users.banPill", "БАН"), color: .red) }
                }
                Text(user.email).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            let badge = roleBadge(user)
            AdmStatusPill(text: badge.0, color: badge.1)
        }
        .padding(.vertical, 4)
    }
}

private struct UserDetailSheet: View {
    let user: AdminUser
    @ObservedObject var model: AdminUsersViewModel
    let onDone: () -> Void

    @State private var pendingBan: (hours: Int, label: String)?

    private var banningSelf: Bool { user.id == model.meId }
    private var targetIsAdmin: Bool { user.isSuperuser }
    private var targetIsMod: Bool { user.isStaff && !user.isSuperuser }
    private var cannotBan: Bool {
        banningSelf || targetIsAdmin || (targetIsMod && !model.meIsSuperuser)
    }
    @MainActor private var cannotBanReason: String {
        if banningSelf { return t("admin.users.cannotBanSelf", "Нельзя заблокировать самого себя") }
        if targetIsAdmin { return t("admin.users.cannotBanAdmin", "Администратора нельзя заблокировать") }
        return t("admin.users.cannotBanModerator", "Модератора может заблокировать только администратор")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(spacing: 8) {
                        AdmAvatar(url: user.avatarURL, initial: user.initial, size: 80)
                        Text(user.displayName).font(.title3.bold())
                        Text("@\(user.username)").font(.subheadline).foregroundStyle(.secondary)
                        Text(user.email).font(.caption).foregroundStyle(.secondary)
                        if let city = user.city, !city.isEmpty {
                            Text("📍 \(city)").font(.caption).foregroundStyle(.tertiary)
                        }
                        if user.isBanned, let until = user.bannedUntil {
                            AdmStatusPill(text: t("admin.users.bannedUntil", "Заблокирован до") + " \(until.ruDateTime)", color: .red)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                }

                if user.isBanned {
                    Section {
                        Button {
                            Task { await model.unban(user); onDone() }
                        } label: {
                            Label(t("admin.users.unban", "Разблокировать"), systemImage: "lock.open.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .tint(.green)
                    }
                } else if cannotBan {
                    Section {
                        Label(cannotBanReason, systemImage: "lock.fill")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                } else {
                    Section(t("admin.users.banSection", "Забанить")) {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 90))], spacing: 8) {
                            ForEach(AdmBan.options, id: \.hours) { opt in
                                Button(role: .destructive) { pendingBan = opt } label: {
                                    Text(opt.label).font(.caption.bold()).frame(maxWidth: .infinity)
                                }
                                .buttonStyle(.bordered).tint(.red)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }

                if model.meIsSuperuser && user.id != model.meId {
                    Section(t("admin.users.roleSection", "Роль")) {
                        ForEach(AdminRole.allCases, id: \.self) { role in
                            Button {
                                Task { await model.setRole(user, role: role); onDone() }
                            } label: {
                                HStack {
                                    Text(role.short)
                                    Spacer()
                                    if isActiveRole(role) { Image(systemName: "checkmark") }
                                }
                            }
                            .disabled(isActiveRole(role))
                        }
                    }
                }

                if let joined = user.dateJoined {
                    Section { Text(t("admin.users.joinedLabel", "Регистрация:") + " \(joined.ruDate)").font(.caption).foregroundStyle(.tertiary) }
                }
            }
            .disabled(model.busy)
            .navigationTitle(user.displayName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(t("common.close", "Закрыть")) { onDone() } }
            }
            .confirmationDialog(
                t("admin.users.confirmBanTitle", "Заблокировать") + " \(user.displayName)?",
                isPresented: Binding(get: { pendingBan != nil }, set: { if !$0 { pendingBan = nil } }),
                titleVisibility: .visible
            ) {
                if let ban = pendingBan {
                    Button(t("admin.users.banSection", "Забанить") + " (\(ban.label))", role: .destructive) {
                        Task { await model.ban(user, hours: ban.hours); onDone() }
                    }
                }
                Button(t("common.cancel", "Отмена"), role: .cancel) { pendingBan = nil }
            }
        }
    }

    private func isActiveRole(_ role: AdminRole) -> Bool {
        switch role {
        case .admin: return user.isSuperuser
        case .moderator: return user.isStaff && !user.isSuperuser
        case .user: return !user.isStaff
        }
    }
}
