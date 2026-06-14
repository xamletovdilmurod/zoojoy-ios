import SwiftUI

@MainActor
final class UserSearchViewModel: ObservableObject {
    @Published var query = ""
    @Published var people: [PublicProfile] = []
    @Published var fetching = false
    @Published var error: String?

    private var task: Task<Void, Never>?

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
        if people.isEmpty { await run("") }
    }

    private func run(_ q: String) async {
        fetching = true
        error = nil
        do {
            let r = try await UsersAPI.searchUsers(q: q)
            if !Task.isCancelled { people = r }
        } catch {
            if !Task.isCancelled { self.error = zjErrorMessage(error) }
        }
        fetching = false
    }
}

/// Unified discovery search. Three tabs (Люди / Каналы / Группы);
/// People is served by `UsersAPI.searchUsers`. Channels and Groups are
/// cross-domain (their list APIs live in other features) — kept as
/// labelled placeholders so the tab UX matches the RN screen.
struct UserSearchView: View {
    @StateObject private var model = UserSearchViewModel()
    @State private var tab: Tab = .people

    enum Tab: String, CaseIterable, Identifiable {
        case people, channels, groups
        var id: String { rawValue }
        var label: String {
            switch self {
            case .people:   return "Люди"
            case .channels: return "Каналы"
            case .groups:   return "Группы"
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
        case .people:   return "Поиск по @username или имени"
        case .channels: return "Поиск каналов"
        case .groups:   return "Поиск групп"
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                tabBar
                content
            }
            .navigationTitle("Поиск")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $model.query, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: placeholder)
            .onChange(of: model.query) { _, _ in if tab == .people { model.queryChanged() } }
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
        case .channels: crossDomainPlaceholder(symbol: "dot.radiowaves.left.and.right",
                                               text: "Поиск каналов")
        case .groups:   crossDomainPlaceholder(symbol: "person.3",
                                               text: "Поиск групп")
        }
    }

    private var peopleResults: some View {
        List {
            Section(trimmed.isEmpty ? "Верифицированные пользователи" : "Результаты для «\(trimmed)»") {
                if model.fetching && model.people.isEmpty {
                    HStack { Spacer(); ProgressView().tint(SocPalette.coral); Spacer() }
                } else if let error = model.error, model.people.isEmpty {
                    LoadFailureView(message: error) { model.queryChanged() }
                } else if model.people.isEmpty {
                    Text(trimmed.isEmpty
                         ? "Введите запрос, чтобы найти пользователей."
                         : "Никого не нашли. Попробуйте другой запрос.")
                        .font(.footnote).foregroundStyle(.secondary)
                } else {
                    ForEach(model.people) { user in
                        NavigationLink {
                            UserProfileView(username: user.username)
                        } label: {
                            UserSearchRow(user: user)
                        }
                    }
                }
            }
        }
        .listStyle(.plain)
    }

    private func crossDomainPlaceholder(symbol: String, text: String) -> some View {
        VStack(spacing: 10) {
            Spacer()
            Image(systemName: symbol).font(.system(size: 36)).foregroundStyle(.tertiary)
            Text(text).font(.subheadline.weight(.semibold))
            Button("Скоро") {
                // TODO: cross-domain — listChannels() / listConversations()
            }
            .buttonStyle(.bordered)
            .tint(SocPalette.coral)
            .disabled(true)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// One people-search row — ringed avatar + name + emoji status + tick +
/// @username · custom title.
private struct UserSearchRow: View {
    let user: PublicProfile

    var body: some View {
        HStack(spacing: 12) {
            SocRingedAvatar(url: user.avatarURL, initials: user.initials,
                            size: 50, ring: user.profileRing)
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
        }
        .padding(.vertical, 2)
    }
}
