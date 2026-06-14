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
            let rows = try await AnimalsAPI.fetchMyAnimals().results
            animals = rows
            if let bytes = try? CatalogViewModel.cacheEncoder.encode(rows) {
                ResponseCache.shared.store(bytes, for: cacheKey)
            }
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
