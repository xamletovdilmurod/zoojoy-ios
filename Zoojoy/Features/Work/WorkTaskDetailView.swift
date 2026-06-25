import SwiftUI

@MainActor
final class WorkTaskDetailViewModel: ObservableObject {
    @Published var task: WorkTask?
    @Published var comments: [WorkComment] = []
    @Published var activity: [WorkActivity] = []
    @Published var loading = false
    @Published var busy = false
    @Published var error: String?

    let taskId: Int
    private let cacheKey: String

    init(seed: WorkTask?) {
        self.taskId = seed?.id ?? 0
        self.cacheKey = "work.task.\(seed?.id ?? 0)"
        self.task = seed
    }

    func load() async {
        if task == nil, let cached: WorkTask = ResponseCache.shared.object(for: cacheKey) { task = cached }
        if task == nil { loading = true }
        error = nil
        do {
            async let csv = WorkAPI.comments(taskId)
            async let acv = WorkAPI.activity(taskId)
            let fresh = try await WorkAPI.fetchTask(taskId, cacheKey: cacheKey)
            task = fresh
            comments = (try? await csv) ?? comments
            activity = (try? await acv) ?? activity
        } catch {
            if task == nil { self.error = (error as? APIError)?.errorDescription ?? error.localizedDescription }
        }
        loading = false
    }

    private func refreshFeeds() async {
        activity = (try? await WorkAPI.activity(taskId)) ?? activity
    }

    func setStatus(_ s: WorkStatus) async {
        guard task?.statusKind != s else { return }
        busy = true; defer { busy = false }
        do { task = try await WorkAPI.setStatus(taskId, s.rawValue); await refreshFeeds() }
        catch { self.error = (error as? APIError)?.errorDescription ?? error.localizedDescription }
    }

    func claim() async {
        busy = true; defer { busy = false }
        do { task = try await WorkAPI.claim(taskId); await refreshFeeds() }
        catch { self.error = (error as? APIError)?.errorDescription ?? error.localizedDescription }
    }

    func assign(_ ids: [Int]) async {
        guard !ids.isEmpty else { return }
        busy = true; defer { busy = false }
        do { task = try await WorkAPI.assign(taskId, userIds: ids); await refreshFeeds() }
        catch { self.error = (error as? APIError)?.errorDescription ?? error.localizedDescription }
    }

    func unassign(_ userId: Int) async {
        busy = true; defer { busy = false }
        do { task = try await WorkAPI.unassign(taskId, userId: userId); await refreshFeeds() }
        catch { self.error = (error as? APIError)?.errorDescription ?? error.localizedDescription }
    }

    func addComment(_ body: String) async {
        let text = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        do {
            let c = try await WorkAPI.addComment(taskId, body: text)
            comments.append(c)
            await refreshFeeds()
        } catch {
            self.error = (error as? APIError)?.errorDescription ?? error.localizedDescription
        }
    }

    func delete() async -> Bool {
        do { try await WorkAPI.deleteTask(taskId); return true }
        catch { self.error = (error as? APIError)?.errorDescription ?? error.localizedDescription; return false }
    }
}

struct WorkTaskDetailView: View {
    @StateObject private var vm: WorkTaskDetailViewModel
    @EnvironmentObject private var profile: ProfileStore
    @Environment(\.dismiss) private var dismiss

    @ObservedObject private var pins = WorkPinStore.shared
    @State private var draft = ""
    @State private var showAssign = false
    @State private var showDeleteConfirm = false
    @State private var discussion: Conversation?
    @State private var openingDiscussion = false
    @State private var celebrate = 0
    @State private var showFocus = false
    @State private var kudosGiven = false

    init(seed: WorkTask? = nil) {
        _vm = StateObject(wrappedValue: WorkTaskDetailViewModel(seed: seed))
    }

    private var me: MeDetail? { profile.me }
    private var myId: Int? { me?.id }
    private var isAdmin: Bool {
        (me?.isStaff == true && me?.isModerator != true) || me?.isSuperuser == true
    }
    private var canAct: Bool {
        guard let task = vm.task else { return false }
        if isAdmin || task.createdBy?.id == myId { return true }
        return (task.assignees ?? []).contains { $0.id == myId }
    }
    private var isAssignedToMe: Bool {
        (vm.task?.assignees ?? []).contains { $0.id == myId }
    }

    var body: some View {
        ScrollView {
            if let task = vm.task {
                VStack(alignment: .leading, spacing: 18) {
                    header(task)
                    metaCard(task)
                    assigneesCard(task)
                    if canAct { statusChanger(task) }
                    if task.isOpen { focusButton(task) }
                    if task.statusKind == .done { kudosButton(task) }
                    if let d = task.description, !d.isEmpty { descriptionCard(d) }
                    discussionButton
                    commentsSection
                    activitySection
                }
                .padding(.horizontal, 16).padding(.vertical, 12)
            } else if vm.loading {
                SkeletonList().padding(.horizontal, 16).padding(.top, 12)
            } else if let e = vm.error {
                LoadFailureView(message: e) { Task { await vm.load() } }.padding(.top, 60)
            }
        }
        .zjScreen()
        .navigationTitle(t("work.taskTitle", "Задача"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let task = vm.task {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.6)) { pins.toggle(task.id) }
                    } label: {
                        Image(systemName: pins.isPinned(task.id) ? "pin.fill" : "pin")
                            .foregroundStyle(pins.isPinned(task.id) ? WorkPalette.coral : .secondary)
                    }
                }
                if isAdmin || task.createdBy?.id == myId {
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu {
                            Button(role: .destructive) { showDeleteConfirm = true } label: {
                                Label(t("common.delete", "Удалить"), systemImage: "trash")
                            }
                        } label: { Image(systemName: "ellipsis.circle") }
                    }
                }
            }
        }
        .sheet(isPresented: $showAssign) {
            WorkStaffPicker(
                preselected: Set((vm.task?.assignees ?? []).map(\.id)),
                title: t("work.assignTitle", "Назначить")
            ) { selected in
                let current = Set((vm.task?.assignees ?? []).map(\.id))
                let added = selected.subtracting(current)
                let removed = current.subtracting(selected)
                Task {
                    if !added.isEmpty { await vm.assign(Array(added)) }
                    for id in removed { await vm.unassign(id) }
                }
            }
        }
        .alert(t("work.deleteConfirm", "Удалить задачу?"), isPresented: $showDeleteConfirm) {
            Button(t("common.cancel", "Отмена"), role: .cancel) {}
            Button(t("common.delete", "Удалить"), role: .destructive) {
                Task { if await vm.delete() { dismiss() } }
            }
        }
        .sheet(item: $discussion) { convo in
            NavigationStack { ConversationView(conversationId: convo.id, seed: convo) }
        }
        .fullScreenCover(isPresented: $showFocus) {
            if let task = vm.task {
                FocusModeView(task: task) { vm.task = $0 }
            }
        }
        .task { await vm.load() }
    }

    private func focusButton(_ task: WorkTask) -> some View {
        Button {
            var tx = Transaction(); tx.disablesAnimations = true
            withTransaction(tx) { showFocus = true }
        } label: {
            Label(t("work.focus", "Сфокусироваться"), systemImage: "scope")
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity).padding(.vertical, 12)
                .background(WorkPalette.violet.opacity(0.16), in: Capsule())
                .foregroundStyle(WorkPalette.violet)
        }
        .buttonStyle(.plain)
    }

    private func kudosButton(_ task: WorkTask) -> some View {
        Button {
            guard !kudosGiven else { return }
            kudosGiven = true
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            Task { try? await WorkAPI.kudos(task.id) }
        } label: {
            Label(kudosGiven ? t("work.kudosGiven", "Вы похвалили") : t("work.kudos", "Молодец 👏"),
                  systemImage: kudosGiven ? "checkmark" : "hands.clap.fill")
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity).padding(.vertical, 12)
                .background(WorkPalette.gold.opacity(0.18), in: Capsule())
                .foregroundStyle(kudosGiven ? .secondary : Color(red: 0.82, green: 0.62, blue: 0))
        }
        .buttonStyle(.plain)
        .disabled(kudosGiven)
    }

    private var discussionButton: some View {
        Button {
            guard !openingDiscussion else { return }
            openingDiscussion = true
            Task {
                discussion = try? await WorkAPI.openDiscussion(vm.taskId)
                openingDiscussion = false
            }
        } label: {
            HStack {
                Label(t("work.discussion", "Обсуждение"), systemImage: "bubble.left.and.bubble.right.fill")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                Spacer()
                if openingDiscussion {
                    ProgressView()
                } else {
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(14).glassCard(cornerRadius: 16)
        }
        .buttonStyle(.plain)
    }

    // MARK: sections

    private func header(_ task: WorkTask) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(task.title).font(.title3.weight(.bold)).foregroundStyle(.primary)
            HStack(spacing: 10) {
                WorkStatusPill(status: task.statusKind)
                WorkPriorityChip(priority: task.priorityKind)
                if task.isEscalated == true {
                    Label(t("work.overdue", "Просрочено"), systemImage: "exclamationmark.triangle.fill")
                        .font(.caption2.weight(.bold)).foregroundStyle(WorkPalette.coral)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func metaCard(_ task: WorkTask) -> some View {
        VStack(spacing: 12) {
            if let due = task.dueAt {
                metaRow(icon: "clock", label: t("work.due", "Срок"),
                        value: workRelativeDate(due),
                        tint: task.isOverdue == true ? WorkPalette.coral : .secondary)
            }
            if let by = task.createdBy {
                HStack(spacing: 10) {
                    Image(systemName: "person").font(.caption).foregroundStyle(.secondary).frame(width: 20)
                    Text(t("work.createdBy", "Автор")).font(.subheadline).foregroundStyle(.secondary)
                    Spacer()
                    WorkAvatar(user: by, size: 22)
                    Text(by.name).font(.subheadline.weight(.medium)).foregroundStyle(.primary)
                }
            }
            if let created = task.createdAt {
                metaRow(icon: "calendar", label: t("work.created", "Создана"),
                        value: workRelativeDate(created), tint: .secondary)
            }
        }
        .padding(14).glassCard(cornerRadius: 16)
    }

    private func metaRow(icon: String, label: String, value: String, tint: Color) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).font(.caption).foregroundStyle(.secondary).frame(width: 20)
            Text(label).font(.subheadline).foregroundStyle(.secondary)
            Spacer()
            Text(value).font(.subheadline.weight(.medium)).foregroundStyle(tint)
        }
    }

    private func assigneesCard(_ task: WorkTask) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(t("work.assignees", "Исполнители")).font(.subheadline.weight(.semibold))
                Spacer()
                if isAdmin {
                    Button { showAssign = true } label: {
                        Label(t("work.edit", "Изменить"), systemImage: "pencil")
                            .font(.caption.weight(.semibold)).foregroundStyle(WorkPalette.coral)
                    }
                }
            }
            let assignees = task.assignees ?? []
            if assignees.isEmpty {
                Text(t("work.noAssignees", "Не назначено")).font(.subheadline).foregroundStyle(.secondary)
            } else {
                ForEach(assignees) { u in
                    HStack(spacing: 10) {
                        WorkAvatar(user: u, size: 28)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(u.name).font(.subheadline.weight(.medium)).foregroundStyle(.primary)
                            if let title = u.customTitle, !title.isEmpty {
                                Text(title).font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        if isAdmin || u.id == myId {
                            Button { Task { await vm.unassign(u.id) } } label: {
                                Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            if !isAssignedToMe, me?.isStaff == true {
                Button { Task { await vm.claim() } } label: {
                    Label(t("work.claim", "Взять себе"), systemImage: "hand.raised.fill")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(WorkPalette.coral.opacity(0.16), in: Capsule())
                        .foregroundStyle(WorkPalette.coral)
                }
                .disabled(vm.busy)
            }
        }
        .padding(14).glassCard(cornerRadius: 16)
    }

    private func statusChanger(_ task: WorkTask) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(t("work.changeStatus", "Статус")).font(.subheadline.weight(.semibold))
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(WorkStatus.allCases) { s in
                        let active = task.statusKind == s
                        Button {
                            let wasDone = vm.task?.statusKind == .done
                            Task {
                                await vm.setStatus(s)
                                if !wasDone, vm.task?.statusKind == .done {
                                    celebrate += 1
                                    WorkStreakStore.shared.registerCompletion()
                                }
                            }
                        } label: {
                            Text(s.title)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(active ? .white : WorkPalette.status(s))
                                .padding(.horizontal, 12).padding(.vertical, 7)
                                .background(active ? WorkPalette.status(s) : WorkPalette.status(s).opacity(0.16),
                                            in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .disabled(vm.busy)
                    }
                }
            }
        }
        .padding(14).glassCard(cornerRadius: 16)
        .overlay { CelebrationBurst(trigger: celebrate, caption: t("work.doneCheer", "Готово!")) }
    }

    private func descriptionCard(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(t("work.description", "Описание")).font(.subheadline.weight(.semibold))
            Text(text).font(.subheadline).foregroundStyle(.primary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(14).glassCard(cornerRadius: 16)
    }


    private var commentsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            WorkSectionHeader(title: t("work.comments", "Комментарии"))
            ForEach(vm.comments) { c in
                HStack(alignment: .top, spacing: 10) {
                    WorkAvatar(user: c.author, size: 28)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(c.author?.name ?? "—").font(.caption.weight(.bold)).foregroundStyle(.primary)
                            Spacer()
                            if let d = c.createdAt {
                                Text(workRelativeDate(d)).font(.caption2).foregroundStyle(.tertiary)
                            }
                        }
                        Text(c.body).font(.subheadline).foregroundStyle(.primary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(12).glassCard(cornerRadius: 14)
            }
            HStack(spacing: 8) {
                TextField(t("work.commentPlaceholder", "Написать комментарий…"), text: $draft, axis: .vertical)
                    .lineLimit(1...4)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(Color.zjTertiary, in: Capsule())
                Button {
                    let body = draft; draft = ""
                    Task { await vm.addComment(body) }
                } label: {
                    Image(systemName: "arrow.up.circle.fill").font(.system(size: 30))
                        .foregroundStyle(draft.trimmingCharacters(in: .whitespaces).isEmpty ? .secondary : WorkPalette.coral)
                }
                .disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
    }

    private var activitySection: some View {
        Group {
            if !vm.activity.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    WorkSectionHeader(title: t("work.history", "История"))
                    VStack(spacing: 0) {
                        ForEach(vm.activity) { WorkActivityRow(activity: $0) }
                    }
                    .glassCard(cornerRadius: 16)
                }
            }
        }
    }
}
