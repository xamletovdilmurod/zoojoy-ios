import SwiftUI

@MainActor
final class WorkTodayViewModel: ObservableObject {
    @Published var tasks: [WorkTask] = []
    @Published var loading = false
    @Published var error: String?
    private let cacheKey = "work.today.mine"

    func load() async {
        if tasks.isEmpty, let cached: [WorkTask] = ResponseCache.shared.list(for: cacheKey) { tasks = cached }
        if tasks.isEmpty { loading = true }
        error = nil
        do {
            tasks = try await WorkAPI.listTasks(mine: true, cacheKey: cacheKey)
        } catch {
            if tasks.isEmpty { self.error = (error as? APIError)?.errorDescription ?? error.localizedDescription }
        }
        loading = false
    }
}

/// «Сегодня» — a single chronological read of the user's open tasks bucketed by
/// due date (Просрочено / Сегодня / Завтра / Позже / Без срока) on a timeline
/// rail, so nothing slips. Pushed from the hub; pushes task detail on tap.
struct WorkTodayView: View {
    @StateObject private var model = WorkTodayViewModel()

    enum Bucket: CaseIterable {
        case overdue, today, tomorrow, later, noDue
        var title: String {
            switch self {
            case .overdue:  return t("work.overdue", "Просрочено")
            case .today:    return t("work.today", "Сегодня")
            case .tomorrow: return t("work.tomorrow", "Завтра")
            case .later:    return t("work.later", "Позже")
            case .noDue:    return t("work.noDue", "Без срока")
            }
        }
        var color: Color {
            switch self {
            case .overdue:  return WorkPalette.coral
            case .today:    return WorkPalette.violet
            case .tomorrow: return WorkPalette.status(.todo)
            case .later:    return Color(white: 0.55)
            case .noDue:    return Color(white: 0.45)
            }
        }
    }

    private var open: [WorkTask] { model.tasks.filter { $0.isOpen } }

    private func bucket(of task: WorkTask) -> Bucket {
        guard let due = task.dueAt else { return .noDue }
        let cal = Calendar.current
        let startToday = cal.startOfDay(for: Date())
        guard let startTomorrow = cal.date(byAdding: .day, value: 1, to: startToday),
              let startDayAfter = cal.date(byAdding: .day, value: 2, to: startToday) else { return .later }
        if due < startToday { return .overdue }
        if due < startTomorrow { return .today }
        if due < startDayAfter { return .tomorrow }
        return .later
    }

    private func tasks(in b: Bucket) -> [WorkTask] {
        open.filter { bucket(of: $0) == b }
            .sorted { ($0.dueAt ?? .distantFuture) < ($1.dueAt ?? .distantFuture) }
    }

    var body: some View {
        ScrollView {
            if model.loading && model.tasks.isEmpty {
                SkeletonList().padding(.horizontal, 16).padding(.top, 12)
            } else if let e = model.error, model.tasks.isEmpty {
                LoadFailureView(message: e) { Task { await model.load() } }.padding(.top, 60)
            } else if open.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "checkmark.circle").font(.system(size: 44)).foregroundStyle(WorkPalette.status(.done))
                    Text(t("work.allClear", "Всё под контролем")).font(.subheadline).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity).padding(.top, 70)
            } else {
                LazyVStack(alignment: .leading, spacing: 20) {
                    ForEach(Array(Bucket.allCases.enumerated()), id: \.element) { idx, b in
                        let items = tasks(in: b)
                        if !items.isEmpty { section(b, items, index: idx) }
                    }
                }
                .padding(.horizontal, 16).padding(.vertical, 12)
            }
        }
        .zjScreen()
        .navigationTitle(t("work.today", "Сегодня"))
        .refreshable { await model.load() }
        .task { await model.load() }
    }

    private func section(_ b: Bucket, _ items: [WorkTask], index: Int) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(spacing: 0) {
                Circle().fill(b.color).frame(width: 11, height: 11)
                    .overlay(b == .overdue ? AnyView(BreathingDot(color: b.color)) : AnyView(EmptyView()))
                Rectangle().fill(b.color.opacity(0.25)).frame(width: 2).frame(maxHeight: .infinity)
            }
            .frame(width: 11)
            VStack(alignment: .leading, spacing: 8) {
                Text(b.title).font(.caption.weight(.heavy)).foregroundStyle(b.color).tracking(0.5)
                ForEach(items) { task in
                    NavigationLink(value: task) { WorkTaskRow(task: task) }.buttonStyle(.plain)
                }
            }
        }
        .transition(.opacity)
    }
}

/// Slow breathing pulse for the overdue node dot.
private struct BreathingDot: View {
    let color: Color
    @State private var on = false
    var body: some View {
        Circle().stroke(color.opacity(0.6), lineWidth: 2)
            .scaleEffect(on ? 2.2 : 1).opacity(on ? 0 : 0.8)
            .frame(width: 11, height: 11)
            .onAppear {
                withAnimation(.easeOut(duration: 2).repeatForever(autoreverses: false)) { on = true }
            }
    }
}
