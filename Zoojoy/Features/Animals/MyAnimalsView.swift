import SwiftUI

@MainActor
final class MyAnimalsViewModel: ObservableObject {
    @Published var animals: [Animal] = []
    @Published var loading = false
    @Published var error: String?

    private let cacheKey = "animals.mine"

    func load() async {
        loading = true; error = nil
        if animals.isEmpty, let cached: [Animal] = ResponseCache.shared.list(for: cacheKey) {
            animals = cached
        }
        do {
            // Share the envelope-safe + per-row-defensive list path the
            // catalog uses. It caches the RAW server bytes, so a cache
            // read decodes through the exact same global decoder as the
            // network read — no separate encoder whose date/key format
            // could drift from `APIClient.decoder` and silently drop
            // every row on the cached paint.
            animals = try await APIClient.shared.requestListCached(
                "animals/", query: ["mine": "1"], cacheKey: cacheKey)
        } catch { if animals.isEmpty { self.error = zjErrorMessage(error) } }
        loading = false
    }
}

/// Public entry point — listings the current user has posted.
struct MyAnimalsView: View {
    @StateObject private var model = MyAnimalsViewModel()
    @State private var showNew = false

    var body: some View {
        NavigationStack {
            Group {
                if model.animals.isEmpty && model.loading {
                    ScrollView { SkeletonList(count: 6, style: .card) }
                } else if let error = model.error, model.animals.isEmpty {
                    LoadFailureView(message: error) { Task { await model.load() } }
                } else if model.animals.isEmpty {
                    ContentUnavailableView {
                        Label("Объявлений пока нет", systemImage: "square.stack.3d.up")
                    } description: {
                        Text("Опубликуйте питомца, и потенциальные хозяева увидят его в каталоге.")
                    } actions: {
                        Button("Создать объявление") { showNew = true }
                            .buttonStyle(.borderedProminent)
                    }
                } else {
                    List(model.animals) { animal in
                        NavigationLink {
                            AnimalDetailView(slug: animal.slug)
                        } label: {
                            AnimalRow(animal: animal)
                        }
                    }
                    .listStyle(.plain)
                    .refreshable { await model.load() }
                }
            }
            .navigationTitle("Мои объявления")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showNew = true } label: { Image(systemName: "plus") }
                }
            }
            .sheet(isPresented: $showNew, onDismiss: { Task { await model.load() } }) {
                NewAnimalView()
            }
        }
        .task { if model.animals.isEmpty { await model.load() } }
    }
}
