import SwiftUI

@MainActor
final class AnimalsViewModel: ObservableObject {
    @Published var animals: [Animal] = []
    @Published var loading = false
    @Published var error: String?

    private let api = APIClient.shared

    func load() async {
        loading = true
        error = nil
        do {
            let page: Paginated<Animal> = try await api.request("animals/", query: ["page": "1"])
            animals = page.results
        } catch {
            self.error = (error as? APIError)?.errorDescription ?? error.localizedDescription
        }
        loading = false
    }
}

struct AnimalsListView: View {
    @StateObject private var model = AnimalsViewModel()

    var body: some View {
        NavigationStack {
            Group {
                if model.loading && model.animals.isEmpty {
                    ProgressView("Загрузка…")
                } else if let error = model.error, model.animals.isEmpty {
                    ContentUnavailableView {
                        Label("Не удалось загрузить", systemImage: "wifi.exclamationmark")
                    } description: {
                        Text(error)
                    } actions: {
                        Button("Повторить") { Task { await model.load() } }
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
            .navigationTitle("Питомцы")
        }
        .task { if model.animals.isEmpty { await model.load() } }
    }
}

struct AnimalRow: View {
    let animal: Animal

    var body: some View {
        HStack(spacing: 12) {
            AsyncImage(url: animal.imageURL) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                ZStack {
                    Color(.secondarySystemBackground)
                    Image(systemName: animal.species == .cat ? "cat.fill" : "dog.fill")
                        .foregroundStyle(.secondary)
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
                    Text("\(Int(price)) сум")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.tint)
                } else if animal.listingType == .free {
                    Text("Бесплатно")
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
