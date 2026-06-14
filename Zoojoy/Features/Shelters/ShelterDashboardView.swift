import SwiftUI

@MainActor
final class ShelterDashboardViewModel: ObservableObject {
    @Published var dashboard: ShelterDashboard?
    @Published var requests: [ShelterRequest] = []
    @Published var inbox: [ShelterConversation] = []
    @Published var loading = false
    @Published var error: String?

    /// Requests awaiting staff action — drives the "Требует внимания" card
    /// and the header bell dot.
    var pendingTasks: [ShelterRequest] {
        requests.filter { $0.status == .underReview || $0.status == .infoRequired }
    }

    /// Three most relevant conversations (unread first, then most recent).
    var previewConversations: [ShelterConversation] {
        inbox.sorted { a, b in
            if a.unreadCount != b.unreadCount { return a.unreadCount > b.unreadCount }
            return (a.stamp ?? .distantPast) > (b.stamp ?? .distantPast)
        }.prefix(3).map { $0 }
    }

    func load() async {
        loading = true
        error = nil
        if dashboard == nil, let cached: ShelterDashboard = ResponseCache.shared.object(for: SheltersAPI.CacheKey.dashboard) {
            dashboard = cached
        }
        if requests.isEmpty, let cached: [ShelterRequest] = ResponseCache.shared.list(for: SheltersAPI.CacheKey.requests) {
            requests = cached
        }
        if inbox.isEmpty, let cached: [ShelterConversation] = ResponseCache.shared.list(for: SheltersAPI.CacheKey.inbox) {
            inbox = cached
        }
        do {
            async let d = SheltersAPI.getShelterDashboard()
            async let r = (try? await SheltersAPI.getMyShelterAdoptionRequests()) ?? []
            async let i = (try? await SheltersAPI.getShelterInbox()) ?? []
            dashboard = try await d
            requests = await r
            inbox = await i
        } catch {
            if dashboard == nil { self.error = zjErrorMessage(error) }
        }
        loading = false
    }
}

/// The shelter-staff dashboard hub. Top-level entry for users with the
/// shelter-admin role. Surfaces today's stats, quick actions, 30-day
/// analytics, pending tasks, message previews, and links into every
/// staff sub-screen. Mirrors `app/(shelter)/dashboard.tsx`.
struct ShelterDashboardView: View {
    @StateObject private var model = ShelterDashboardViewModel()

    var body: some View {
        NavigationStack {
            Group {
                if let dashboard = model.dashboard {
                    content(dashboard)
                } else if let error = model.error {
                    LoadFailureView(message: error) { Task { await model.load() } }
                } else {
                    dashboardSkeleton
                }
            }
            .navigationTitle("Кабинет")
        }
        .task { if model.dashboard == nil { await model.load() } }
    }

    private var dashboardSkeleton: some View {
        ScrollView {
            VStack(spacing: 16) {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color(.systemGray5)).frame(height: 96)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 2), spacing: 12) {
                    ForEach(0..<4, id: \.self) { _ in
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(Color(.systemGray5)).frame(height: 56)
                    }
                }
                SkeletonList(count: 4, style: .row)
            }
            .padding()
            .shimmering()
        }
    }

    private func content(_ dashboard: ShelterDashboard) -> some View {
        List {
            Section {
                heroCard(dashboard)
            }

            Section("Быстрые действия") {
                NavigationLink {
                    ShelterAnimalsView()
                } label: { Label("Питомцы", systemImage: "pawprint.fill") }
                NavigationLink {
                    ShelterAnimalEditView(slug: nil)
                } label: { Label("Добавить питомца", systemImage: "plus.circle.fill") }
                NavigationLink {
                    ShelterStoriesView()
                } label: { Label("Истории", systemImage: "film.fill") }
                NavigationLink {
                    ShelterRequestsView()
                } label: {
                    HStack {
                        Label("Заявки", systemImage: "tray.full.fill")
                        Spacer()
                        if !model.pendingTasks.isEmpty {
                            ShelterStatusPill(text: "\(model.pendingTasks.count)", color: .orange)
                        }
                    }
                }
            }

            if let analytics = dashboard.analytics {
                Section("Аналитика · 30 дней") {
                    analyticsGrid(analytics)
                }
            }

            if !model.pendingTasks.isEmpty {
                Section("Требует внимания") {
                    NavigationLink {
                        ShelterRequestsView()
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "exclamationmark.circle.fill")
                                .foregroundStyle(.orange)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(model.pendingTasks.count) " + pluralRu(model.pendingTasks.count, "заявка", "заявки", "заявок"))
                                    .font(.subheadline.weight(.semibold))
                                Text("Ожидают рассмотрения")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }

            Section {
                ForEach(model.previewConversations) { convo in
                    NavigationLink {
                        ShelterMessagesView()
                    } label: {
                        ShelterConversationRow(convo: convo)
                    }
                }
                if model.previewConversations.isEmpty {
                    ShelterEmptyState(icon: "message", title: "Сообщений пока нет",
                                      message: "Свежие чаты появятся здесь.")
                }
            } header: {
                HStack {
                    Text("Новые сообщения")
                    Spacer()
                    NavigationLink("Все") { ShelterMessagesView() }
                        .font(.caption.weight(.semibold))
                }
            }

            Section("Управление") {
                NavigationLink { ShelterDonationsView() } label: {
                    Label("Донаты", systemImage: "heart.circle.fill")
                }
                NavigationLink { ShelterRequestsView() } label: {
                    Label("Заявки на усыновление", systemImage: "doc.text.fill")
                }
                NavigationLink { ShelterCuratorsView() } label: {
                    Label("Кураторы", systemImage: "person.2.badge.gearshape.fill")
                }
                NavigationLink { ShelterSettingsView() } label: {
                    Label("Настройки приюта", systemImage: "gearshape.fill")
                }
            }
        }
        .refreshable { await model.load() }
    }

    private func heroCard(_ dashboard: ShelterDashboard) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                ShelterStatusPill(text: "Активен", color: .green)
                if !dashboard.shelter.city.isEmpty {
                    Text(dashboard.shelter.city).font(.caption).foregroundStyle(.secondary)
                }
            }
            Divider()
            HStack {
                miniStat("\(dashboard.stats.activeAnimals)", "питомцев")
                Divider()
                miniStat("\(model.pendingTasks.count)", "заявок")
                Divider()
                miniStat("\(dashboard.stats.chatsCount)", "чатов")
            }
            .frame(height: 44)
        }
        .padding(.vertical, 4)
    }

    private func miniStat(_ value: String, _ label: String) -> some View {
        VStack(spacing: 4) {
            Text(value).font(.title3.bold())
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    private func analyticsGrid(_ a: ShelterDashboard.Analytics) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 3), spacing: 12) {
            analyticTile("eye.fill", "Просмотры", a.views30d)
            analyticTile("tray.fill", "Заявки", a.adoptionRequests30d)
            analyticTile("checkmark.circle.fill", "Одобрено", a.approved30d)
            analyticTile("heart.fill", "Активные", a.activeListings)
            analyticTile("film.fill", "Истории", a.stories30d)
            analyticTile("message.fill", "Чаты", a.chatsOpen)
        }
        .padding(.vertical, 4)
    }

    private func analyticTile(_ icon: String, _ label: String, _ value: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: icon).foregroundStyle(.tint)
            Text(shelterFmt(value)).font(.title3.bold())
            Text(label).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

/// Compact conversation row reused by the dashboard preview + inbox.
struct ShelterConversationRow: View {
    let convo: ShelterConversation

    var body: some View {
        HStack(spacing: 12) {
            ShelterAvatar(url: convo.avatarURL, name: convo.name, size: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(convo.name)
                    .font(.subheadline.weight(convo.unreadCount > 0 ? .bold : .semibold))
                    .lineLimit(1)
                Text(previewText)
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 6) {
                Text(shelterRelativeTime(convo.stamp))
                    .font(.caption2).foregroundStyle(.secondary)
                if convo.unreadCount > 0 {
                    Text("\(convo.unreadCount)")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(.indigo, in: Capsule())
                }
            }
        }
    }

    private var previewText: String {
        if convo.lastMessage?.isDeleted == true { return "Сообщение удалено" }
        let base = convo.lastMessage?.text ?? ""
        if let animal = convo.animal, !animal.title.isEmpty {
            return base.isEmpty ? animal.title : "\(animal.title) · \(base)"
        }
        return base.isEmpty ? "Нет сообщений" : base
    }
}
