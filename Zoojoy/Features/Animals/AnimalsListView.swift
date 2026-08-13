import SwiftUI

@MainActor
final class AnimalsViewModel: ObservableObject {
    @Published var animals: [Animal] = []
    @Published var loading = false
    @Published var error: String?

    private let cacheKey = "animals.feed"

    func load() async {
        loading = true
        error = nil
        if animals.isEmpty, let cached: [Animal] = ResponseCache.shared.list(for: cacheKey) {
            animals = cached
        }
        do {
            animals = try await APIClient.shared.requestListCached(
                "animals/", query: ["page": "1"], cacheKey: cacheKey)
        } catch {
            if animals.isEmpty { self.error = zjErrorMessage(error) }
        }
        loading = false
    }
}

struct AnimalsListView: View {
    @StateObject private var model = AnimalsViewModel()

    var body: some View {
        NavigationStack {
            Group {
                if model.animals.isEmpty && model.loading {
                    ScrollView { SkeletonList(count: 8, style: .card) }
                } else if let error = model.error, model.animals.isEmpty {
                    LoadFailureView(message: error) { Task { await model.load() } }
                } else if model.animals.isEmpty {
                    ContentUnavailableView(t("animals.empty", "Пока ничего нет"), systemImage: "pawprint")
                } else {
                    List(model.animals) { animal in
                        NavigationLink {
                            AnimalDetailView(slug: animal.slug)
                        } label: {
                            AnimalRow(animal: animal)
                        }
                        .zjRow()
                    }
                    .listStyle(.plain)
                    .refreshable { await model.load() }
                }
            }
            .zjScreen()
            .navigationTitle(t("animals.title", "Питомцы"))
        }
        .task { if model.animals.isEmpty { await model.load() } }
    }
}

struct AnimalRow: View {
    let animal: Animal

    var body: some View {
        HStack(spacing: 12) {
            AsyncImage(url: animal.imageURL,
                       transaction: Transaction(animation: .easeInOut(duration: 0.28))) { phase in
                if let image = phase.image {
                    image.resizable().scaledToFill()
                } else {
                    ZStack {
                        Color.zjElevated
                        Image(systemName: animal.species == .cat ? "cat.fill" : "dog.fill")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .frame(width: 72, height: 72)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

            VStack(alignment: .leading, spacing: 4) {
                Text(animal.title)
                    .font(.headline)
                    .lineLimit(1)
                Text(animal.subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if animal.listingType == .sale, let price = animal.price {
                    Text("\(Int(price)) \(t("common.sum", "сум"))")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.tint)
                } else if animal.listingType == .free {
                    Text(t("catalog.free", "Бесплатно"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.green)
                }
            }
            Spacer()
            if animal.isSaved {
                Image(systemName: "heart.fill").foregroundStyle(.pink)
            }
        }
        .padding(.vertical, 4)
    }
}
