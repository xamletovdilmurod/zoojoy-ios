import SwiftUI

@MainActor
final class WorkBoardViewModel: ObservableObject {
    @Published var tasks: [WorkTask] = []
    @Published var loading = false
    @Published var error: String?
    @Published var filter: WorkStatus?

    let mine: Bool
    private var pollTask: Task<Void, Never>?

    init(mine: Bool) { self.mine = mine }

    private var cacheKey: String {
        "work.board.\(mine ? "mine" : "all").\(filter?.rawValue ?? "all")"
    }

    func load() async {
        let key = cacheKey
        if tasks.isEmpty, let cached: [WorkTask] = ResponseCache.shared.list(for: key) { tasks = cached }
        if tasks.isEmpty { loading = true }
        error = nil
        do {
            tasks = try await WorkAPI.listTasks(status: filter?.rawValue, mine: mine, cacheKey: key)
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
    @State private var showComposer = false

    init(mine: Bool = false) {
        _model = StateObject(wrappedValue: WorkBoardViewModel(mine: mine))
    }

    var body: some View {
      NavigationStack(path: $nav.path) {
        ScrollView {
            VStack(spacing: 14) {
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
}
