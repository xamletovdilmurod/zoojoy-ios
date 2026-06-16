import SwiftUI

@MainActor
final class MyAnimalsViewModel: ObservableObject {
    @Published var animals: [Animal] = []
    @Published var loading = false
    @Published var error: String?

    private let cacheKey = "animals.mine"

    func load() async {
        withAnimation(.easeInOut(duration: 0.25)) { loading = true; error = nil }
        if animals.isEmpty, let cached: [Animal] = ResponseCache.shared.list(for: cacheKey) {
            withAnimation(.easeInOut(duration: 0.25)) { animals = cached }
        }
        do {
            // Share the envelope-safe + per-row-defensive list path the
            // catalog uses. It caches the RAW server bytes, so a cache
            // read decodes through the exact same global decoder as the
            // network read — no separate encoder whose date/key format
            // could drift from `APIClient.decoder` and silently drop
            // every row on the cached paint.
            let fetched: [Animal] = try await APIClient.shared.requestListCached(
                "animals/", query: ["mine": "1"], cacheKey: cacheKey)
            withAnimation(.easeInOut(duration: 0.25)) { animals = fetched }
        } catch { if animals.isEmpty { withAnimation(.easeInOut(duration: 0.25)) { self.error = zjErrorMessage(error) } } }
        withAnimation(.easeInOut(duration: 0.25)) { loading = false }
    }
}

/// Public entry point — listings the current user has posted.
struct MyAnimalsView: View {
    @StateObject private var model = MyAnimalsViewModel()
    @State private var showNew = false
    @Namespace private var heroNS

    var body: some View {
        NavigationStack {
            Group {
                if model.animals.isEmpty && model.loading {
                    ScrollView { SkeletonList(count: 6, style: .card) }
                        .transition(.opacity)
                } else if let error = model.error, model.animals.isEmpty {
                    LoadFailureView(message: error) { Task { await model.load() } }
                        .transition(.opacity)
                } else if model.animals.isEmpty {
                    ContentUnavailableView {
                        Label(t("myAnimals.emptyTitle", "У вас пока нет объявлений"), systemImage: "square.stack.3d.up")
                    } description: {
                        Text(t("myAnimals.emptyDescription", "Опубликуйте питомца, и потенциальные хозяева увидят его в каталоге."))
                    } actions: {
                        Button(t("myAnimals.createListing", "Создать объявление")) { showNew = true }
                            .buttonStyle(.borderedProminent)
                    }
                    .transition(.opacity)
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
                    .transition(.opacity)
                }
            }
            .navigationTitle(t("profileOwner.rowMyListings", "Мои объявления"))
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showNew = true } label: { Image(systemName: "plus") }
                }
            }
            .sheet(isPresented: $showNew, onDismiss: { Task { await model.load() } }) {
                NewAnimalView()
            }
        }
        .task { await model.load() }
    }
}
