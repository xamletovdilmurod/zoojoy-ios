import SwiftUI

@MainActor
final class PetDiaryViewModel: ObservableObject {
    @Published var entries: [PetDiaryEntry] = []
    @Published var loading = false
    @Published var error: String?
    @Published var actionError: String?
    @Published var deleting: Set<Int> = []

    let slug: String
    init(slug: String) { self.slug = slug }

    private var cacheKey: String { "diary.\(slug)" }

    func load() async {
        loading = true; error = nil
        if entries.isEmpty, let cached: [PetDiaryEntry] = ResponseCache.shared.list(for: cacheKey) {
            entries = cached
        }
        do {
            entries = try await APIClient.shared.requestListCached(
                "animals/\(slug)/diary/", cacheKey: cacheKey)
        } catch { if entries.isEmpty { self.error = zjErrorMessage(error) } }
        loading = false
    }

    func create(_ entry: AnimalsAPI.NewDiaryEntry) async -> Bool {
        let snapshot = entries
        let tempId = (entries.map(\.id).min().map { min($0, 0) } ?? 0) - 1
        let optimistic = PetDiaryEntry(
            id: tempId,
            kind: entry.kind,
            kindLabel: entry.kind.label,
            title: entry.title,
            body: entry.body,
            happenedAt: entry.happenedAt ?? Date(),
            nextReminderAt: entry.nextReminderAt
        )
        let insertAt = entries.firstIndex { $0.happenedAt < optimistic.happenedAt } ?? entries.count
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
            entries.insert(optimistic, at: insertAt)
        }
        do {
            _ = try await AnimalsAPI.createPetDiaryEntry(slug: slug, entry)
            await load()
            return true
        } catch {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { entries = snapshot }
            actionError = zjErrorMessage(error)
            return false
        }
    }

    func delete(_ id: Int) async {
        guard !deleting.contains(id) else { return }
        deleting.insert(id)
        defer { deleting.remove(id) }
        do {
            try await AnimalsAPI.deletePetDiaryEntry(slug: slug, entryId: id)
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                entries.removeAll { $0.id == id }
            }
        } catch { actionError = zjErrorMessage(error) }
    }
}

/// Pet diary timeline. Public read; owner can add/delete entries.
struct PetDiaryView: View {
    @StateObject private var model: PetDiaryViewModel
    let animalTitle: String
    let primaryImage: String?
    let ownerId: Int

    @EnvironmentObject private var auth: AuthStore
    @State private var composerOpen = false

    init(slug: String, animalTitle: String, primaryImage: String?, ownerId: Int) {
        _model = StateObject(wrappedValue: PetDiaryViewModel(slug: slug))
        self.animalTitle = animalTitle
        self.primaryImage = primaryImage
        self.ownerId = ownerId
    }

    private var isOwner: Bool {
        if case let .signedIn(user) = auth.phase { return user.id == ownerId }
        return false
    }

    var body: some View {
        Group {
            if model.entries.isEmpty && model.loading {
                ScrollView { SkeletonList(count: 5, style: .row) }
            } else if let error = model.error, model.entries.isEmpty {
                LoadFailureView(message: error) { Task { await model.load() } }
            } else {
                List {
                    Section {
                        HStack {
                            PetAsyncImage(url: primaryImage.flatMap(URL.init(string:)))
                                .frame(width: 56, height: 56)
                                .clipShape(RoundedRectangle(cornerRadius: 14))
                            VStack(alignment: .leading) {
                                Text(animalTitle).font(.headline)
                                Text("\(model.entries.count) \(pluralRu(model.entries.count, "запись", "записи", "записей"))")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    if model.entries.isEmpty {
                        Section {
                            ContentUnavailableView(
                                t("diary.empty.title", "Дневник пуст"),
                                systemImage: "book",
                                description: Text(isOwner
                                    ? t("diary.empty.owner", "Добавьте первую запись — прививку, визит к врачу или важный момент.")
                                    : t("diary.empty.viewer", "Владелец ещё не делал записей о питомце."))
                            )
                        }
                    } else {
                        ForEach(model.entries) { entry in
                            DiaryEntryRow(entry: entry)
                                .swipeActions {
                                    if isOwner {
                                        Button(role: .destructive) {
                                            Task { await model.delete(entry.id) }
                                        } label: { Label(t("common.delete", "Удалить"), systemImage: "trash") }
                                        .disabled(model.deleting.contains(entry.id))
                                    }
                                }
                        }
                    }
                }
                .refreshable { await model.load() }
                .zjScreen()
            }
        }
        .navigationTitle(t("diary.title", "Дневник питомца"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if isOwner {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { composerOpen = true } label: { Image(systemName: "plus") }
                }
            }
        }
        .sheet(isPresented: $composerOpen) {
            DiaryComposer { entry in await model.create(entry) }
        }
        .task { if model.entries.isEmpty { await model.load() } }
        .alert(t("common.error", "Ошибка"), isPresented: Binding(
            get: { model.actionError != nil }, set: { if !$0 { model.actionError = nil } }
        )) { Button(t("common.ok", "OK"), role: .cancel) {} } message: { Text(model.actionError ?? "") }
    }
}

private struct DiaryEntryRow: View {
    let entry: PetDiaryEntry
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label(entry.kind.label.uppercased(), systemImage: entry.kind.symbol)
                    .font(.caption2.bold()).foregroundStyle(.pink)
                Text("·").foregroundStyle(.secondary)
                Text(entry.happenedAt.ruShort).font(.caption2).foregroundStyle(.secondary)
            }
            if !entry.title.isEmpty {
                Text(entry.title).font(.subheadline.bold())
            }
            if !entry.body.isEmpty {
                Text(entry.body).font(.subheadline).foregroundStyle(.secondary)
            }
            if let url = entry.photoURL {
                PetAsyncImage(url: url)
                    .frame(height: 160).frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            }
            if let reminder = entry.nextReminderAt {
                Label("\(t("diary.remindOn", "Напомним")) \(reminder.ruShort)", systemImage: "bell")
                    .font(.caption2.bold()).foregroundStyle(.orange)
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(Color.orange.opacity(0.12), in: Capsule())
            }
        }
        .padding(.vertical, 4)
    }
}

private struct DiaryComposer: View {
    let create: (AnimalsAPI.NewDiaryEntry) async -> Bool

    @State private var kind: DiaryKind = .vaccine
    @State private var title = ""
    @State private var details = ""
    @State private var reminderDays: Int? = nil
    @State private var busy = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section(t("diary.field.kind", "Тип")) {
                    Picker(t("diary.field.kind", "Тип"), selection: $kind) {
                        ForEach(DiaryKind.allCases, id: \.self) { k in
                            Text(k.label).tag(k)
                        }
                    }
                }
                Section(t("volunteer.titleLabel", "Заголовок")) {
                    TextField(kind == .vaccine ? t("diary.title.placeholderVaccine", "Например: Прививка от бешенства") : t("diary.title.placeholder", "Краткое название"),
                              text: $title)
                }
                Section(t("diary.field.details", "Подробности")) {
                    TextField(t("diary.details.placeholder", "Что произошло, наблюдения, реакция питомца…"),
                              text: $details, axis: .vertical).lineLimit(3...8)
                }
                if kind == .vaccine || kind == .vet {
                    Section(t("diary.field.remindAfter", "Напомнить через")) {
                        Picker(t("diary.field.remind", "Напомнить"), selection: $reminderDays) {
                            Text(t("diary.remind.none", "Без")).tag(Int?.none)
                            Text(t("diary.remind.30d", "30 дн")).tag(Int?.some(30))
                            Text(t("diary.remind.90d", "90 дн")).tag(Int?.some(90))
                            Text(t("diary.remind.180d", "180 дн")).tag(Int?.some(180))
                            Text(t("diary.remind.year", "Год")).tag(Int?.some(365))
                        }.pickerStyle(.segmented)
                    }
                }
                Section {
                    Button {
                        busy = true
                        let entry = AnimalsAPI.NewDiaryEntry(
                            kind: kind,
                            title: title.trimmingCharacters(in: .whitespaces),
                            body: details.trimmingCharacters(in: .whitespaces),
                            happenedAt: Date(),
                            nextReminderAt: reminderDays.map {
                                Date().addingTimeInterval(Double($0) * 86_400)
                            }
                        )
                        Task {
                            let ok = await create(entry)
                            busy = false
                            if ok { dismiss() }
                        }
                    } label: {
                        HStack {
                            if busy { ProgressView() } else { Text(t("common.save", "Сохранить")).bold() }
                        }.frame(maxWidth: .infinity)
                    }
                    .disabled(busy ||
                              (title.trimmingCharacters(in: .whitespaces).isEmpty
                               && details.trimmingCharacters(in: .whitespaces).isEmpty))
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .dismissKeyboardOnTap()
            .navigationTitle(t("diary.composer.title", "Новая запись"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(t("common.cancel", "Отмена")) { dismiss() }
                }
            }
        }
    }
}
