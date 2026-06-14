import SwiftUI

@MainActor
final class MyAnimalsViewModel: ObservableObject {
    @Published var animals: [Animal] = []
    @Published var loading = false
    @Published var error: String?

    func load() async {
        loading = true; error = nil
        do { animals = try await AnimalsAPI.fetchMyAnimals().results }
        catch { self.error = zjErrorMessage(error) }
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
                if model.loading && model.animals.isEmpty {
                    ProgressView("Загрузка…")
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
