import SwiftUI

@MainActor
final class ShelterMessagesViewModel: ObservableObject {
    @Published var conversations: [ShelterConversation] = []
    @Published var loading = false
    @Published var error: String?
    @Published var query = ""
    @Published var filter: Filter = .all

    enum Filter: String, CaseIterable, Identifiable {
        case all, new, adoption, support, archive
        var id: String { rawValue }
        var label: String {
            switch self {
            case .all: return "Все"
            case .new: return "Новые"
            case .adoption: return "Усыновление"
            case .support: return "Поддержка"
            case .archive: return "Архив"
            }
        }
        func matches(_ c: ShelterConversation) -> Bool {
            switch self {
            case .all: return true
            case .new: return c.unreadCount > 0
            case .adoption: return c.animal != nil
            case .support: return c.animal == nil
            case .archive:
                let age = Date().timeIntervalSince(c.stamp ?? .distantPast)
                return c.unreadCount == 0 && age > 30 * 24 * 3600
            }
        }
    }

    var filtered: [ShelterConversation] {
        let needle = query.trimmingCharacters(in: .whitespaces).lowercased()
        return conversations
            .filter(filter.matches)
            .filter { c in
                guard !needle.isEmpty else { return true }
                let hay = "\(c.name) \(c.lastMessage?.text ?? "") \(c.animal?.title ?? "")".lowercased()
                return hay.contains(needle)
            }
            .sorted { ($0.stamp ?? .distantPast) > ($1.stamp ?? .distantPast) }
    }

    func count(_ f: Filter) -> Int { conversations.filter(f.matches).count }

    func load() async {
        loading = true
        error = nil
        if conversations.isEmpty, let cached: [ShelterConversation] = ResponseCache.shared.list(for: SheltersAPI.CacheKey.inbox) {
            conversations = cached
        }
        do {
            conversations = try await SheltersAPI.getShelterInbox()
        } catch {
            if conversations.isEmpty { self.error = zjErrorMessage(error) }
        }
        loading = false
    }
}

/// Shelter staff inbox. Mirrors `app/(shelter)/messages.tsx`. Conversation
/// rows open the real chat thread, seeded so the header paints instantly.
struct ShelterMessagesView: View {
    @StateObject private var model = ShelterMessagesViewModel()

    var body: some View {
        Group {
            if model.loading && model.conversations.isEmpty {
                ScrollView { SkeletonList(count: 8, style: .row).padding(.top, 8) }
            } else if let error = model.error, model.conversations.isEmpty {
                LoadFailureView(message: error) { Task { await model.load() } }
            } else {
                listContent
            }
        }
        .zjScreen()
        .navigationTitle(t("chatList.title", "Сообщения"))
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $model.query, prompt: t("shelters.messages.searchPrompt", "Поиск по имени или сообщению"))
        .task { if model.conversations.isEmpty { await model.load() } }
    }

    private var listContent: some View {
        List {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(ShelterMessagesViewModel.Filter.allCases) { f in
                        Button {
                            model.filter = f
                        } label: {
                            Text("\(filterLabel(f)) · \(model.count(f))")
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 12).padding(.vertical, 6)
                                .background(model.filter == f ? Color.accentColor : Color.zjElevated,
                                            in: Capsule())
                                .foregroundStyle(model.filter == f ? .white : .primary)
                        }
                    }
                }
            }
            .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
            .listRowSeparator(.hidden)
            .zjRow()

            if model.filtered.isEmpty {
                ContentUnavailableView(
                    model.conversations.isEmpty ? t("shelters.messages.emptyTitle", "Пока никто не написал") : t("catalog.nothingFound", "Ничего не найдено"),
                    systemImage: "message",
                    description: Text(model.conversations.isEmpty
                        ? t("shelters.messages.emptyDesc", "Когда усыновитель напишет, чат появится здесь.")
                        : t("shelters.messages.noMatchDesc", "Попробуйте другой фильтр или очистите поиск.")))
                .listRowSeparator(.hidden)
                .zjRow()
            } else {
                ForEach(model.filtered) { convo in
                    NavigationLink {
                        ConversationView(conversationId: convo.id, seed: seed(for: convo))
                    } label: {
                        ShelterConversationRow(convo: convo)
                    }
                    .buttonStyle(.plain)
                    .zjRow()
                }
            }
        }
        .listStyle(.plain)
        .refreshable { await model.load() }
    }

    private func filterLabel(_ f: ShelterMessagesViewModel.Filter) -> String {
        switch f {
        case .all: return t("catalog.all", "Все")
        case .new: return t("shelters.messages.filterNew", "Новые")
        case .adoption: return t("catalog.adoption", "Усыновление")
        case .support: return t("profile.supportLabel", "Поддержка")
        case .archive: return t("catalog.archive", "Архив")
        }
    }

    /// Map an inbox row into a `Conversation` seed so the pushed
    /// `ConversationView` header (name + avatar) paints instantly,
    /// matching the chat-list / profile open paths.
    private func seed(for convo: ShelterConversation) -> Conversation {
        var seed = Conversation(id: convo.id)
        seed.isGroup = convo.isGroup
        seed.title = convo.title
        seed.avatarUrl = convo.avatarUrl
        seed.unreadCount = convo.unreadCount
        seed.updatedAt = convo.updatedAt
        if let other = convo.otherUser {
            seed.otherUser = ChatUser(
                id: other.id,
                username: other.username,
                displayName: other.displayName,
                avatarUrl: other.avatarUrl)
        }
        return seed
    }
}
