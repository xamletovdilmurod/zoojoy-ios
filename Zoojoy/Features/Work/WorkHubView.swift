import SwiftUI

@MainActor
final class WorkHubViewModel: ObservableObject {
    @Published var dash: WorkDashboard?
    @Published var myToday: WorkProductivity.Member?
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

    /// My own last-24h activity (closed/comments) for the recap card + day ring.
    func loadToday(myId: Int?) async {
        guard let myId else { return }
        if let p = try? await WorkAPI.productivity(days: 1, cacheKey: "work.hub.today") {
            myToday = p.members?.first { $0.user.id == myId }
        }
    }

    /// Complete a task from the Мой день shelf (optimistic reload).
    func complete(_ id: Int) async {
        if (try? await WorkAPI.setStatus(id, WorkStatus.done.rawValue)) != nil {
            WorkStreakStore.shared.registerCompletion()
            await load()
            await loadToday(myId: myToday?.user.id)
        }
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
    @EnvironmentObject private var profile: ProfileStore
    @ObservedObject private var streak = WorkStreakStore.shared
    @ObservedObject private var pins = WorkPinStore.shared
    @ObservedObject private var myDay = WorkMyDayStore.shared
    @State private var showComposer = false
    @State private var celebrate = 0
    @AppStorage("work.recap.dismissedDay") private var recapDismissed = ""
    @AppStorage("work.lastSeenActivityTs") private var lastSeen: Double = 0
    @State private var sinceTs: Double = 0
    @State private var digestExpanded = false
    @ObservedObject private var mood = WorkMoodStore.shared
    @State private var showWellbeing = false
    @State private var moodJustLogged = false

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
                    quietBanner
                    digestBanner
                    moodCard
                    hero
                    dayRing
                    workloadGauge
                    PomodoroTile()
                    recapCard
                    myDayCard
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
                Button { showWellbeing = true } label: {
                    Image(systemName: "heart.text.square").foregroundStyle(WorkPalette.violet)
                }
            }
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
        .sheet(isPresented: $showWellbeing) {
            NavigationStack { WorkWellbeingView() }
        }
        .refreshable { await model.load() }
        .task {
            if sinceTs == 0 {
                sinceTs = lastSeen == 0 ? Date().timeIntervalSince1970 : lastSeen
                lastSeen = Date().timeIntervalSince1970
            }
            streak.recompute()
            await model.load()
            await model.loadToday(myId: profile.me?.id)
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

    // MARK: Batch 3 — day ring, recap, my day

    private func isDueToday(_ t: WorkTask) -> Bool {
        guard let d = t.dueAt else { return false }
        return Calendar.current.isDateInToday(d)
    }
    private func hubDayString() -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
        return f.string(from: Date())
    }

    /// #10 — closed-today progress ring (closed vs an auto target).
    private var dayRing: some View {
        let closed = model.myToday?.completed ?? 0
        let dueToday = (model.dash?.myTasks ?? []).filter { isDueToday($0) }.count
        let target = max(1, closed + dueToday)
        let frac = min(1, Double(closed) / Double(target))
        return HStack(spacing: 16) {
            ZStack {
                Circle().stroke(Color.zjTertiary, lineWidth: 8).frame(width: 76, height: 76)
                Circle().trim(from: 0, to: frac)
                    .stroke(WorkPalette.coral, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                    .rotationEffect(.degrees(-90)).frame(width: 76, height: 76)
                    .animation(.easeOut(duration: 0.6), value: frac)
                VStack(spacing: 0) {
                    Text("\(closed)/\(target)").font(.system(.title3, weight: .black)).foregroundStyle(.primary)
                        .contentTransition(.numericText())
                    Text(t("work.today", "Сегодня")).font(.caption2).foregroundStyle(.secondary)
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(t("work.dayProgress", "Прогресс дня")).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                Text(frac >= 1 ? t("work.dayClosed", "День закрыт 🎉") : t("work.dayKeepGoing", "Так держать!"))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(14).glassCard(cornerRadius: 20)
    }

    /// #9 — daily wins recap, dismissible-for-today, shown once there's activity.
    private var recapVisible: Bool {
        guard let m = model.myToday else { return false }
        return ((m.completed ?? 0) + (m.comments ?? 0)) > 0 && recapDismissed != hubDayString()
    }
    @ViewBuilder private var recapCard: some View {
        if recapVisible, let m = model.myToday {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(t("work.dayRecap", "Итоги дня")).font(.subheadline.weight(.bold)).foregroundStyle(.primary)
                    Spacer()
                    Button { withAnimation { recapDismissed = hubDayString() } } label: {
                        Image(systemName: "xmark").font(.caption.weight(.bold)).foregroundStyle(.secondary)
                    }
                }
                HStack(spacing: 10) {
                    recapStat("\(m.completed ?? 0)", t("work.statDone", "Готово"), WorkPalette.status(.done))
                    recapStat("\(m.comments ?? 0)", t("work.comments", "Комментарии"), WorkPalette.violet)
                    recapStat("\(m.activityTotal ?? 0)", t("work.statActions", "Действий"), WorkPalette.coral)
                }
                Text((m.completed ?? 0) >= 5 ? t("work.recapGreat", "Отличный день — так держать!")
                     : t("work.recapGood", "Хорошая работа сегодня 👏"))
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(16).glassCard(cornerRadius: 20)
            .transition(.opacity.combined(with: .move(edge: .top)))
        }
    }
    private func recapStat(_ v: String, _ l: String, _ c: Color) -> some View {
        VStack(spacing: 3) {
            Text(v).font(.system(size: 20, weight: .black)).foregroundStyle(c).contentTransition(.numericText())
            Text(l).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity)
    }

    /// #8 — Мой день: the tasks you picked for today + a completion ring each.
    private var myDayCard: some View {
        let open = (model.dash?.myTasks ?? []).filter { myDay.contains($0.id) }
        let total = myDay.ids.count
        let done = max(0, total - open.count)
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(t("work.myDay", "Мой день"), systemImage: "sun.max.fill")
                    .font(.subheadline.weight(.bold)).foregroundStyle(.primary)
                Spacer()
                if total > 0 {
                    Text("\(done)/\(total)").font(.caption.weight(.heavy)).foregroundStyle(WorkPalette.coral)
                }
            }
            if total == 0 {
                Text(t("work.myDayEmpty", "Выберите 1–3 задачи на сегодня — долгим нажатием на карточке"))
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.zjTertiary).frame(height: 5)
                        Capsule().fill(WorkPalette.coral)
                            .frame(width: g.size.width * (total > 0 ? CGFloat(done) / CGFloat(total) : 0), height: 5)
                            .animation(.spring(response: 0.4, dampingFraction: 0.8), value: done)
                    }
                }
                .frame(height: 5)
                if open.isEmpty {
                    Text(t("work.myDayAllDone", "Все задачи дня закрыты 🎉"))
                        .font(.caption).foregroundStyle(WorkPalette.status(.done))
                } else {
                    ForEach(open) { myDayRow($0) }
                }
            }
        }
        .padding(16).glassCard(cornerRadius: 20)
        .overlay { CelebrationBurst(trigger: celebrate, caption: t("work.doneCheer", "Готово!")) }
    }

    private func myDayRow(_ task: WorkTask) -> some View {
        HStack(spacing: 10) {
            Button {
                celebrate += 1
                Task { await model.complete(task.id) }
            } label: {
                Image(systemName: "circle").font(.system(size: 20)).foregroundStyle(WorkPalette.status(task.statusKind))
            }
            .buttonStyle(.plain)
            Button { nav.push(task) } label: {
                Text(task.title).font(.subheadline).foregroundStyle(.primary).lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
            Button { myDay.remove(task.id) } label: {
                Image(systemName: "xmark").font(.caption2).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 3)
    }

    // MARK: Batch 5 — quiet-hours banner, mood check-in

    @ViewBuilder private var quietBanner: some View {
        if QuietHours.isActive {
            HStack(spacing: 10) {
                Image(systemName: "moon.fill").foregroundStyle(WorkPalette.violet)
                Text(t("work.quietActive", "Тихий режим до {t}")
                        .replacingOccurrences(of: "{t}", with: QuietHours.endLabel))
                    .font(.caption.weight(.semibold)).foregroundStyle(.primary)
                Spacer()
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .glassRow(cornerRadius: 14)
        }
    }

    @ViewBuilder private var moodCard: some View {
        if moodJustLogged {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(WorkPalette.status(.done))
                Text(t("work.moodThanks", "Спасибо — увидимся завтра"))
                    .font(.subheadline).foregroundStyle(.secondary)
                Spacer()
            }
            .padding(16).glassCard(cornerRadius: 20)
        } else if !mood.loggedToday {
            VStack(alignment: .leading, spacing: 12) {
                Text(t("work.moodAsk", "Как настрой сегодня?"))
                    .font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                HStack(spacing: 10) {
                    ForEach(Array(["😴", "😕", "🙂", "😀", "🤩"].enumerated()), id: \.offset) { idx, emoji in
                        Button {
                            mood.log(energy: idx + 1)
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            withAnimation(.spring(response: 0.35, dampingFraction: 0.6)) { moodJustLogged = true }
                        } label: {
                            Text(emoji).font(.system(size: 30)).frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(16).glassCard(cornerRadius: 20)
        }
    }

    // MARK: Batch 4 — since-last-visit digest, workload gauge

    private var unseenActivity: [WorkActivity] {
        (model.dash?.recentActivity ?? []).filter { ($0.createdAt?.timeIntervalSince1970 ?? 0) > sinceTs }
    }

    /// #11 — what changed since you were last here.
    @ViewBuilder private var digestBanner: some View {
        let unseen = unseenActivity
        if !unseen.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Button {
                    withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { digestExpanded.toggle() }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "sparkles").foregroundStyle(WorkPalette.violet)
                        Text("\(unseen.count) \(t("work.updatesSince", "обновлений с прошлого визита"))")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                        Spacer()
                        Image(systemName: digestExpanded ? "chevron.up" : "chevron.down")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.plain)
                if digestExpanded {
                    VStack(spacing: 0) { ForEach(unseen.prefix(8)) { WorkActivityRow(activity: $0) } }
                    Button {
                        withAnimation { sinceTs = Date().timeIntervalSince1970; digestExpanded = false }
                    } label: {
                        Text(t("work.markRead", "Отметить прочитанным"))
                            .font(.caption.weight(.semibold)).foregroundStyle(WorkPalette.coral)
                    }
                }
            }
            .padding(14).glassCard(cornerRadius: 18)
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(WorkPalette.violet.opacity(0.3), lineWidth: 1))
        }
    }

    /// #14 — gentle workload read (calm / busy / heavy) + a soft agenda nudge.
    private var workloadScore: Int { (counts?.myOpen ?? 0) + (counts?.myOverdue ?? 0) * 2 }
    private var workloadZone: (String, Color, Double) {
        let s = workloadScore
        if s <= 4 { return (t("work.loadCalm", "Спокойный день"), WorkPalette.status(.done), 0.2) }
        if s <= 9 { return (t("work.loadBusy", "Плотный день"), WorkPalette.gold, 0.6) }
        return (t("work.loadHeavy", "Большая нагрузка"), WorkPalette.coral, 0.92)
    }
    @ViewBuilder private var workloadGauge: some View {
        if (counts?.myOpen ?? 0) > 0 {
            let z = workloadZone
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label(t("work.workload", "Моя нагрузка"), systemImage: "gauge.with.dots.needle.50percent")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                    Spacer()
                    Text(z.0).font(.caption.weight(.bold)).foregroundStyle(z.1)
                }
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        LinearGradient(colors: [WorkPalette.status(.done), WorkPalette.gold, WorkPalette.coral],
                                       startPoint: .leading, endPoint: .trailing)
                            .frame(height: 7).clipShape(Capsule()).opacity(0.35)
                        Circle().fill(z.1).frame(width: 14, height: 14)
                            .overlay(Circle().stroke(.white.opacity(0.7), lineWidth: 1.5))
                            .offset(x: max(0, g.size.width * z.2 - 7))
                            .animation(.spring(response: 0.5, dampingFraction: 0.8), value: workloadScore)
                    }
                }
                .frame(height: 14)
                if workloadScore > 4 {
                    Button { nav.push("today") } label: {
                        Label(t("work.loadSuggest", "Посмотреть повестку на сегодня"),
                              systemImage: "calendar.day.timeline.left")
                            .font(.caption.weight(.semibold)).foregroundStyle(WorkPalette.coral)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(14).glassCard(cornerRadius: 20)
        }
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
    @State private var reactions: [WorkReaction] = []
    @State private var seeded = false
    private let choices = ["👍", "🔥", "❤️", "🎉"]

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            WorkAvatar(user: activity.actor, size: 28)
            VStack(alignment: .leading, spacing: 4) {
                (Text(activity.actor?.name ?? "—").font(.caption.weight(.bold))
                 + Text("  \(activity.verbDisplay ?? activity.verb)").font(.caption).foregroundColor(.secondary))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                if let to = activity.toValue, !to.isEmpty {
                    Text(to).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
                if !reactions.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(reactions, id: \.emoji) { r in
                            HStack(spacing: 3) {
                                Text(r.emoji).font(.caption2)
                                Text("\(r.count)").font(.caption2.weight(.bold))
                            }
                            .padding(.horizontal, 7).padding(.vertical, 3)
                            .background(r.mine ? WorkPalette.violet.opacity(0.22) : Color.zjTertiary, in: Capsule())
                            .onTapGesture { react(r.emoji) }
                        }
                    }
                }
            }
            Spacer()
            if let d = activity.createdAt {
                Text(workRelativeDate(d)).font(.caption2).foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .contentShape(Rectangle())
        .contextMenu {
            ForEach(choices, id: \.self) { e in
                Button { react(e) } label: { Text(e).font(.title2) }
            }
        }
        .task { if !seeded { reactions = activity.reactions ?? []; seeded = true } }
    }

    private func react(_ emoji: String) {
        Task {
            if let updated = try? await WorkAPI.react(activityId: activity.id, emoji: emoji) {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { reactions = updated.reactions ?? [] }
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            }
        }
    }
}
