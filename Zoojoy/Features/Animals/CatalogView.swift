import SwiftUI

@MainActor
final class CatalogViewModel: ObservableObject {
    @Published var animals: [Animal] = []
    @Published var count = 0
    @Published var loading = false
    @Published var loadingMore = false
    @Published var error: String?
    /// Next page to request; reset on every fresh load/filter change.
    private var currentPage = 1
    private var reachedEnd = false
    /// Debounce handles so each keystroke / filter toggle coalesces into a
    /// single request instead of firing one per change.
    private var searchTask: Task<Void, Never>?
    private var countTask: Task<Void, Never>?

    @Published var query = ""
    @Published var species: String?
    @Published var listingType: String?
    @Published var status = "active"
    @Published var city = ""

    /// Only the no-filter / no-search default view is cached, so a cold
    /// open paints instantly; filtered/searched results aren't persisted.
    private let cacheKey = "animals.catalog"
    private var isDefaultView: Bool {
        species == nil && listingType == nil && status == "active"
            && city.isEmpty && query.isEmpty
    }

    var activeFilterCount: Int {
        (species != nil ? 1 : 0) + (listingType != nil ? 1 : 0)
            + (status != "active" ? 1 : 0) + (city.isEmpty ? 0 : 1)
    }

    private func filters(page: Int) -> AnimalsAPI.AnimalFilters {
        .init(species: species,
              city: city.isEmpty ? nil : city,
              listingType: listingType,
              status: status,
              q: query.isEmpty ? nil : query,
              page: page)
    }

    /// Fresh load (cold open / filter change / pull-to-refresh): resets to
    /// page 1.
    func load() async {
        loading = true; error = nil
        currentPage = 1; reachedEnd = false
        if animals.isEmpty, isDefaultView, let cached: [Animal] = ResponseCache.shared.list(for: cacheKey) {
            animals = cached
        }
        do {
            let page = try await AnimalsAPI.fetchAnimals(filters(page: 1))
            animals = page.results
            count = page.count
            reachedEnd = page.results.isEmpty || animals.count >= count
            if isDefaultView, let bytes = try? Self.cacheEncoder.encode(page.results) {
                ResponseCache.shared.store(bytes, for: cacheKey)
            }
        } catch { if animals.isEmpty { self.error = zjErrorMessage(error) } }
        loading = false
    }

    /// Infinite scroll — pulls the NEXT page and appends, until every listing
    /// (`count`) is loaded. Without this the catalog only ever showed page 1,
    /// so older listings never appeared.
    func loadMore() async {
        guard !loading, !loadingMore, !reachedEnd, animals.count < count else { return }
        loadingMore = true
        let next = currentPage + 1
        do {
            let page = try await AnimalsAPI.fetchAnimals(filters(page: next))
            if page.results.isEmpty {
                reachedEnd = true
            } else {
                let seen = Set(animals.map(\.id))
                animals += page.results.filter { !seen.contains($0.id) }
                currentPage = next
                if animals.count >= count { reachedEnd = true }
            }
        } catch { /* keep what we have; scrolling again retries */ }
        loadingMore = false
    }

    /// Live search: debounce keystrokes, then reload. Also fires when the
    /// search field's × (or Cancel) clears the text, so clearing resets the
    /// results instead of leaving a stale "Ничего не найдено".
    func searchChanged() {
        searchTask?.cancel()
        searchTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 350_000_000)
            if Task.isCancelled { return }
            await self?.load()
        }
    }

    /// Live count for the filter sheet's "Показать (N)" button: fetch page 1
    /// with the current filters and update only `count`, without disturbing
    /// the list behind the sheet. Debounced for the city text field.
    func refreshCount() {
        countTask?.cancel()
        countTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 300_000_000)
            if Task.isCancelled { return }
            guard let self else { return }
            if let page = try? await AnimalsAPI.fetchAnimals(self.filters(page: 1)) {
                self.count = page.count
            }
        }
    }

    func clearAll() {
        species = nil; listingType = nil; status = "active"; city = ""; query = ""
    }

    /// Snake-case + ISO date encoder so cached rows decode losslessly
    /// through the global `convertFromSnakeCase` decoder.
    static let cacheEncoder: JSONEncoder = {
        let e = JSONEncoder()
        e.keyEncodingStrategy = .convertToSnakeCase
        e.dateEncodingStrategy = .iso8601
        return e
    }()
}

/// Public entry point for the searchable catalog of listings.
struct CatalogView: View {
    @StateObject private var model = CatalogViewModel()
    @State private var filterSheet = false
    @Namespace private var heroNS
    @Namespace private var chipNS

    var body: some View {
            VStack(spacing: 0) {
                speciesChips
                Group {
                    if model.animals.isEmpty && model.loading {
                        ScrollView { SkeletonList(count: 8, style: .card) }
                    } else if let error = model.error, model.animals.isEmpty {
                        LoadFailureView(message: error) { Task { await model.load() } }
                    } else if model.animals.isEmpty {
                        ContentUnavailableView {
                            Label(t("catalog.nothingFound", "Ничего не найдено"), systemImage: "magnifyingglass")
                        } description: {
                            Text(t("catalog.tryChangeFilters", "Попробуйте изменить фильтры"))
                        } actions: {
                            if model.activeFilterCount > 0 {
                                Button(t("catalog.resetFilters", "Сбросить фильтры")) {
                                    model.clearAll(); Task { await model.load() }
                                }
                            }
                        }
                    } else {
                        List {
                            ForEach(model.animals) { animal in
                                RouterLink {
                                    AnimalDetailView(slug: animal.slug)
                                } label: {
                                    AnimalRow(animal: animal)
                                }
                                .zoomSource(id: animal.id, in: heroNS)
                                .zjRow()
                                .onAppear {
                                    // Reached the last loaded row → pull the next page.
                                    if animal.id == model.animals.last?.id {
                                        Task { await model.loadMore() }
                                    }
                                }
                            }
                            if model.loadingMore {
                                HStack { Spacer(); ProgressView(); Spacer() }
                                    .padding(.vertical, 12)
                                    .zjRow()
                            }
                        }
                        .listStyle(.plain)
                        .refreshable { await model.load() }
                        .animation(.spring(response: 0.4, dampingFraction: 0.9), value: model.animals.map(\.id))
                    }
                }
            }
            .zjScreen()
            .navigationTitle(t("tabs.catalog", "Каталог"))
            .searchable(text: $model.query, prompt: t("catalog.searchPrompt", "Поиск по породе, городу…"))
            .onChange(of: model.query) { model.searchChanged() }
            .onSubmit(of: .search) { Task { await model.load() } }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { filterSheet = true } label: {
                        Label(t("catalog.filter", "Фильтр"), systemImage: model.activeFilterCount > 0
                              ? "line.3.horizontal.decrease.circle.fill"
                              : "line.3.horizontal.decrease.circle")
                    }
                }
            }
            .sheet(isPresented: $filterSheet) {
                CatalogFilterSheet(model: model)
                    .environment(\.router, nil)
            }
            .task { if model.animals.isEmpty { await model.load() } }
    }

    private var speciesOptions: [(key: String?, label: String, symbol: String)] {
        [
            (nil, t("catalog.all", "Все"), "square.grid.2x2"),
            ("cat", t("catalog.cats", "Кошки"), "cat"),
            ("dog", t("catalog.dogs", "Собаки"), "dog"),
            ("other", t("catalog.other", "Другие"), "ellipsis"),
        ]
    }

    private var speciesChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(speciesOptions, id: \.label) { opt in
                    let selected = model.species == opt.key
                    Button {
                        withAnimation(.easeInOut(duration: 0.25)) {
                            model.species = opt.key
                        }
                        Task { await model.load() }
                    } label: {
                        Label(opt.label, systemImage: opt.symbol)
                            .font(.caption.bold())
                            .padding(.horizontal, 14).padding(.vertical, 8)
                            .background {
                                ZStack {
                                    Capsule().fill(Color.zjElevated)
                                    if selected {
                                        Capsule().fill(AnyShapeStyle(.tint))
                                            .matchedGeometryEffect(id: "speciesPill", in: chipNS)
                                    }
                                }
                            }
                            .foregroundStyle(selected ? .white : .primary)
                    }
                    .pressable()
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
        }
    }
}

private struct CatalogFilterSheet: View {
    @ObservedObject var model: CatalogViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section(t("catalog.status", "Статус")) {
                    Picker(t("catalog.status", "Статус"), selection: $model.status) {
                        Text(t("catalog.available", "Доступные")).tag("active")
                        Text(t("catalog.archive", "Архив")).tag("closed")
                        Text(t("catalog.all", "Все")).tag("all")
                    }.pickerStyle(.segmented)
                }
                Section(t("catalog.species", "Вид")) {
                    Picker(t("catalog.species", "Вид"), selection: $model.species) {
                        Text(t("catalog.allSpecies", "Все виды")).tag(String?.none)
                        Text(t("catalog.cats", "Кошки")).tag(String?.some("cat"))
                        Text(t("catalog.dogs", "Собаки")).tag(String?.some("dog"))
                        Text(t("catalog.other", "Другие")).tag(String?.some("other"))
                    }
                }
                Section(t("create.listingLabel", "Тип объявления")) {
                    Picker(t("catalog.type", "Тип"), selection: $model.listingType) {
                        Text(t("catalog.any", "Любой")).tag(String?.none)
                        Text(t("catalog.adoption", "Усыновление")).tag(String?.some("adoption"))
                        Text(t("catalog.free", "Бесплатно")).tag(String?.some("free"))
                        Text(t("catalog.sale", "Продажа")).tag(String?.some("sale"))
                    }
                }
                Section(t("create.cityLabel", "Город")) {
                    TextField(t("catalog.cityPlaceholder", "Ташкент · Самарканд…"), text: $model.city)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(t("catalog.filters", "Фильтры"))
            .navigationBarTitleDisplayMode(.inline)
            .dismissKeyboardOnTap()
            .onChange(of: model.status) { model.refreshCount() }
            .onChange(of: model.species) { model.refreshCount() }
            .onChange(of: model.listingType) { model.refreshCount() }
            .onChange(of: model.city) { model.refreshCount() }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(t("catalog.resetAll", "Сбросить все")) { model.clearAll() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("\(t("catalog.show", "Показать"))\(model.count > 0 ? " (\(model.count))" : "")") {
                        dismiss(); Task { await model.load() }
                    }.bold()
                }
            }
        }
    }
}
