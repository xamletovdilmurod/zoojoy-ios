import SwiftUI

@MainActor
final class BlockedUsersViewModel: ObservableObject {
    @Published var users: [BlockedUser] = []
    @Published var loading = false
    @Published var error: String?
    @Published var actionError: String?

    func load() async {
        loading = true; error = nil
        if users.isEmpty, let cached: [BlockedUser] = ResponseCache.shared.list(for: ProfileCacheKey.blocked) {
            users = cached
        }
        do { users = try await ProfileAPI.listBlockedUsers() }
        catch { if users.isEmpty { self.error = zjErrorMessage(error) } }
        loading = false
    }

    func unblock(_ id: Int) async {
        let snapshot = users
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
            users.removeAll { $0.id == id }   // optimistic: row vanishes instantly
        }
        do { try await ProfileAPI.unblockUser(id: id) }
        catch {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { users = snapshot }
            actionError = zjErrorMessage(error)
        }
    }
}

/// Blocked-users list (chat domain endpoints). Mirrors RN
/// `app/profile/blocked.tsx`.
struct BlockedUsersView: View {
    @StateObject private var model = BlockedUsersViewModel()
    @State private var pendingUnblock: BlockedUser?

    var body: some View {
        Group {
            if model.loading && model.users.isEmpty {
                ScrollView { SkeletonList(count: 5, style: .row).padding(.top, 8) }
            } else if let error = model.error, model.users.isEmpty {
                LoadFailureView(message: error) { Task { await model.load() } }
            } else if model.users.isEmpty {
                ContentUnavailableView {
                    Label(t("blockedUsers.emptyTitle", "Список пуст"), systemImage: "person.crop.circle.badge.checkmark")
                } description: {
                    Text(t("blockedUsers.emptyBody", "Здесь появятся пользователи, которых вы заблокируете в чате."))
                }
            } else {
                List {
                    ForEach(model.users) { user in
                        HStack(spacing: 12) {
                            ProfileAvatar(url: user.avatarUrl.flatMap(URL.init(string:)),
                                          initials: String(user.username.prefix(1)).uppercased(),
                                          size: 48, corner: 16, background: profileCoral.opacity(0.4))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(user.username).font(.subheadline.weight(.heavy)).lineLimit(1)
                                if let at = user.blockedAt {
                                    Text("\(t("publicProfile.blocked", "Заблокирован")): \(at.ruShort)")
                                        .font(.caption2).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            Button(t("userProfile.unblock", "Разблокировать")) { pendingUnblock = user }
                                .font(.caption.weight(.bold))
                                .buttonStyle(.borderless)
                                .foregroundStyle(profileCoral)
                        }
                        .padding(.vertical, 2)
                    }
                }
                .zjScreen()
            }
        }
        .navigationTitle(t("blockedUsers.title", "Заблокированные"))
        .navigationBarTitleDisplayMode(.inline)
        .task { await model.load() }
        .refreshable { await model.load() }
        .confirmationDialog(t("blockedUsers.unblockAskTitle", "Разблокировать?"), isPresented: .init(
            get: { pendingUnblock != nil }, set: { if !$0 { pendingUnblock = nil } }
        ), titleVisibility: .visible, presenting: pendingUnblock) { user in
            Button(t("userProfile.unblock", "Разблокировать")) { Task { await model.unblock(user.id) } }
            Button(t("common.cancel", "Отмена"), role: .cancel) {}
        } message: { user in
            Text("\(user.username) \(t("blockedUsers.unblockAskBody", "снова сможет писать вам и видеть ваши объявления."))")
        }
        .alert(t("common.error", "Ошибка"), isPresented: .init(get: { model.actionError != nil },
                                            set: { if !$0 { model.actionError = nil } })) {
            Button(t("common.ok", "OK"), role: .cancel) {}
        } message: { Text(model.actionError ?? "") }
    }
}
