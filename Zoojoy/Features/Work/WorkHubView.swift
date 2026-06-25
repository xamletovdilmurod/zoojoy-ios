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
    @StateObject private var nav = WorkNavLock()
    @ObservedObject private var streak = WorkStreakStore.shared
    @ObservedObject private var pins = WorkPinStore.shared
    @State private var showComposer = false

    private var counts: WorkDashboard.Counts? { model.dash?.counts }
    private var pinnedTasks: [WorkTask] {
        let mine = model.dash?.myTasks ?? []
        return pins.ids.compactMap { id in mine.first { $0.id == id } }
    }

    var body: some View {
      NavigationStack(path: $nav.path) {
        ScrollView {
            if model.loading && model.dash == nil {
                SkeletonList()
                    .padding(.horizontal, 16).padding(.top, 12)
            } else if let error = model.error, model.dash == nil {
                LoadFailureView(message: error) { Task { await model.load() } }
                    .padding(.top, 60)
            } else {
                LazyVStack(spacing: 18) {
                    brandedHeader
                    hero
                    pinnedStrip
                    createCTA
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
                Button { nav.push("today") } label: {
                    Image(systemName: "calendar.day.timeline.left").foregroundStyle(.primary)
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { showComposer = true } label: {
                    Image(systemName: "plus.circle.fill").foregroundStyle(WorkPalette.coral)
                }
            }
        }
        .navigationDestination(for: WorkTask.self) { task in
            WorkTaskDetailView(seed: task)
        }
        .navigationDestination(for: String.self) { _ in
            WorkTodayView()
        }
        .sheet(isPresented: $showComposer) {
            WorkTaskComposerView { Task { await model.load() } }
        }
        .refreshable { await model.load() }
        .task {
            streak.recompute()
            await model.load()
            model.startPolling()
        }
        .onDisappear { model.stop() }
        .workCloseToolbar()
      }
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

    /// App-style identity header — the mini-app's own icon + wordmark.
    private var brandedHeader: some View {
        HStack(spacing: 12) {
            WorkAppIcon(size: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(t("work.title", "Работа")).font(.title3.weight(.bold)).foregroundStyle(.primary)
                Text(t("work.tagline", "Рабочее пространство команды"))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if streak.streak > 0 { streakPill }
        }
    }

    private var streakPill: some View {
        HStack(spacing: 5) {
            Image(systemName: "flame.fill")
                .font(.caption.weight(.bold))
                .foregroundStyle(LinearGradient(colors: [WorkPalette.coral, WorkPalette.gold],
                                                startPoint: .top, endPoint: .bottom))
            Text("\(streak.streak) \(t("work.streakSuffix", "дн"))")
                .font(.caption.weight(.heavy)).foregroundStyle(.primary)
                .contentTransition(.numericText())
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .glassRow(cornerRadius: 11)
        .scaleEffect(streak.bumped ? 1.12 : 1)
        .animation(.spring(response: 0.28, dampingFraction: 0.5), value: streak.bumped)
    }

    @ViewBuilder private var pinnedStrip: some View {
        if !pinnedTasks.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                WorkSectionHeader(title: t("work.pinned", "Закреплённое"))
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(pinnedTasks) { task in
                            Button { nav.push(task) } label: { pinnedTile(task) }
                                .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    private func pinnedTile(_ task: WorkTask) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Circle().fill(WorkPalette.status(task.statusKind)).frame(width: 7, height: 7)
                Image(systemName: "pin.fill").font(.system(size: 10)).foregroundStyle(WorkPalette.coral)
                Spacer()
            }
            Text(task.title).font(.caption.weight(.semibold)).foregroundStyle(.primary)
                .lineLimit(2).multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            Capsule().fill(WorkPalette.priority(task.priorityKind)).frame(width: 26, height: 3)
        }
        .padding(12)
        .frame(width: 150, height: 92, alignment: .topLeading)
        .glassCard(cornerRadius: 16)
    }

    private var createCTA: some View {
        Button { showComposer = true } label: {
            Label(t("work.newTask", "Новая задача"), systemImage: "plus")
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 13)
                .background(WorkPalette.coral, in: Capsule())
                .foregroundStyle(.white)
        }
        .buttonStyle(.plain)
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
                    Button { nav.push(task) } label: { WorkTaskRow(task: task) }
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
