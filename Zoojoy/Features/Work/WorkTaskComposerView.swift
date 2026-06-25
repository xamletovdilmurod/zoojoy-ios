import SwiftUI

/// Create a new task (title, description, priority, status, optional due date,
/// initial assignees). Presented as a sheet, so it owns its own NavigationStack.
struct WorkTaskComposerView: View {
    var onDone: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var detail = ""
    @State private var priority: WorkPriority = .medium
    @State private var status: WorkStatus = .todo
    @State private var hasDue = false
    @State private var due = Date().addingTimeInterval(86_400)
    @State private var assignees: [WorkUser] = []
    @State private var showPicker = false
    @State private var saving = false
    @State private var error: String?

    private var canSave: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !saving
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(t("work.titlePlaceholder", "Что нужно сделать?"), text: $title, axis: .vertical)
                        .lineLimit(1...3)
                    TextField(t("work.descPlaceholder", "Описание (необязательно)"), text: $detail, axis: .vertical)
                        .lineLimit(2...6)
                }
                Section {
                    Picker(t("work.priorityLabel", "Приоритет"), selection: $priority) {
                        ForEach(WorkPriority.allCases) { Text($0.title).tag($0) }
                    }
                    Picker(t("work.statusLabel", "Статус"), selection: $status) {
                        ForEach(WorkStatus.allCases) { Text($0.title).tag($0) }
                    }
                }
                Section {
                    Toggle(t("work.hasDue", "Установить срок"), isOn: $hasDue)
                    if hasDue {
                        DatePicker(t("work.due", "Срок"), selection: $due, displayedComponents: [.date, .hourAndMinute])
                    }
                }
                Section(t("work.assignees", "Исполнители")) {
                    Button { showPicker = true } label: {
                        HStack {
                            if assignees.isEmpty {
                                Text(t("work.pickAssignees", "Выбрать")).foregroundStyle(WorkPalette.coral)
                            } else {
                                WorkAvatarStack(users: assignees, size: 26)
                                Text(assignees.map(\.name).joined(separator: ", "))
                                    .font(.subheadline).foregroundStyle(.primary).lineLimit(1)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                if let error {
                    Section { Text(error).font(.footnote).foregroundStyle(WorkPalette.coral) }
                }
            }
            .navigationTitle(t("work.newTask", "Новая задача"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(t("common.cancel", "Отмена")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(t("common.create", "Создать")) { save() }.disabled(!canSave)
                }
            }
            .sheet(isPresented: $showPicker) {
                WorkStaffPicker(preselected: Set(assignees.map(\.id)),
                                title: t("work.assignees", "Исполнители")) { ids in
                    // Resolve the chosen ids back to WorkUser cards via the picker's list.
                    Task {
                        let all = (try? await WorkAPI.staff()) ?? []
                        assignees = all.filter { ids.contains($0.id) }
                    }
                }
            }
        }
    }

    private func save() {
        let iso = ISO8601DateFormatter()
        let body = WorkAPI.CreateBody(
            title: title.trimmingCharacters(in: .whitespacesAndNewlines),
            description: detail,
            priority: priority.rawValue,
            status: status.rawValue,
            dueAt: hasDue ? iso.string(from: due) : nil,
            assigneeIds: assignees.map(\.id)
        )
        saving = true
        error = nil
        Task {
            do {
                _ = try await WorkAPI.createTask(body)
                onDone()
                dismiss()
            } catch {
                self.error = (error as? APIError)?.errorDescription ?? error.localizedDescription
                saving = false
            }
        }
    }
}

/// Multi-select staff picker (used to assign tasks and pick channel members).
struct WorkStaffPicker: View {
    var preselected: Set<Int> = []
    var title: String = ""
    var onDone: (Set<Int>) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var staff: [WorkUser] = []
    @State private var selected: Set<Int> = []
    @State private var loading = true

    var body: some View {
        NavigationStack {
            List {
                if loading && staff.isEmpty {
                    ForEach(0..<6, id: \.self) { _ in
                        HStack { Circle().frame(width: 32, height: 32); Text("…") }
                            .redacted(reason: .placeholder)
                    }
                }
                ForEach(staff) { u in
                    Button { toggle(u.id) } label: {
                        HStack(spacing: 12) {
                            WorkAvatar(user: u, size: 34)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(u.name).font(.subheadline.weight(.medium)).foregroundStyle(.primary)
                                Text(u.isAdmin ? t("work.roleAdmin", "Администратор")
                                               : t("work.roleModerator", "Модератор"))
                                    .font(.caption2).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: selected.contains(u.id) ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(selected.contains(u.id) ? WorkPalette.coral : .secondary)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .navigationTitle(title.isEmpty ? t("work.staff", "Персонал") : title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(t("common.cancel", "Отмена")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(t("common.done", "Готово")) { onDone(selected); dismiss() }
                }
            }
            .task {
                selected = preselected
                staff = (try? await WorkAPI.staff()) ?? []
                loading = false
            }
        }
    }

    private func toggle(_ id: Int) {
        if selected.contains(id) { selected.remove(id) } else { selected.insert(id) }
    }
}
