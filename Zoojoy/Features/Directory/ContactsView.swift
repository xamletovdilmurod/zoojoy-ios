import SwiftUI

@MainActor
final class ContactsViewModel: ObservableObject {
    @Published var contacts: [SavedContact] = []
    @Published var loading = false
    @Published var error: String?
    @Published var query = ""

    @Published var openedConversationId: Int?
    @Published var actionError: String?

    private let cacheKey = "contacts.saved"

    var filtered: [SavedContact] {
        let needle = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !needle.isEmpty else { return contacts }
        return contacts.filter {
            let hay = "\($0.nickname ?? "") \($0.user.displayName ?? "") \($0.user.username ?? "")".lowercased()
            return hay.contains(needle)
        }
    }

    func load() async {
        loading = true
        error = nil
        if contacts.isEmpty, let cached: [SavedContact] = ResponseCache.shared.list(for: cacheKey) {
            contacts = cached
        }
        do {
            let fresh = try await ChatAPI.listSavedContacts()
            contacts = fresh
            if let bytes = try? Self.cacheEncoder.encode(fresh) {
                ResponseCache.shared.store(bytes, for: cacheKey)
            }
        } catch {
            if contacts.isEmpty { self.error = zjErrorMessage(error) }
        }
        loading = false
    }

    func openChat(with contact: SavedContact) async {
        guard let username = contact.user.username, !username.isEmpty else { return }
        let snapshot = openedConversationId
        actionError = nil
        do {
            let convo = try await ChatAPI.startDirect(username: username)
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                openedConversationId = convo.id
            }
        } catch {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                openedConversationId = snapshot
            }
            actionError = zjErrorMessage(error)
        }
    }

    func remove(_ contact: SavedContact) async {
        guard let username = contact.user.username, !username.isEmpty else { return }
        let snapshot = contacts
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
            contacts.removeAll { $0.id == contact.id }
        }
        do {
            _ = try await UsersAPI.unsaveContact(username: username)
        } catch {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                contacts = snapshot
            }
            actionError = zjErrorMessage(error)
        }
    }

    static let cacheEncoder: JSONEncoder = {
        let e = JSONEncoder()
        e.keyEncodingStrategy = .convertToSnakeCase
        e.dateEncodingStrategy = .iso8601
        return e
    }()
}

/// Contacts — the user's saved contacts ("Добавлены в контакты").
/// Reads `users/me/saved-contacts/`, opens a 1:1 chat via
/// `chat/conversations/start-direct/`, and removes via `unsaveContact`.
/// Public entry point for the Contacts screen.
struct ContactsView: View {
    @EnvironmentObject private var auth: AuthStore
    @Environment(\.router) private var router
    @StateObject private var model = ContactsViewModel()
    @State private var helpURL: URL?
    @State private var showUserSearch = false

    private var me: User? {
        if case let .signedIn(user) = auth.phase, user.id > 0 { return user }
        return nil
    }

    var body: some View {
        VStack(spacing: 0) {
            searchAndAdd
            content
        }
        .zjScreen()
        .navigationTitle(t("contacts.title", "Контакты"))
        .navigationBarTitleDisplayMode(.large)
        .dismissKeyboardOnTap()
        .inAppBrowser(url: $helpURL)
        .sheet(isPresented: $showUserSearch, onDismiss: {
            Task { await model.load() }
        }) {
            UserSearchView()
                .environment(\.router, nil)
        }
        // With the UIKit router (More tab), push the chat onto the OUTER nav so
        // it floats over the bottom menu; otherwise fall back to SwiftUI nav.
        .navigationDestination(item: Binding(
            get: { router == nil ? model.openedConversationId : nil },
            set: { model.openedConversationId = $0 }
        )) { conversationId in
            ConversationView(conversationId: conversationId)
        }
        .onChange(of: model.openedConversationId) { _, id in
            if let id, let router {
                model.openedConversationId = nil
                router.push(ConversationView(conversationId: id))
            }
        }
        .alert(t("publicProfile.failedTitle", "Не удалось"), isPresented: Binding(
            get: { model.actionError != nil },
            set: { if !$0 { model.actionError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.actionError ?? "")
        }
        .task { if me != nil, model.contacts.isEmpty { await model.load() } }
        .sectionNavStack()
    }

    private var searchAndAdd: some View {
        VStack(spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").font(.system(size: 15)).foregroundStyle(Color.dirWarm)
                TextField(t("contacts.searchPlaceholder", "Поиск по имени или @username"), text: $model.query)
                    .font(.system(size: 14))
                    .autocorrectionDisabled()
                if !model.query.isEmpty {
                    Button { model.query = "" } label: {
                        Image(systemName: "xmark").font(.system(size: 13)).foregroundStyle(Color.dirWarm)
                    }
                }
            }
            .padding(.horizontal, 12).frame(height: 44)
            .background(Color.zjGroupedElevated, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Color.dirCoral.opacity(0.12), lineWidth: 1))

            Button {
                showUserSearch = true
            } label: {
                HStack(spacing: 12) {
                    ZStack {
                        Circle().fill(Color.white.opacity(0.22))
                        Image(systemName: "person.badge.plus").font(.system(size: 14)).foregroundStyle(.white)
                    }
                    .frame(width: 28, height: 28)
                    Text(t("contacts.addContact", "Добавить контакт")).font(.system(size: 14, weight: .heavy)).foregroundStyle(.white)
                    Spacer()
                }
                .padding(.horizontal, 16).padding(.vertical, 12)
                .background(Color.dirCoral, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 8)
    }

    @ViewBuilder private var content: some View {
        if me == nil {
            signedOutState
        } else if model.contacts.isEmpty && model.loading {
            ScrollView { SkeletonList(count: 8, style: .row).padding(.top, 8) }
                .scrollDismissesKeyboard(.interactively)
        } else if let error = model.error, model.contacts.isEmpty {
            LoadFailureView(message: error) { Task { await model.load() } }
        } else if model.filtered.isEmpty {
            emptyState
        } else {
            List {
                ForEach(model.filtered) { contact in
                    Button {
                        Task { await model.openChat(with: contact) }
                    } label: {
                        ContactRow(contact: contact)
                    }
                    .buttonStyle(.plain)
                    .swipeActions(edge: .trailing) {
                        Button(role: .destructive) {
                            Task { await model.remove(contact) }
                        } label: {
                            Label(t("common.delete", "Удалить"), systemImage: "trash")
                        }
                    }
                    .zjRow()
                }
            }
            .listStyle(.plain)
            .scrollDismissesKeyboard(.interactively)
            .refreshable { await model.load() }
        }
    }

    private var signedOutState: some View {
        VStack(spacing: 14) {
            Spacer()
            DirEmptyState(
                icon: "person.2",
                title: t("contacts.signedOutTitle", "Войдите в аккаунт"),
                subtitle: t("contacts.savePeopleSubtitle", "Сохраняйте людей, чтобы быстрее писать и приглашать в группы / каналы.")
            )
            communityLink
            Spacer()
        }
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Spacer()
            DirEmptyState(
                icon: "person.2",
                title: model.query.isEmpty ? t("contacts.emptyTitle", "Здесь пока пусто") : t("catalog.nothingFound", "Ничего не найдено"),
                subtitle: model.query.isEmpty
                    ? t("contacts.savePeopleSubtitle", "Сохраняйте людей, чтобы быстрее писать и приглашать в группы / каналы.")
                    : t("contacts.tryAnotherQuery", "Попробуйте другой запрос.")
            )
            communityLink
            Spacer()
        }
    }

    private var communityLink: some View {
        Button {
            helpURL = URL(string: "https://www.zoojoy.uz/directory/")
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "globe").font(.system(size: 13))
                Text(t("contacts.findPeopleAndOrgs", "Найти людей и организации")).font(.system(size: 13, weight: .heavy))
            }
            .foregroundStyle(Color.dirCoral)
            .padding(.horizontal, 14).padding(.vertical, 9)
            .background(Color.dirCoral.opacity(0.10), in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

private struct ContactRow: View {
    let contact: SavedContact

    var body: some View {
        HStack(spacing: 12) {
            ChatAvatar(url: contact.user.avatarURL,
                       fallback: contact.nickname ?? contact.user.name, size: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(contact.nickname ?? contact.user.name)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                if let username = contact.user.username, !username.isEmpty {
                    Text("@\(username)")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "message.fill")
                .font(.system(size: 14))
                .foregroundStyle(Color.dirCoral)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }
}
