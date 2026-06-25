import SwiftUI

@MainActor
final class WorkBoardViewModel: ObservableObject {
    @Published var tasks: [WorkTask] = []
    @Published var loading = false
    @Published var error: String?
    @Published var filter: WorkStatus?
    @Published var overdueOnly = false

    let mine: Bool
    private var pollTask: Task<Void, Never>?

    init(mine: Bool) { self.mine = mine }

    private var cacheKey: String {
        "work.board.\(mine ? "mine" : "all").\(filter?.rawValue ?? "all").\(overdueOnly ? "od" : "x")"
    }

    func load() async {
        let key = cacheKey
        if tasks.isEmpty, let cached: [WorkTask] = ResponseCache.shared.list(for: key) { tasks = cached }
        if tasks.isEmpty { loading = true }
        error = nil
        do {
            tasks = try await WorkAPI.listTasks(status: filter?.rawValue, mine: mine,
                                                overdue: overdueOnly, cacheKey: key)
        } catch {
            if tasks.isEmpty { self.error = (error as? APIError)?.errorDescription ?? error.localizedDescription }
        }
        loading = false
    }

    func setFilter(_ f: WorkStatus?) {
        guard filter != f else { return }
        filter = f
        tasks = []
        Task { await load() }
    }

    func toggleOverdue() {
        overdueOnly.toggle()
        tasks = []
        Task { await load() }
    }

    /// Apply a saved view (status + overdue) in one shot.
    func apply(status: WorkStatus?, overdue: Bool) {
        filter = status
        overdueOnly = overdue
        tasks = []
        Task { await load() }
    }

    var matchesSaved: (WorkSavedView) -> Bool {
        { [filter, overdueOnly] v in v.status == filter?.rawValue && v.overdue == overdueOnly }
    }

    func startPolling() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 15_000_000_000)
                await self?.load()
            }
        }
    }
    func stop() { pollTask?.cancel() }
}

/// Filterable task board — a chip row by status over a vertical list of glass
/// task cards. `mine` scopes to the current user's tasks.
struct WorkBoardView: View {
    @StateObject private var model: WorkBoardViewModel
    @StateObject private var nav = WorkNavLock()
    @ObservedObject private var saved = WorkSavedViewsStore.shared
    @State private var showComposer = false
    @State private var showSave = false
    @State private var newViewName = ""

    init(mine: Bool = false) {
        _model = StateObject(wrappedValue: WorkBoardViewModel(mine: mine))
    }

    var body: some View {
      NavigationStack(path: $nav.path) {
        ScrollView {
            VStack(spacing: 12) {
                if !saved.views.isEmpty { savedViewsRow }
                filterChips
                content
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .zjScreen()
        .navigationTitle(model.mine ? t("work.mine", "Мои задачи") : t("work.board", "Доска"))
        .navigationDestination(for: WorkTask.self) { task in
            WorkTaskDetailView(seed: task)
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { showComposer = true } label: { Image(systemName: "plus") }
            }
        }
        .sheet(isPresented: $showComposer) {
            WorkTaskComposerView { Task { await model.load() } }
        }
        .alert(t("work.saveView", "Сохранить вид"), isPresented: $showSave) {
            TextField(t("work.viewName", "Название"), text: $newViewName)
            Button(t("common.cancel", "Отмена"), role: .cancel) { newViewName = "" }
            Button(t("common.save", "Сохранить")) {
                saved.add(name: newViewName, status: model.filter?.rawValue, overdue: model.overdueOnly)
                newViewName = ""
            }
        }
        .refreshable { await model.load() }
        .task { await model.load(); model.startPolling() }
        .onDisappear { model.stop() }
        .workCloseToolbar()
      }
    }

    @ViewBuilder private var content: some View {
        if model.loading && model.tasks.isEmpty {
            SkeletonList()
        } else if let e = model.error, model.tasks.isEmpty {
            LoadFailureView(message: e) { Task { await model.load() } }.padding(.top, 40)
        } else if model.tasks.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "tray").font(.system(size: 38)).foregroundStyle(.secondary)
                Text(t("work.empty", "Здесь пока пусто"))
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity).padding(.top, 50)
        } else {
            ForEach(model.tasks) { task in
                Button { nav.push(task) } label: { WorkTaskRow(task: task) }
                    .buttonStyle(.plain)
            }
        }
    }

    private var filterChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip(nil, t("work.filter.all", "Все"))
                ForEach(WorkStatus.board) { s in chip(s, s.title) }
                overdueChip
                saveChip
            }
            .padding(.vertical, 2)
        }
    }

    private func chip(_ s: WorkStatus?, _ label: String) -> some View {
        let active = model.filter == s
        return Button { model.setFilter(s) } label: {
            Text(label)
                .font(.caption.weight(.semibold))
                .foregroundStyle(active ? .white : .primary)
                .padding(.horizontal, 13).padding(.vertical, 7)
                .background(active ? WorkPalette.coral : Color.zjTertiary, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private var overdueChip: some View {
        let active = model.overdueOnly
        return Button { model.toggleOverdue() } label: {
            Label(t("work.overdue", "Просрочено"), systemImage: "clock.badge.exclamationmark")
                .font(.caption.weight(.semibold))
                .foregroundStyle(active ? .white : WorkPalette.coral)
                .padding(.horizontal, 13).padding(.vertical, 7)
                .background(active ? WorkPalette.coral : WorkPalette.coral.opacity(0.14), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private var saveChip: some View {
        Button { showSave = true } label: {
            Image(systemName: "bookmark")
                .font(.caption.weight(.bold)).foregroundStyle(.secondary)
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(Color.zjTertiary, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private var savedViewsRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(saved.views) { v in
                    let active = model.matchesSaved(v)
                    Button {
                        model.apply(status: v.status.flatMap { WorkStatus(rawValue: $0) }, overdue: v.overdue)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "bookmark.fill").font(.system(size: 9))
                            Text(v.name).font(.caption.weight(.bold))
                        }
                        .foregroundStyle(active ? .white : WorkPalette.violet)
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .background(active ? WorkPalette.violet : WorkPalette.violet.opacity(0.14), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button(role: .destructive) { saved.remove(v) } label: {
                            Label(t("common.delete", "Удалить"), systemImage: "trash")
                        }
                    }
                }
            }
            .padding(.vertical, 2)
        }
    }
}
