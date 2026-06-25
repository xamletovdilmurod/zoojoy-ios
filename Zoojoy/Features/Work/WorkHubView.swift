import SwiftUI

@MainActor
final class WorkHubViewModel: ObservableObject {
    @Published var dash: WorkDashboard?
    @Published var loading = false
    @Published var error: String?

    private let cacheKey = "work.dashboard"
    private var pollTask: Task<Void, Never>?

    func load() async {
        if dash == nil, let cached: WorkDashboard = ResponseCache.shared.object(for: cacheKey) {
            dash = cached
        }
        if dash == nil { loading = true }
        error = nil
        do {
            dash = try await WorkAPI.dashboard(cacheKey: cacheKey)
        } catch {
            if dash == nil { self.error = (error as? APIError)?.errorDescription ?? error.localizedDescription }
        }
        loading = false
    }

    func startPolling() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 20_000_000_000)
                await self?.load()
            }
        }
    }
    func stop() { pollTask?.cancel() }
}

/// The Работа mini-app home — hero stats, quick actions, my tasks, and the
/// team activity feed. Rendered inside the «Ещё» menu's NavigationStack, so it
/// adds NO stack of its own and pushes via value-based NavigationLink.
struct WorkHubView: View {
    @StateObject private var model = WorkHubViewModel()
    @State private var showComposer = false

    private var counts: WorkDashboard.Counts? { model.dash?.counts }

    var body: some View {
        ScrollView {
            if model.loading && model.dash == nil {
                SkeletonList()
                    .padding(.horizontal, 16).padding(.top, 12)
            } else if let error = model.error, model.dash == nil {
                LoadFailureView(message: error) { Task { await model.load() } }
                    .padding(.top, 60)
            } else {
                LazyVStack(spacing: 18) {
                    hero
                    actions
                    myTasks
                    recent
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
        }
        .zjScreen()
        .navigationTitle(t("work.title", "Работа"))
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { showComposer = true } label: {
                    Image(systemName: "plus.circle.fill").foregroundStyle(WorkPalette.coral)
                }
            }
        }
        .navigationDestination(for: WorkTask.self) { task in
            WorkTaskDetailView(seed: task)
        }
        .sheet(isPresented: $showComposer) {
            WorkTaskComposerView { Task { await model.load() } }
        }
        .refreshable { await model.load() }
        .task {
            await model.load()
            model.startPolling()
        }
        .onDisappear { model.stop() }
    }

    private var hero: some View {
        HStack(spacing: 12) {
            WorkStatTile(value: "\(counts?.myOpen ?? 0)",
                         label: t("work.stat.myOpen", "Мои задачи"),
                         tint: WorkPalette.coral, icon: "checklist")
            WorkStatTile(value: "\(counts?.myOverdue ?? 0)",
                         label: t("work.stat.overdue", "Просрочено"),
                         tint: WorkPalette.priority(.urgent), icon: "clock.badge.exclamationmark")
            WorkStatTile(value: "\(counts?.allOpen ?? 0)",
                         label: t("work.stat.allOpen", "Всего в работе"),
                         tint: WorkPalette.violet, icon: "square.stack.3d.up")
        }
    }

    private var actions: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3), spacing: 12) {
            NavigationLink { WorkBoardView() } label: {
                WorkTileLabel(icon: "square.grid.2x2", label: t("work.board", "Доска"), tint: WorkPalette.coral)
            }.buttonStyle(.plain)
            NavigationLink { WorkBoardView(mine: true) } label: {
                WorkTileLabel(icon: "person.crop.circle", label: t("work.mine", "Мои"), tint: WorkPalette.priority(.todo))
            }.buttonStyle(.plain)
            Button { showComposer = true } label: {
                WorkTileLabel(icon: "plus", label: t("work.new", "Новая"), tint: WorkPalette.coral)
            }.buttonStyle(.plain)
            NavigationLink { WorkTeamView() } label: {
                WorkTileLabel(icon: "person.3.fill", label: t("work.team", "Команда"), tint: WorkPalette.violet)
            }.buttonStyle(.plain)
            NavigationLink { WorkProductivityView() } label: {
                WorkTileLabel(icon: "chart.bar.fill", label: t("work.analytics", "Аналитика"), tint: WorkPalette.priority(.inProgress))
            }.buttonStyle(.plain)
            NavigationLink { WorkChatListView() } label: {
                WorkTileLabel(icon: "bubble.left.and.bubble.right.fill", label: t("work.chat", "Чаты"), tint: WorkPalette.priority(.done))
            }.buttonStyle(.plain)
        }
    }

    @ViewBuilder private var myTasks: some View {
        let tasks = model.dash?.myTasks ?? []
        VStack(alignment: .leading, spacing: 10) {
            WorkSectionHeader(title: t("work.myTasksSection", "Мои задачи"))
            if tasks.isEmpty {
                Text(t("work.noTasks", "Нет активных задач"))
                    .font(.subheadline).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center).padding(.vertical, 18)
            } else {
                ForEach(tasks) { task in
                    NavigationLink(value: task) { WorkTaskRow(task: task) }
                        .buttonStyle(.plain)
                }
            }
        }
    }

    @ViewBuilder private var recent: some View {
        let acts = model.dash?.recentActivity ?? []
        if !acts.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                WorkSectionHeader(title: t("work.activitySection", "Активность команды"))
                VStack(spacing: 0) {
                    ForEach(acts) { WorkActivityRow(activity: $0) }
                }
                .glassCard(cornerRadius: 16)
            }
        }
    }
}

struct WorkTileLabel: View {
    let icon: String
    let label: String
    let tint: Color
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: icon).font(.system(size: 20, weight: .semibold)).foregroundStyle(tint)
            Text(label).font(.caption.weight(.semibold)).foregroundStyle(.primary).lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 16)
        .glassCard(cornerRadius: 16)
    }
}

/// One row in a task activity feed (who did what, when).
struct WorkActivityRow: View {
    let activity: WorkActivity
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            WorkAvatar(user: activity.actor, size: 28)
            VStack(alignment: .leading, spacing: 2) {
                (Text(activity.actor?.name ?? "—").font(.caption.weight(.bold))
                 + Text("  \(activity.verbDisplay ?? activity.verb)").font(.caption).foregroundColor(.secondary))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                if let to = activity.toValue, !to.isEmpty {
                    Text(to).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer()
            if let d = activity.createdAt {
                Text(workRelativeDate(d)).font(.caption2).foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
    }
}
