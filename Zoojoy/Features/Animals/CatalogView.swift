import SwiftUI

@MainActor
final class CatalogViewModel: ObservableObject {
    @Published var animals: [Animal] = []
    @Published var count = 0
    @Published var loading = false
    @Published var error: String?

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

    func load() async {
        loading = true; error = nil
        if animals.isEmpty, isDefaultView, let cached: [Animal] = ResponseCache.shared.list(for: cacheKey) {
            animals = cached
        }
        do {
            let page = try await AnimalsAPI.fetchAnimals(.init(
                species: species,
                city: city.isEmpty ? nil : city,
                listingType: listingType,
                status: status,
                q: query.isEmpty ? nil : query
            ))
            animals = page.results
            count = page.count
            if isDefaultView, let bytes = try? Self.cacheEncoder.encode(page.results) {
                ResponseCache.shared.store(bytes, for: cacheKey)
            }
        } catch { if animals.isEmpty { self.error = zjErrorMessage(error) } }
        loading = false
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

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                speciesChips
                Group {
                    if model.animals.isEmpty && model.loading {
                        ScrollView { SkeletonList(count: 8, style: .card) }
                    } else if let error = model.error, model.animals.isEmpty {
                        LoadFailureView(message: error) { Task { await model.load() } }
                    } else if model.animals.isEmpty {
                        ContentUnavailableView {
                            Label("Ничего не найдено", systemImage: "magnifyingglass")
                        } description: {
                            Text("Попробуйте изменить фильтры")
                        } actions: {
                            if model.activeFilterCount > 0 {
                                Button("Сбросить фильтры") {
                                    model.clearAll(); Task { await model.load() }
                                }
                            }
                        }
                    } else {
                        List(model.animals) { animal in
                            NavigationLink {
                                AnimalDetailView(slug: animal.slug)
                                    .zoomTarget(id: animal.id, in: heroNS)
                            } label: {
                                AnimalRow(animal: animal)
                            }
                            .zoomSource(id: animal.id, in: heroNS)
                        }
                        .listStyle(.plain)
                        .refreshable { await model.load() }
                    }
                }
            }
            .navigationTitle("Каталог")
            .searchable(text: $model.query, prompt: "Поиск по породе, городу…")
            .onSubmit(of: .search) { Task { await model.load() } }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { filterSheet = true } label: {
                        Label("Фильтр", systemImage: model.activeFilterCount > 0
                              ? "line.3.horizontal.decrease.circle.fill"
                              : "line.3.horizontal.decrease.circle")
                    }
                }
            }
            .sheet(isPresented: $filterSheet) {
                CatalogFilterSheet(model: model)
            }
        }
        .task { if model.animals.isEmpty { await model.load() } }
    }

    private static let speciesOptions: [(key: String?, label: String, symbol: String)] = [
        (nil, "Все", "square.grid.2x2"),
        ("cat", "Кошки", "cat"),
        ("dog", "Собаки", "dog"),
        ("other", "Другие", "ellipsis"),
    ]

    private var speciesChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Self.speciesOptions, id: \.label) { opt in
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
                            .background(selected ? AnyShapeStyle(.tint)
                                        : AnyShapeStyle(Color(.secondarySystemBackground)),
                                        in: Capsule())
                            .foregroundStyle(selected ? .white : .primary)
                    }
                    .buttonStyle(.plain)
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
                Section("Статус") {
                    Picker("Статус", selection: $model.status) {
                        Text("Доступные").tag("active")
                        Text("Архив").tag("closed")
                        Text("Все").tag("all")
                    }.pickerStyle(.segmented)
                }
                Section("Вид") {
                    Picker("Вид", selection: $model.species) {
                        Text("Все виды").tag(String?.none)
                        Text("Кошки").tag(String?.some("cat"))
                        Text("Собаки").tag(String?.some("dog"))
                        Text("Другие").tag(String?.some("other"))
                    }
                }
                Section("Тип объявления") {
                    Picker("Тип", selection: $model.listingType) {
                        Text("Любой").tag(String?.none)
                        Text("Усыновление").tag(String?.some("adoption"))
                        Text("Бесплатно").tag(String?.some("free"))
                        Text("Продажа").tag(String?.some("sale"))
                    }
                }
                Section("Город") {
                    TextField("Ташкент · Самарканд…", text: $model.city)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Фильтры")
            .navigationBarTitleDisplayMode(.inline)
            .dismissKeyboardOnTap()
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Сбросить все") { model.clearAll() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Показать\(model.count > 0 ? " (\(model.count))" : "")") {
                        dismiss(); Task { await model.load() }
                    }.bold()
                }
            }
        }
    }
}
