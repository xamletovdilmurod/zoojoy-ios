import SwiftUI

@MainActor
final class UserSearchViewModel: ObservableObject {
    @Published var query = ""
    @Published var people: [PublicProfile] = []
    @Published var fetching = false
    @Published var error: String?

    /// Channels + groups are loaded once (server-side has no text filter
    /// for them) and filtered client-side — mirrors the RN screen.
    @Published var channels: [Channel] = []
    @Published var channelsLoading = false
    @Published var channelsError: String?
    @Published var groups: [Conversation] = []
    @Published var groupsLoading = false
    @Published var groupsError: String?

    private var task: Task<Void, Never>?
    private var channelsLoaded = false
    private var groupsLoaded = false

    /// Cache only the default (empty-query) verified-users list — that's
    /// the screen's resting state, so it should paint instantly. Live
    /// query results are transient and not worth persisting.
    private let verifiedCacheKey = "users.search.verified"

    /// Filtered views applied over the loaded lists (RN `filteredChannels`
    /// / `filteredGroups`). Empty needle returns everything.
    func filteredChannels(_ needle: String) -> [Channel] {
        guard !needle.isEmpty else { return channels }
        let n = needle.lowercased()
        return channels.filter { "\($0.title) \($0.description)".lowercased().contains(n) }
    }

    func filteredGroups(_ needle: String) -> [Conversation] {
        let base = groups.filter { $0.isGroup && !$0.isSavedMessages }
        guard !needle.isEmpty else { return base }
        let n = needle.lowercased()
        return base.filter { ($0.title ?? "").lowercased().contains(n) }
    }

    // MARK: People (debounced server search)

    /// Re-run the people search whenever the query changes. Empty query
    /// still queries — the backend returns verified users (RN behaviour).
    func queryChanged() {
        task?.cancel()
        let q = query.trimmingCharacters(in: .whitespaces)
        task = Task {
            try? await Task.sleep(nanoseconds: 300_000_000)
            if Task.isCancelled { return }
            await run(q)
        }
    }

    func loadInitial() async {
        guard people.isEmpty else { return }
        // Cache-then-fresh for the default verified list.
        if let cached: [PublicProfile] = ResponseCache.shared.list(for: verifiedCacheKey) {
            people = cached
        }
        await run("")
    }

    private func run(_ q: String) async {
        fetching = true
        error = nil
        do {
            // Persist only the resting (empty-query) list to the cache.
            let r: [PublicProfile] = q.isEmpty
                ? try await UsersAPI.searchUsersCached(q: "", cacheKey: verifiedCacheKey)
                : try await UsersAPI.searchUsers(q: q)
            if !Task.isCancelled { people = r }
        } catch {
            if !Task.isCancelled, people.isEmpty { self.error = zjErrorMessage(error) }
        }
        fetching = false
    }

    // MARK: Channels (load-once, client filter)

    func loadChannels() async {
        guard !channelsLoaded else { return }
        channelsLoaded = true
        channelsLoading = true
        channelsError = nil
        // Reuse the Channels domain's own list cache key for an instant paint.
        if channels.isEmpty, let cached: [Channel] = ResponseCache.shared.list(for: ChannelsAPI.listCacheKey) {
            channels = cached
        }
        do {
            channels = try await ChannelsAPI.listChannels()
        } catch {
            if channels.isEmpty { channelsError = zjErrorMessage(error) }
            channelsLoaded = false   // allow a retry
        }
        channelsLoading = false
    }

    // MARK: Groups (user's own group conversations, client filter)

    func loadGroups() async {
        guard !groupsLoaded else { return }
        groupsLoaded = true
        groupsLoading = true
        groupsError = nil
        // Reuse the chat-list cache so groups paint instantly if the user
        // visited the chat tab already.
        if groups.isEmpty, let cached: [Conversation] = ResponseCache.shared.list(for: "chat.conversations") {
            groups = cached
        }
        do {
            groups = try await ChatAPI.listConversations()
        } catch {
            if groups.isEmpty { groupsError = zjErrorMessage(error) }
            groupsLoaded = false   // allow a retry
        }
        groupsLoading = false
    }
}

/// Unified discovery search. Three tabs (Люди / Каналы / Группы);
/// People is served by `UsersAPI.searchUsers`. Channels and Groups are
/// cross-domain (their list APIs live in other features) — kept as
/// labelled placeholders so the tab UX matches the RN screen.
struct UserSearchView: View {
    @StateObject private var model = UserSearchViewModel()
    @State private var tab: Tab = .people
    @Namespace private var heroNS

    enum Tab: String, CaseIterable, Identifiable {
        case people, channels, groups
        var id: String { rawValue }
        @MainActor var label: String {
            switch self {
            case .people:   return t("userSearch.tabPeople", "Люди")
            case .channels: return t("home.channelsTitle", "Каналы")
            case .groups:   return t("chatList.tabGroups", "Группы")
            }
        }
        var symbol: String {
            switch self {
            case .people:   return "person"
            case .channels: return "dot.radiowaves.left.and.right"
            case .groups:   return "person.3"
            }
        }
    }

    private var trimmed: String { model.query.trimmingCharacters(in: .whitespaces) }

    private var placeholder: String {
        switch tab {
        case .people:   return t("userSearch.placeholderPeople", "Поиск по @username или имени")
        case .channels: return t("userSearch.placeholderChannels", "Поиск каналов")
        case .groups:   return t("userSearch.placeholderGroups", "Поиск групп")
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                tabBar
                content
            }
            .zjScreen()
            .navigationTitle(t("userSearch.title", "Поиск"))
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $model.query, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: placeholder)
            .onChange(of: model.query) { _, _ in if tab == .people { model.queryChanged() } }
            .onChange(of: tab) { _, newTab in
                Task {
                    switch newTab {
                    case .channels: await model.loadChannels()
                    case .groups:   await model.loadGroups()
                    case .people:   break
                    }
                }
            }
        }
        .task { await model.loadInitial() }
    }

    private var tabBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Tab.allCases) { t in
                    let active = tab == t
                    Button {
                        tab = t
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: t.symbol).font(.caption2)
                            Text(t.label).font(.subheadline.weight(.heavy))
                        }
                        .padding(.horizontal, 14).padding(.vertical, 7)
                        .foregroundStyle(active ? .white : .primary)
                        .background(Capsule().fill(active ? SocPalette.coral : Color(.secondarySystemFill)))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
    }

    @ViewBuilder
    private var content: some View {
        switch tab {
        case .people:   peopleResults
        case .channels: channelsResults
        case .groups:   groupsResults
        }
    }

    private var peopleResults: some View {
        List {
            Section(trimmed.isEmpty ? t("userSearch.verifiedUsers", "Верифицированные пользователи") : t("userSearch.resultsFor", "Результаты для «\(trimmed)»").replacingOccurrences(of: "{query}", with: trimmed)) {
                if model.fetching && model.people.isEmpty {
                    SkeletonList(count: 7, style: .row)
                        .listRowInsets(.init(top: 4, leading: 0, bottom: 4, trailing: 0))
                        .zjRow()
                } else if let error = model.error, model.people.isEmpty {
                    LoadFailureView(message: error) { model.queryChanged() }
                        .zjRow()
                } else if model.people.isEmpty {
                    Text(trimmed.isEmpty
                         ? t("userSearch.emptyPrompt", "Введите запрос, чтобы найти пользователей.")
                         : t("userSearch.peopleNotFound", "Никого не нашли. Попробуйте другой запрос."))
                        .font(.footnote).foregroundStyle(.secondary)
                        .zjRow()
                } else {
                    ForEach(model.people) { user in
                        NavigationLink {
                            // Plain push — the .zoom navigation transition glitches
                            // on this full-screen profile, leaving it scaled/offset.
                            UserProfileView(username: user.username)
                        } label: {
                            UserSearchRow(user: user, heroID: user.id, heroNS: heroNS)
                        }
                        .zjRow()
                    }
                }
            }
        }
        .listStyle(.plain)
    }

    private var channelsResults: some View {
        let list = model.filteredChannels(trimmed)
        return List {
            Section(trimmed.isEmpty ? t("userSearch.allChannels", "Все каналы") : t("userSearch.channelsFor", "Каналы — «\(trimmed)»").replacingOccurrences(of: "{query}", with: trimmed)) {
                if model.channelsLoading && model.channels.isEmpty {
                    SkeletonList(count: 7, style: .row)
                        .listRowInsets(.init(top: 4, leading: 0, bottom: 4, trailing: 0))
                        .zjRow()
                } else if let error = model.channelsError, model.channels.isEmpty {
                    LoadFailureView(message: error) { Task { await model.loadChannels() } }
                        .zjRow()
                } else if list.isEmpty {
                    Text(trimmed.isEmpty ? t("userSearch.noChannelsYet", "Каналов пока нет.") : t("userSearch.channelsNotFound", "Каналов не найдено."))
                        .font(.footnote).foregroundStyle(.secondary)
                        .zjRow()
                } else {
                    ForEach(list) { channel in
                        NavigationLink {
                            // No zoom transition: the channel feed hides the
                            // tab bar, and zoom + tab-bar-hide blanks the
                            // destination on iOS 26. Plain push instead.
                            ChannelView(slug: channel.slug)
                        } label: {
                            ChannelSearchRow(channel: channel, heroID: channel.id, heroNS: heroNS)
                        }
                        .buttonStyle(.plain)
                        .zjRow()
                    }
                }
            }
        }
        .listStyle(.plain)
    }

    private var groupsResults: some View {
        let list = model.filteredGroups(trimmed)
        return List {
            Section(trimmed.isEmpty ? t("userSearch.yourGroups", "Ваши группы") : t("userSearch.groupsFor", "Группы — «\(trimmed)»").replacingOccurrences(of: "{query}", with: trimmed)) {
                if model.groupsLoading && model.groups.isEmpty {
                    SkeletonList(count: 7, style: .row)
                        .listRowInsets(.init(top: 4, leading: 0, bottom: 4, trailing: 0))
                        .zjRow()
                } else if let error = model.groupsError, model.groups.isEmpty {
                    LoadFailureView(message: error) { Task { await model.loadGroups() } }
                        .zjRow()
                } else if list.isEmpty {
                    Text(trimmed.isEmpty ? t("userSearch.notInGroups", "Вы пока не в группах.") : t("userSearch.groupsNotFound", "Групп не найдено."))
                        .font(.footnote).foregroundStyle(.secondary)
                        .zjRow()
                } else {
                    ForEach(list) { group in
                        NavigationLink {
                            ConversationView(conversationId: group.id, seed: group)
                        } label: {
                            GroupSearchRow(group: group)
                        }
                        .buttonStyle(.plain)
                        .zjRow()
                    }
                }
            }
        }
        .listStyle(.plain)
    }
}

/// One people-search row — ringed avatar + name + emoji status + tick +
/// @username · custom title.
private struct UserSearchRow: View {
    let user: PublicProfile
    let heroID: PublicProfile.ID
    let heroNS: Namespace.ID

    var body: some View {
        HStack(spacing: 12) {
            SocRingedAvatar(url: user.avatarURL, initials: user.initials,
                            size: 50, ring: user.profileRing)
                .zoomSource(id: heroID, in: heroNS)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(user.displayName.isEmpty ? user.username : user.displayName)
                        .font(.subheadline.weight(.heavy))
                        .lineLimit(1)
                    if let icon = user.emojiStatusIcon?.imageURL {
                        AsyncImage(url: icon) { $0.resizable().scaledToFit() } placeholder: { Color.clear }
                            .frame(width: 16, height: 16)
                    } else if !user.emojiStatus.isEmpty {
                        Text(user.emojiStatus).font(.subheadline)
                    }
                    if user.verifiedTier.hasTick {
                        SocVerifiedTick(tier: user.verifiedTier, size: 14)
                    }
                }
                Text("@\(user.username)" + (user.customTitle.isEmpty ? "" : " · \(user.customTitle)"))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
        }
        .padding(.vertical, 2)
    }
}

/// One channel-search row — rounded avatar + title + tick + subscriber
/// count (· вы подписаны when subscribed). Mirrors RN `ChannelsResults`.
private struct ChannelSearchRow: View {
    let channel: Channel
    let heroID: Channel.ID
    let heroNS: Namespace.ID

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                SocPalette.coral.opacity(0.12)
                if let url = channel.avatarURL {
                    AsyncImage(url: url) { $0.resizable().scaledToFill() } placeholder: {
                        Image(systemName: "dot.radiowaves.left.and.right").foregroundStyle(SocPalette.coral)
                    }
                } else {
                    Image(systemName: "dot.radiowaves.left.and.right").foregroundStyle(SocPalette.coral)
                }
            }
            .frame(width: 48, height: 48)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .zoomSource(id: heroID, in: heroNS)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(channel.title).font(.subheadline.weight(.heavy)).lineLimit(1)
                    if channel.isVerified { SocVerifiedTick(tier: .verified, size: 13) }
                }
                Text(t("userSearch.subscribersCount", "\(channel.subscribersCount) подписчиков")
                     + (channel.isSubscribed ? t("userSearch.youSubscribed", " · вы подписаны") : ""))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
        }
        .padding(.vertical, 2)
    }
}

/// One group-conversation row — rounded avatar (or title initial) + title
/// + last-message preview. Mirrors RN `GroupsResults`.
private struct GroupSearchRow: View {
    let group: Conversation

    private var title: String {
        let raw = group.title ?? ""
        return raw.isEmpty ? t("chatDetail.groupFallback", "Группа") : raw
    }

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                SocPalette.coral.opacity(0.12)
                if let url = group.avatarURL {
                    AsyncImage(url: url) { $0.resizable().scaledToFill() } placeholder: {
                        Text(String(title.prefix(1)).uppercased())
                            .font(.headline).foregroundStyle(SocPalette.coral)
                    }
                } else {
                    Text(String(title.prefix(1)).uppercased())
                        .font(.headline).foregroundStyle(SocPalette.coral)
                }
            }
            .frame(width: 48, height: 48)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.heavy)).lineLimit(1)
                if let preview = group.lastMessage?.text, !preview.isEmpty {
                    Text(preview).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
        }
        .padding(.vertical, 2)
    }
}
