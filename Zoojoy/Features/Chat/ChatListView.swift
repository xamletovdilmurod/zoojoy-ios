import SwiftUI

@MainActor
final class ChatListViewModel: ObservableObject {
    @Published var conversations: [Conversation] = []
    @Published var loading = false
    @Published var error: String?
    @Published var tab: Tab = .all

    enum Tab: String, CaseIterable, Identifiable {
        case all, privateChats, groups
        var id: String { rawValue }
        var label: String {
            switch self {
            case .all: return "Все"
            case .privateChats: return "Личные"
            case .groups: return "Группы"
            }
        }
    }

    private var pollTask: Task<Void, Never>?

    func load() async {
        if conversations.isEmpty { loading = true }
        error = nil
        do {
            conversations = try await ChatAPI.listConversations()
        } catch {
            self.error = (error as? APIError)?.errorDescription ?? error.localizedDescription
        }
        loading = false
    }

    /// 10s background refresh, matching the RN list's refetchInterval.
    func startPolling() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 10_000_000_000)
                if Task.isCancelled { break }
                await self?.load()
            }
        }
    }

    func stopPolling() {
        pollTask?.cancel()
        pollTask = nil
    }

    /// The Saved-Messages convo, if it's already in the list.
    var savedConversation: Conversation? {
        conversations.first { $0.isSavedMessages }
    }

    var filtered: [Conversation] {
        let visible = conversations.filter { !$0.isSavedMessages }
        switch tab {
        case .all: return visible
        case .privateChats: return visible.filter { !$0.isGroup }
        case .groups: return visible.filter { $0.isGroup }
        }
    }

    func count(for tab: Tab) -> Int {
        switch tab {
        case .all: return conversations.filter { !$0.isSavedMessages }.count
        case .privateChats: return conversations.filter { !$0.isSavedMessages && !$0.isGroup }.count
        case .groups: return conversations.filter { $0.isGroup }.count
        }
    }

    func togglePin(_ convo: Conversation) async {
        let newValue = !convo.isPinnedForMe
        if let i = conversations.firstIndex(where: { $0.id == convo.id }) {
            conversations[i].isPinnedForMe = newValue
        }
        do { try await ChatAPI.pinConversation(convo.id, pinned: newValue) }
        catch { await load() }
    }

    func hide(_ convo: Conversation) async {
        conversations.removeAll { $0.id == convo.id }
        do { try await ChatAPI.hideConversation(convo.id) }
        catch { await load() }
    }

    func openSavedMessages() async -> Int? {
        if let saved = savedConversation { return saved.id }
        return try? await ChatAPI.openSavedMessages().id
    }
}

struct ChatListView: View {
    @StateObject private var model = ChatListViewModel()
    @State private var path: [Int] = []
    @State private var showNewGroup = false

    var body: some View {
        NavigationStack(path: $path) {
            content
                .navigationTitle("Сообщения")
                .navigationBarTitleDisplayMode(.large)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { showNewGroup = true } label: {
                            Image(systemName: "person.2.badge.plus")
                        }
                    }
                }
                .navigationDestination(for: Int.self) { id in
                    ConversationView(conversationId: id)
                }
                .sheet(isPresented: $showNewGroup) {
                    NewGroupView { newId in
                        showNewGroup = false
                        path.append(newId)
                    }
                }
        }
        .task {
            await model.load()
            model.startPolling()
        }
        .onDisappear { model.stopPolling() }
    }

    @ViewBuilder
    private var content: some View {
        if model.loading && model.conversations.isEmpty {
            ProgressView("Загрузка…")
        } else if let error = model.error, model.conversations.isEmpty {
            ContentUnavailableView {
                Label("Не удалось загрузить", systemImage: "wifi.exclamationmark")
            } description: {
                Text(error)
            } actions: {
                Button("Повторить") { Task { await model.load() } }
            }
        } else {
            List {
                tabPicker
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))

                if model.tab == .all {
                    Button {
                        Task { if let id = await model.openSavedMessages() { path.append(id) } }
                    } label: {
                        SavedMessagesRow()
                    }
                    .buttonStyle(.plain)
                }

                ForEach(model.filtered) { convo in
                    NavigationLink(value: convo.id) {
                        ConversationRow(conversation: convo)
                    }
                    .swipeActions(edge: .trailing) {
                        Button(role: .destructive) {
                            Task { await model.hide(convo) }
                        } label: { Label("Удалить", systemImage: "trash") }
                        Button {
                            Task { await model.togglePin(convo) }
                        } label: {
                            Label(convo.isPinnedForMe ? "Открепить" : "Закрепить", systemImage: "pin")
                        }
                        .tint(.orange)
                    }
                }

                if model.conversations.filter({ !$0.isSavedMessages }).isEmpty && !model.loading {
                    Text("Пока нет переписок")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 40)
                        .listRowSeparator(.hidden)
                }
            }
            .listStyle(.plain)
            .refreshable { await model.load() }
        }
    }

    private var tabPicker: some View {
        Picker("", selection: $model.tab) {
            ForEach(ChatListViewModel.Tab.allCases) { tab in
                let n = model.count(for: tab)
                Text(n > 0 ? "\(tab.label) (\(n))" : tab.label).tag(tab)
            }
        }
        .pickerStyle(.segmented)
    }
}

// MARK: - Rows

struct ConversationRow: View {
    let conversation: Conversation

    var body: some View {
        HStack(spacing: 12) {
            ChatAvatar(url: conversation.avatarURL,
                       fallback: conversation.displayTitle,
                       isGroup: conversation.isGroup,
                       size: 50)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    if conversation.isGroup {
                        Image(systemName: "person.2.fill")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Text(conversation.displayTitle)
                        .font(.headline)
                        .lineLimit(1)
                    if conversation.isPinnedForMe {
                        Image(systemName: "pin.fill")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                    }
                }
                Text(conversation.subtitle)
                    .font(.subheadline)
                    .foregroundStyle(conversation.animal != nil ? .pink : .secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 6) {
                Text(Self.stamp(conversation.lastMessage?.createdAt ?? conversation.updatedAt))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                if conversation.unreadCount > 0 {
                    Text("\(conversation.unreadCount)")
                        .font(.caption2.bold())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .frame(minWidth: 20, minHeight: 20)
                        .background(Color.pink, in: Capsule())
                }
            }
        }
        .padding(.vertical, 4)
    }

    static func stamp(_ date: Date?) -> String {
        guard let date else { return "" }
        let cal = Calendar.current
        let f = DateFormatter()
        f.locale = Locale(identifier: "ru_RU")
        if cal.isDateInToday(date) {
            f.dateFormat = "HH:mm"
        } else if let days = cal.dateComponents([.day], from: date, to: Date()).day, days < 7 {
            f.dateFormat = "EEE"
        } else {
            f.dateFormat = "dd.MM"
        }
        return f.string(from: date)
    }
}

struct SavedMessagesRow: View {
    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                LinearGradient(colors: [Color(red: 0.36, green: 0.78, blue: 1.0),
                                        Color(red: 0.08, green: 0.5, blue: 0.89)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                Image(systemName: "bookmark.fill")
                    .foregroundStyle(.white)
            }
            .frame(width: 50, height: 50)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text("Сохранённые сообщения").font(.headline)
                Text("Заметки, ссылки, файлы — всё в одном месте")
                    .font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
        }
        .padding(.vertical, 4)
    }
}

// MARK: - Shared avatar

struct ChatAvatar: View {
    let url: URL?
    let fallback: String
    var isGroup: Bool = false
    var size: CGFloat = 44

    var body: some View {
        Group {
            if let url {
                AsyncImage(url: url) { image in
                    image.resizable().scaledToFill()
                } placeholder: { placeholder }
            } else {
                placeholder
            }
        }
        .frame(width: size, height: size)
        .clipShape(isGroup ? AnyShape(RoundedRectangle(cornerRadius: size * 0.3, style: .continuous))
                           : AnyShape(Circle()))
    }

    private var placeholder: some View {
        ZStack {
            Color(red: 1.0, green: 0.88, blue: 0.82)
            if isGroup {
                Image(systemName: "person.2.fill").foregroundStyle(Color.pink)
            } else {
                Text(String(fallback.first ?? "?").uppercased())
                    .font(.system(size: size * 0.4, weight: .black))
                    .foregroundStyle(Color.pink)
            }
        }
    }
}
