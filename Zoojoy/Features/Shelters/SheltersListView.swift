import SwiftUI

@MainActor
final class SheltersListViewModel: ObservableObject {
    @Published var shelters: [Shelter] = []
    @Published var loading = false
    @Published var error: String?
    @Published var query = ""

    /// Case-fold substring filter on name + city — the API exposes no
    /// search param and the dataset is small. Mirrors the RN client filter.
    var filtered: [Shelter] {
        let needle = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !needle.isEmpty else { return shelters }
        return shelters.filter {
            "\($0.name) \($0.city)".lowercased().contains(needle)
        }
    }

    func load() async {
        loading = true
        error = nil
        if shelters.isEmpty, let cached: [Shelter] = ResponseCache.shared.list(for: SheltersAPI.CacheKey.shelters) {
            shelters = cached
        }
        do {
            shelters = try await SheltersAPI.listShelters()
        } catch {
            if shelters.isEmpty { self.error = zjErrorMessage(error) }
        }
        loading = false
    }
}

struct SheltersListView: View {
    @StateObject private var model = SheltersListViewModel()

    var body: some View {
        NavigationStack {
            Group {
                if model.loading && model.shelters.isEmpty {
                    ScrollView { SkeletonList(count: 6, style: .card).padding(.top, 8) }
                } else if let error = model.error, model.shelters.isEmpty {
                    LoadFailureView(message: error) { Task { await model.load() } }
                } else {
                    listContent
                }
            }
            .navigationTitle(t("shelters.title", "Приюты"))
            .searchable(text: $model.query, prompt: t("shelters.search", "Поиск приюта"))
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink {
                        SheltersMapView()
                    } label: {
                        Label(t("shelters.mapButton", "Карта"), systemImage: "map")
                    }
                }
            }
        }
        .task { if model.shelters.isEmpty { await model.load() } }
    }

    private var listContent: some View {
        List {
            if model.filtered.isEmpty {
                ContentUnavailableView(
                    model.query.isEmpty ? t("shelters.empty", "Приютов пока нет") : t("catalog.nothingFound", "Ничего не найдено"),
                    systemImage: "house",
                    description: Text(model.query.isEmpty
                        ? t("shelters.emptyHint", "Приюты появятся здесь, как только они присоединятся.")
                        : t("shelters.searchNoResultHint", "Попробуйте другой запрос."))
                )
                .listRowSeparator(.hidden)
            } else {
                ForEach(model.filtered) { shelter in
                    NavigationLink {
                        ShelterView(slug: shelter.slug)
                    } label: {
                        SheltersListRow(shelter: shelter)
                    }
                }
            }
        }
        .listStyle(.plain)
        .refreshable { await model.load() }
    }
}

struct SheltersListRow: View {
    let shelter: Shelter

    var body: some View {
        HStack(spacing: 12) {
            PetAsyncImage(url: shelter.coverURL ?? shelter.logoURL)
                .frame(width: 64, height: 64)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay {
                    if shelter.coverURL == nil && shelter.logoURL == nil {
                        Image(systemName: "house.fill").foregroundStyle(.secondary)
                    }
                }

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(shelter.name)
                        .font(.headline)
                        .lineLimit(1)
                    if shelter.isVerified {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.caption)
                            .foregroundStyle(.blue)
                    }
                }
                Text(shelter.description.isEmpty
                     ? "\(shelter.city) · \(animalsLine)"
                     : shelter.description)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                HStack(spacing: 8) {
                    Label(shelter.city, systemImage: "mappin.and.ellipse")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if let rating = shelter.rating, rating > 0 {
                        Label(String(format: "%.1f", rating), systemImage: "star.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.orange)
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }

    private var animalsLine: String {
        "\(shelter.animalsCount) " + pluralRu(shelter.animalsCount, "питомец", "питомца", "питомцев")
    }
}
