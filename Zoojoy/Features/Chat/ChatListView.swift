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

    /// Stable cache key for the conversation list. Cache-then-fresh: the
    /// cached rows paint instantly on appear, then a network fetch
    /// overwrites them.
    private let cacheKey = "chat.conversations"

    /// Local pin overlay — keyed by conversation id. The backend persists
    /// pins (`is_pinned_for_me`) and sorts them first, but this overlay
    /// keeps a toggle instant + sticky even if a refresh is mid-flight or
    /// the pin call hasn't round-tripped yet. Stored as a comma-joined id
    /// list in @AppStorage.
    @AppStorage("chat.pinnedConversationIds") private var pinnedIdsRaw: String = ""

    private var pinnedIds: Set<Int> {
        get { Set(pinnedIdsRaw.split(separator: ",").compactMap { Int($0) }) }
        set { pinnedIdsRaw = newValue.map(String.init).joined(separator: ",") }
    }

    func isPinned(_ convo: Conversation) -> Bool {
        convo.isPinnedForMe || pinnedIds.contains(convo.id)
    }

    func load() async {
        // Cache-then-fresh: paint the cached rows instantly so a cold open
        // shows real chats (no skeleton) when we've loaded before.
        if conversations.isEmpty,
           let cached: [Conversation] = ResponseCache.shared.list(for: cacheKey) {
            conversations = cached
            reconcilePins()
        }
        if conversations.isEmpty { loading = true }
        error = nil
        do {
            conversations = try await ChatAPI.listConversations(cacheKey: cacheKey)
            reconcilePins()
        } catch {
            if conversations.isEmpty {
                self.error = (error as? APIError)?.errorDescription ?? error.localizedDescription
            }
        }
        loading = false
    }

    /// Reconcile the local pin overlay with the server truth so a pin
    /// un-pinned on another device doesn't linger here forever.
    private func reconcilePins() {
        var ids = pinnedIds
        for c in conversations where c.isPinnedForMe { ids.insert(c.id) }
        pinnedIds = ids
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
        let scoped: [Conversation]
        switch tab {
        case .all: scoped = visible
        case .privateChats: scoped = visible.filter { !$0.isGroup }
        case .groups: scoped = visible.filter { $0.isGroup }
        }
        // Telegram-style: pinned float to the very top, then by recency.
        // Stable sort keyed on the (pinned, recency) pair.
        return scoped.enumerated().sorted { a, b in
            let pa = isPinned(a.element), pb = isPinned(b.element)
            if pa != pb { return pa }
            let da = a.element.lastMessage?.createdAt ?? a.element.updatedAt ?? .distantPast
            let db = b.element.lastMessage?.createdAt ?? b.element.updatedAt ?? .distantPast
            if da != db { return da > db }
            return a.offset < b.offset
        }.map(\.element)
    }

    func count(for tab: Tab) -> Int {
        switch tab {
        case .all: return conversations.filter { !$0.isSavedMessages }.count
        case .privateChats: return conversations.filter { !$0.isSavedMessages && !$0.isGroup }.count
        case .groups: return conversations.filter { $0.isGroup }.count
        }
    }

    func togglePin(_ convo: Conversation) async {
        let newValue = !isPinned(convo)
        // Optimistic: flip both the model flag and the local overlay so
        // the row jumps to/from the top immediately.
        if let i = conversations.firstIndex(where: { $0.id == convo.id }) {
            conversations[i].isPinnedForMe = newValue
        }
        var ids = pinnedIds
        if newValue { ids.insert(convo.id) } else { ids.remove(convo.id) }
        pinnedIds = ids
        do { try await ChatAPI.pinConversation(convo.id, pinned: newValue) }
        catch { await load() }
    }

    func hide(_ convo: Conversation) async {
        conversations.removeAll { $0.id == convo.id }
        var ids = pinnedIds; ids.remove(convo.id); pinnedIds = ids
        do { try await ChatAPI.hideConversation(convo.id) }
        catch { await load() }
    }

    /// Mute / unmute the peer (1:1 only — the backend has no group mute).
    /// Optimistically flips the local flag; reverts on failure.
    func toggleMute(_ convo: Conversation) async {
        guard !convo.isGroup, let username = convo.otherUser?.username, !username.isEmpty else { return }
        let optimistic = !(convo.otherUser?.isMutedByMe ?? false)
        if let i = conversations.firstIndex(where: { $0.id == convo.id }) {
            conversations[i].otherUser?.isMutedByMe = optimistic
        }
        do {
            let muted = try await ChatAPI.toggleMute(username: username)
            if let i = conversations.firstIndex(where: { $0.id == convo.id }) {
                conversations[i].otherUser?.isMutedByMe = muted
            }
        } catch { await load() }
    }

    func canMute(_ convo: Conversation) -> Bool {
        !convo.isGroup && (convo.otherUser?.username?.isEmpty == false)
    }

    func isMuted(_ convo: Conversation) -> Bool {
        convo.otherUser?.isMutedByMe ?? false
    }

    func openSavedMessages() async -> Int? {
        if let saved = savedConversation { return saved.id }
        return try? await ChatAPI.openSavedMessages().id
    }
}

/// A pushed conversation route. Carries either a seed `Conversation` (when
/// opened from a row — so the header paints instantly) or a bare id (Saved
/// Messages / a freshly-created group, where we only hold the id). Hashable
/// by id so it drives a `NavigationStack` path.
enum ChatRoute: Hashable {
    case conversation(Conversation)
    case conversationId(Int)

    var id: Int {
        switch self {
        case let .conversation(c): return c.id
        case let .conversationId(i): return i
        }
    }

    static func == (lhs: ChatRoute, rhs: ChatRoute) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

struct ChatListView: View {
    @StateObject private var model = ChatListViewModel()
    @EnvironmentObject private var auth: AuthStore
    @EnvironmentObject private var realtime: RealtimeStore
    @State private var showNewGroup = false

    /// Telegram-exact navigation: the conversation is PUSHED onto this path
    /// so it slides in from the RIGHT (free interactive edge-swipe back).
    /// The list root asserts the tab bar VISIBLE and the pushed
    /// ConversationView asserts it HIDDEN; tab-bar visibility resolves to the
    /// top-most pushed view of this stack, so the list keeps the bar while it
    /// is on top and the detail hides it once pushed. On pop or a cancelled
    /// edge-swipe the stack returns to the root's explicit visible value, so
    /// the bar restores deterministically instead of stranding mid-transition.
    @State private var path: [ChatRoute] = []

    /// The signed-in user's id — used to render a read-receipt mark on a
    /// row whose last message is mine (matching the RN list).
    private var meId: Int? {
        if case let .signedIn(user) = auth.phase { return user.id }
        return nil
    }

    var body: some View {
        NavigationStack(path: $path) {
            content
                .navigationTitle(t("chatList.title", "Сообщения"))
                .navigationBarTitleDisplayMode(.large)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { showNewGroup = true } label: {
                            Image(systemName: "person.2.badge.plus")
                        }
                    }
                }
                // Explicit VISIBLE baseline for the chat stack: the pushed
                // ConversationView asserts .hidden, so tab-bar visibility
                // resolves to this root while the list is on top and to the
                // detail once pushed. On pop / cancelled edge-swipe it returns
                // to this authoritative .visible instead of stranding the
                // floating bar mid-transition or bleeding the hide onto the
                // list during the push.
                .toolbar(.visible, for: .tabBar)
                .navigationDestination(for: ChatRoute.self) { route in
                    switch route {
                    case let .conversation(convo):
                        ConversationView(conversationId: convo.id, seed: convo)
                    case let .conversationId(id):
                        ConversationView(conversationId: id)
                    }
                }
                // The list root asserts .toolbar(.visible, for:.tabBar) above;
                // the pushed ConversationView asserts .hidden. Never assert
                // .hidden at the root — that hides the bar for the list itself,
                // the previously-reverted regression.
                .sheet(isPresented: $showNewGroup) {
                    NewGroupView { newId in
                        showNewGroup = false
                        path.append(.conversationId(newId))
                    }
                }
        }
        .task {
            await model.load()
            model.startPolling()
        }
        // Live: any conversation that gets a new message refreshes the list
        // (bump + unread) instantly over the user socket — no waiting on poll.
        .onChange(of: realtime.conversationTick) { _, _ in Task { await model.load() } }
        .onDisappear { model.stopPolling() }
    }

    @ViewBuilder
    private var content: some View {
        Group {
        if model.loading && model.conversations.isEmpty {
            ScrollView {
                tabPicker
                    .padding(.horizontal, 16)
                    .padding(.vertical, 4)
                SkeletonList(count: 9, style: .row)
            }
            .scrollDisabled(true)
        } else if let error = model.error, model.conversations.isEmpty {
            ContentUnavailableView {
                Label(t("chat.failedLoad", "Не удалось загрузить"), systemImage: "wifi.exclamationmark")
            } description: {
                Text(error)
            } actions: {
                Button(t("chat.list.retry", "Повторить")) { Task { await model.load() } }
            }
        } else {
            List {
                tabPicker
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
                    .zjRow()

                if model.tab == .all {
                    Button {
                        Task { if let id = await model.openSavedMessages() { path.append(.conversationId(id)) } }
                    } label: {
                        SavedMessagesRow()
                    }
                    .buttonStyle(.plain)
                    .zjRow()
                }

                ForEach(model.filtered) { convo in
                    Button {
                        path.append(.conversation(convo))
                    } label: {
                        ConversationRow(conversation: convo,
                                        pinned: model.isPinned(convo),
                                        muted: model.isMuted(convo),
                                        meId: meId)
                    }
                    .buttonStyle(.plain)
                    .swipeActions(edge: .leading, allowsFullSwipe: true) {
                        Button {
                            Task { await model.togglePin(convo) }
                        } label: {
                            Label(model.isPinned(convo) ? t("chatDetail.unpin", "Открепить") : t("chatDetail.pin", "Закрепить"),
                                  systemImage: model.isPinned(convo) ? "pin.slash" : "pin")
                        }
                        .tint(.orange)
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                        Button(role: .destructive) {
                            Task { await model.hide(convo) }
                        } label: { Label(t("common.delete", "Удалить"), systemImage: "trash") }
                        if model.canMute(convo) {
                            Button {
                                Task { await model.toggleMute(convo) }
                            } label: {
                                Label(model.isMuted(convo) ? t("chat.list.unmute", "Включить") : t("chat.list.mute", "Без звука"),
                                      systemImage: model.isMuted(convo) ? "bell" : "bell.slash")
                            }
                            .tint(.indigo)
                        }
                    }
                    .zjRow()
                }

                if model.filtered.isEmpty && !model.loading {
                    VStack(spacing: 6) {
                        Image(systemName: "bubble.left.and.bubble.right")
                            .font(.system(size: 34))
                            .foregroundStyle(.tertiary)
                        Text(t("chat.list.empty", "Нет чатов"))
                            .font(.headline)
                            .foregroundStyle(.secondary)
                        Text(t("chat.list.emptyDesc", "Здесь появятся ваши переписки"))
                            .font(.subheadline)
                            .foregroundStyle(.tertiary)
                    }
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 40)
                    .listRowSeparator(.hidden)
                    .zjRow()
                }
            }
            .listStyle(.plain)
            .refreshable { await model.load() }
        }
        }
        .zjScreen()
    }

    /// Animate the tab change through a proxy binding so the segment swap
    /// drives both the picker thumb AND the dependent filtered-row swap in
    /// the same `List` (insert/remove transition), not just the control.
    private var tabSelection: Binding<ChatListViewModel.Tab> {
        Binding(
            get: { model.tab },
            set: { newTab in
                withAnimation(.easeInOut(duration: 0.25)) { model.tab = newTab }
            }
        )
    }

    /// Localized segment label. Lives on the @MainActor View (not on
    /// `ChatListViewModel.Tab`, which is a plain non-isolated enum where
    /// `t(...)` can't be called); the enum's own `label` keeps the raw
    /// Russian as a fallback.
    private func tabLabel(_ tab: ChatListViewModel.Tab) -> String {
        switch tab {
        case .all: return t("catalog.all", "Все")
        case .privateChats: return t("chatList.tabPrivate", "Личные")
        case .groups: return t("chatList.tabGroups", "Группы")
        }
    }

    private var tabPicker: some View {
        Picker("", selection: tabSelection) {
            ForEach(ChatListViewModel.Tab.allCases) { tab in
                let n = model.count(for: tab)
                let label = tabLabel(tab)
                Text(n > 0 ? "\(label) (\(n))" : label).tag(tab)
            }
        }
        .pickerStyle(.segmented)
    }
}

// MARK: - Rows

struct ConversationRow: View {
    let conversation: Conversation
    var pinned: Bool = false
    var muted: Bool = false
    var meId: Int? = nil

    /// True when the row's last message was sent by me — drives the
    /// read-receipt mark (matching the RN chat list).
    private var lastIsMine: Bool {
        guard let sid = conversation.lastMessage?.sender?.id, let meId else { return false }
        return sid == meId
    }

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
                    if muted {
                        Image(systemName: "bell.slash.fill")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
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
                        .background(muted ? Color.secondary : Color.pink, in: Capsule())
                } else if lastIsMine, conversation.lastMessage?.isDeleted != true {
                    Image(systemName: conversation.lastMessage?.isRead == true ? "checkmark.circle.fill" : "checkmark")
                        .font(.caption2)
                        .foregroundStyle(conversation.lastMessage?.isRead == true ? Color.blue : .secondary)
                } else if pinned {
                    Image(systemName: "pin.fill")
                        .font(.caption2)
                        .foregroundStyle(.orange)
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
                Text(t("chatList.savedTitle", "Сохранённые сообщения")).font(.headline)
                Text(t("chatList.savedSub", "Заметки, ссылки, файлы — всё в одном месте"))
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
    /// Self-chat ("Сохранённые сообщения"): render the gradient bookmark
    /// glyph (same as the chat-list `SavedMessagesRow`) instead of initials,
    /// so the conversation header carries the bookmark icon Telegram shows.
    var isSavedMessages: Bool = false
    var size: CGFloat = 44

    var body: some View {
        Group {
            if isSavedMessages {
                savedBookmark
            } else if let url {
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

    private var savedBookmark: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.36, green: 0.78, blue: 1.0),
                                    Color(red: 0.08, green: 0.5, blue: 0.89)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            Image(systemName: "bookmark.fill")
                .font(.system(size: size * 0.42, weight: .semibold))
                .foregroundStyle(.white)
        }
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
