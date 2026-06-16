import SwiftUI

@MainActor
final class SearchViewModel: ObservableObject {
    @Published var query = ""
    @Published var results = SearchResults()
    @Published var fetching = false
    @Published var error: String?

    private var task: Task<Void, Never>?

    /// Russian labels for directory categories (RN `CAT_LABELS`).
    static let categoryLabels: [String: String] = [
        "vet": "Ветеринария", "ngo": "ННО / сообщество", "boarding": "Передержка / отель",
        "grooming": "Грумминг", "vet_store": "Вет-магазин", "vet_pharmacy": "Вет-аптека",
        "transport": "Перевозка", "channel": "Канал / группа", "pet_friendly": "Pet-friendly",
    ]

    /// Debounce so we don't fire a request on every keystroke (RN 300ms).
    func queryChanged() {
        task?.cancel()
        let q = query.trimmingCharacters(in: .whitespaces)
        guard q.count >= 2 else {
            results = SearchResults()
            fetching = false
            return
        }
        task = Task {
            try? await Task.sleep(nanoseconds: 300_000_000)
            if Task.isCancelled { return }
            await run(q)
        }
    }

    private func run(_ q: String) async {
        fetching = true
        error = nil
        do {
            let r = try await SearchAPI.globalSearch(q: q)
            if !Task.isCancelled { results = r }
        } catch {
            if !Task.isCancelled { self.error = zjErrorMessage(error) }
        }
        fetching = false
    }

    func categoryLabel(_ raw: String) -> String {
        Self.categoryLabels[raw] ?? raw
    }
}

/// Global search — one bar to find a shelter, vet, shop, vet-pharmacy,
/// or contact by name. Debounced query hits /search/ and renders two
/// grouped sections (Приюты / Справочник).
struct SearchView: View {
    @StateObject private var model = SearchViewModel()
    @FocusState private var searchFocused: Bool

    private var trimmed: String { model.query.trimmingCharacters(in: .whitespaces) }
    private var showHint: Bool { trimmed.count < 2 }
    private var nothing: Bool {
        trimmed.count >= 2 && !model.fetching && model.results.isEmpty && model.error == nil
    }

    var body: some View {
        NavigationStack {
            List {
                if showHint {
                    hint
                } else if let error = model.error, model.results.isEmpty {
                    Section { LoadFailureView(message: error) { model.queryChanged() } }
                } else if model.fetching && model.results.isEmpty {
                    Section {
                        SkeletonList(count: 6, style: .row)
                            .listRowInsets(.init(top: 4, leading: 0, bottom: 4, trailing: 0))
                            .listRowBackground(Color.clear)
                    }
                } else if nothing {
                    nothingFound
                } else {
                    if !model.results.shelters.isEmpty {
                        Section(t("profile.shelters", "Приюты")) {
                            ForEach(model.results.shelters) { s in
                                NavigationLink {
                                    ShelterView(slug: s.slug)
                                } label: {
                                    SocResultRow(logoURL: s.logoURL, symbol: "house.fill",
                                                 title: s.name, subtitle: s.city)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    if !model.results.listings.isEmpty {
                        Section(t("home.directoryTitle", "Справочник")) {
                            ForEach(model.results.listings) { l in
                                NavigationLink {
                                    DirectoryEntryView(slug: l.slug)
                                } label: {
                                    SocResultRow(
                                        logoURL: l.logoURL, symbol: "mappin.and.ellipse",
                                        title: l.name,
                                        subtitle: l.city.isEmpty
                                            ? model.categoryLabel(l.category)
                                            : "\(model.categoryLabel(l.category)) · \(l.city)")
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle(t("search.title", "Поиск"))
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $model.query, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: t("search.prompt", "Приют, ветеринар, магазин…"))
            .onChange(of: model.query) { _, _ in model.queryChanged() }
        }
    }

    private var hint: some View {
        Section {
            VStack(spacing: 12) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 40))
                    .foregroundStyle(.tertiary)
                Text(t("search.hint", "Введите название — найдём приют, ветеринара, магазин или контакт."))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 40)
            .listRowBackground(Color.clear)
        }
    }

    private var nothingFound: some View {
        Section {
            ContentUnavailableView {
                Label(t("catalog.nothingFound", "Ничего не найдено"), systemImage: "face.dashed")
            } description: {
                Text(t("search.tryAnotherName", "Попробуйте другое название."))
            }
            .listRowBackground(Color.clear)
        }
    }
}
