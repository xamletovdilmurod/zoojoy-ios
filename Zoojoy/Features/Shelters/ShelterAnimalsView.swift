import SwiftUI

@MainActor
final class ShelterAnimalsViewModel: ObservableObject {
    @Published var animals: [Animal] = []
    @Published var loading = false
    @Published var error: String?
    @Published var actionError: String?
    @Published var query = ""
    @Published var filter: StatusFilter = .all
    @Published var selection: Set<Int> = []
    @Published var selecting = false
    @Published var busy = false

    enum StatusFilter: String, CaseIterable, Identifiable {
        case all, active, moderated, reserved, closed
        var id: String { rawValue }
        var label: String {
            switch self {
            case .all: return "Все"
            case .active: return "Активные"
            case .moderated: return "На модерации"
            case .reserved: return "Резерв"
            case .closed: return "Закрыто"
            }
        }
    }

    var filtered: [Animal] {
        let needle = query.trimmingCharacters(in: .whitespaces).lowercased()
        return animals.filter { a in
            let matchesFilter: Bool
            switch filter {
            case .all: matchesFilter = true
            case .closed: matchesFilter = a.status == "closed" || a.status == "draft"
            default: matchesFilter = a.status == filter.rawValue
            }
            guard matchesFilter else { return false }
            guard !needle.isEmpty else { return true }
            return "\(a.title) \(a.breed) \(a.species.label)".lowercased().contains(needle)
        }
    }

    func load() async {
        loading = true
        error = nil
        if animals.isEmpty, let cached: [Animal] = ResponseCache.shared.list(for: SheltersAPI.CacheKey.animals) {
            animals = cached
        }
        do {
            animals = try await APIClient.shared.requestListCached(
                "animals/", query: ["mine": "1"], cacheKey: SheltersAPI.CacheKey.animals)
        } catch {
            if animals.isEmpty { self.error = zjErrorMessage(error) }
        }
        loading = false
    }

    func bulk(_ action: AnimalsAPI.BulkAction) async {
        guard !selection.isEmpty else { return }
        let ids = Array(selection)
        let removed = animals.enumerated()
            .filter { selection.contains($0.element.id) }
            .map { (index: $0.offset, animal: $0.element) }
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
            animals.removeAll { selection.contains($0.id) }
            selection.removeAll()
            selecting = false
        }
        do {
            _ = try await AnimalsAPI.bulkAnimalAction(ids: ids, action: action)
        } catch {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                for entry in removed {
                    animals.insert(entry.animal, at: min(entry.index, animals.count))
                }
            }
            actionError = zjErrorMessage(error)
        }
    }
}

/// Shelter staff roster — every owned animal card with status filters,
/// search, long-press bulk select, and an add FAB. Mirrors
/// `app/(shelter)/animals/index.tsx`.
struct ShelterAnimalsView: View {
    @StateObject private var model = ShelterAnimalsViewModel()

    static func statusLabel(_ status: String) -> String {
        switch status {
        case "active": return "Активен"
        case "moderated": return "Модерация"
        case "reserved": return "Резерв"
        case "closed": return "Архив"
        case "draft": return "Черновик"
        default: return status
        }
    }

    static func statusColor(_ status: String) -> Color {
        switch status {
        case "active": return .green
        case "moderated": return .orange
        case "reserved": return .indigo
        default: return .secondary
        }
    }

    var body: some View {
        Group {
            if model.loading && model.animals.isEmpty {
                ScrollView { SkeletonList(count: 8, style: .card).padding(.top, 8) }
            } else if let error = model.error, model.animals.isEmpty {
                LoadFailureView(message: error) { Task { await model.load() } }
            } else {
                listContent
            }
        }
        .navigationTitle("Питомцы")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $model.query, prompt: "Поиск по имени, породе…")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if model.selecting {
                    Button("Готово") {
                        model.selecting = false
                        model.selection.removeAll()
                    }
                } else {
                    NavigationLink {
                        ShelterAnimalEditView(slug: nil)
                    } label: {
                        Label("Добавить", systemImage: "plus")
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if model.selecting && !model.selection.isEmpty {
                bulkBar
            }
        }
        .task { if model.animals.isEmpty { await model.load() } }
        .alert("Ошибка", isPresented: Binding(
            get: { model.actionError != nil },
            set: { if !$0 { model.actionError = nil } }
        )) { Button("OK", role: .cancel) {} } message: { Text(model.actionError ?? "") }
    }

    private var listContent: some View {
        List {
            filterStrip
                .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
                .listRowSeparator(.hidden)

            if model.filtered.isEmpty {
                ContentUnavailableView(
                    model.query.isEmpty && model.filter == .all ? "Пока нет питомцев" : "Ничего не найдено",
                    systemImage: "pawprint",
                    description: Text(model.query.isEmpty && model.filter == .all
                        ? "Опубликуйте первого, и он появится в каталоге Zoojoy."
                        : "Попробуйте другой запрос или фильтр."))
                .listRowSeparator(.hidden)
            } else {
                ForEach(model.filtered) { animal in
                    row(animal)
                }
            }
        }
        .listStyle(.plain)
        .refreshable { await model.load() }
    }

    private var filterStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(ShelterAnimalsViewModel.StatusFilter.allCases) { f in
                    Button {
                        withAnimation(.easeInOut(duration: 0.25)) { model.filter = f }
                    } label: {
                        Text(f.label)
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 12).padding(.vertical, 6)
                            .background(model.filter == f ? Color.accentColor : Color(.secondarySystemBackground),
                                        in: Capsule())
                            .foregroundStyle(model.filter == f ? .white : .primary)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func row(_ animal: Animal) -> some View {
        let body = HStack(spacing: 12) {
            if model.selecting {
                Image(systemName: model.selection.contains(animal.id) ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(model.selection.contains(animal.id) ? .indigo : .secondary)
            }
            PetAsyncImage(url: animal.imageURL, species: animal.species)
                .frame(width: 56, height: 56)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(animal.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text([animal.species.label, animal.breed].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            ShelterStatusPill(text: Self.statusLabel(animal.status), color: Self.statusColor(animal.status))
        }

        if model.selecting {
            Button {
                toggle(animal.id)
            } label: { body }
            .buttonStyle(.plain)
        } else {
            NavigationLink {
                ShelterAnimalEditView(slug: animal.slug)
            } label: { body }
            .swipeActions {
                Button {
                    model.selecting = true
                    model.selection.insert(animal.id)
                } label: {
                    Label("Выбрать", systemImage: "checkmark.circle")
                }
                .tint(.indigo)
            }
        }
    }

    private var bulkBar: some View {
        HStack(spacing: 12) {
            bulkButton("Опубликовать", "arrow.up.circle", .publish, .green)
            bulkButton("Снять", "eye.slash", .unpublish, .secondary)
            bulkButton("Архив", "archivebox", .archive, .secondary)
            bulkButton("Удалить", "trash", .delete, .red)
        }
        .padding()
        .background(.regularMaterial)
        .disabled(model.busy)
    }

    private func bulkButton(_ label: String, _ icon: String, _ action: AnimalsAPI.BulkAction, _ tint: Color) -> some View {
        Button {
            Task { await model.bulk(action) }
        } label: {
            VStack(spacing: 2) {
                Image(systemName: icon)
                Text(label).font(.caption2)
            }
            .frame(maxWidth: .infinity)
        }
        .foregroundStyle(tint)
    }

    private func toggle(_ id: Int) {
        if model.selection.contains(id) { model.selection.remove(id) }
        else { model.selection.insert(id) }
    }
}
