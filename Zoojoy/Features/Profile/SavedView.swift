import SwiftUI

@MainActor
final class SavedViewModel: ObservableObject {
    @Published var animals: [Animal] = []
    @Published var loading = false
    @Published var error: String?
    @Published var species: SpeciesFilter = .all

    enum SpeciesFilter: String, CaseIterable, Identifiable {
        case all, cat, dog, other
        var id: String { rawValue }
        var label: String {
            switch self {
            case .all: return "Все"
            case .cat: return "Кошки"
            case .dog: return "Собаки"
            case .other: return "Другие"
            }
        }
    }

    var filtered: [Animal] {
        guard species != .all else { return animals }
        return animals.filter { $0.species.rawValue == species.rawValue }
    }

    func count(for f: SpeciesFilter) -> Int {
        f == .all ? animals.count : animals.filter { $0.species.rawValue == f.rawValue }.count
    }

    /// Cache key for the favourites grid. Saved animals are a per-user
    /// list, so a single stable key is fine.
    private static let cacheKey = "saved.list"

    func load() async {
        loading = true; error = nil
        if animals.isEmpty, let cached: [Animal] = ResponseCache.shared.list(for: Self.cacheKey) {
            animals = cached
        }
        do {
            animals = try await APIClient.shared.requestListCached("animals/saved/", cacheKey: Self.cacheKey)
        } catch {
            if animals.isEmpty { self.error = zjErrorMessage(error) }
        }
        loading = false
    }
}

/// Saved (favourite) animals grid. Reuses the shared `Animal` model and
/// `AnimalsAPI.fetchSaved()`. Mirrors RN `app/(app)/saved.tsx`.
struct SavedView: View {
    @StateObject private var model = SavedViewModel()
    @Namespace private var heroNS

    private let columns = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                header
                if !model.animals.isEmpty { filterChips }
                content
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 32)
        }
        .background(Color.zjGroupedBackground)
        .zjScreen()
        .navigationTitle(t("tabs.saved", "Избранное"))
        .navigationBarTitleDisplayMode(.inline)
        .task { await model.load() }
        .refreshable { await model.load() }
    }

    private var header: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(.white.opacity(0.2))
                .frame(width: 44, height: 44)
                .overlay(Image(systemName: "heart.fill").foregroundStyle(.white))
            VStack(alignment: .leading, spacing: 1) {
                Text(t("saved.headerEyebrow", "ИЗБРАННОЕ")).font(.system(size: 10.5, weight: .black)).tracking(1.4)
                    .foregroundStyle(.white.opacity(0.85))
                Text(t("saved.headerTitle", "Сохранённые") + (model.animals.isEmpty ? "" : " · \(model.animals.count)"))
                    .font(.title2.weight(.black)).foregroundStyle(.white)
            }
            Spacer()
        }
        .padding(16)
        .background(LinearGradient(colors: [profileCoralLight, profileCoral],
                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .padding(.top, 8)
    }

    @MainActor private func filterLabel(_ f: SavedViewModel.SpeciesFilter) -> String {
        switch f {
        case .all: return t("catalog.all", "Все")
        case .cat: return t("catalog.cats", "Кошки")
        case .dog: return t("catalog.dogs", "Собаки")
        case .other: return t("catalog.other", "Другие")
        }
    }

    private var filterChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(SavedViewModel.SpeciesFilter.allCases) { f in
                    let active = model.species == f
                    HStack(spacing: 6) {
                        Text(filterLabel(f)).font(.caption.weight(.bold))
                        Text("\(model.count(for: f))").font(.caption2.weight(.bold))
                            .foregroundStyle(active ? .white.opacity(0.85) : .secondary)
                    }
                    .foregroundStyle(active ? .white : .primary)
                    .padding(.horizontal, 13).padding(.vertical, 8)
                    .background(active ? profileCoral : Color.zjGroupedElevated, in: Capsule())
                    .contentShape(Capsule())
                    .onTapGesture {
                        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { model.species = f }
                    }
                }
            }
        }
    }

    @ViewBuilder private var content: some View {
        if model.loading && model.animals.isEmpty {
            savedGridSkeleton
        } else if let error = model.error, model.animals.isEmpty {
            LoadFailureView(message: error) { Task { await model.load() } }.frame(minHeight: 240)
        } else if model.animals.isEmpty {
            emptyState
        } else if model.filtered.isEmpty {
            ContentUnavailableView {
                Label(t("saved.noneMatchFilter", "Среди сохранённых нет таких"), systemImage: "line.3.horizontal.decrease.circle")
            } description: {
                Text(t("saved.removeFilterHint", "Снимите фильтр выше, чтобы увидеть всё."))
            }
            .frame(minHeight: 200)
        } else {
            LazyVGrid(columns: columns, spacing: 10) {
                ForEach(model.filtered) { animal in
                    RouterLink {
                        AnimalDetailView(slug: animal.slug)
                            .zoomTarget(id: animal.id, in: heroNS)
                    } label: {
                        SavedTile(animal: animal)
                    }
                    .buttonStyle(.plain)
                    .zoomSource(id: animal.id, in: heroNS)
                }
            }
        }
    }

    /// Cold-load 2-column tile grid placeholder (square image + name +
    /// city), matching the real saved grid so it swaps in without a shift.
    private var savedGridSkeleton: some View {
        LazyVGrid(columns: columns, spacing: 10) {
            ForEach(0..<6, id: \.self) { _ in
                VStack(alignment: .leading, spacing: 6) {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(profileSkeletonFill)
                        .frame(height: 124)
                    SkeletonBar(width: 100, height: 11)
                    SkeletonBar(width: 60, height: 9)
                }
                .padding(8)
                .background(Color.zjGroupedElevated,
                            in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
        }
        .shimmering()
        .accessibilityHidden(true)
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .fill(profileCoral.opacity(0.1))
                .frame(width: 80, height: 80)
                .overlay(Image(systemName: "heart").font(.largeTitle).foregroundStyle(profileCoral))
            Text(t("saved.emptyTitle", "Пока ничего не сохранено")).font(.headline)
            Text(t("saved.emptyBody", "Открывайте объявление и нажимайте на сердечко, чтобы вернуться к нему позже."))
                .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .padding(.vertical, 60)
    }
}

/// Compact 2-column saved tile — photo + listing-type chip + name + city.
private struct SavedTile: View {
    let animal: Animal

    private var tint: Color {
        switch animal.listingType {
        case .free: return .green
        case .adoption: return profileCoral
        case .sale: return profileViolet
        }
    }

    @MainActor private var tintLabel: String {
        switch animal.listingType {
        case .free: return t("animalCard.free", "БЕСПЛАТНО")
        case .adoption: return t("animalCard.adoption", "В ДОБРЫЕ РУКИ")
        case .sale: return animal.price.map { "\(rubFormat($0)) " + t("common.sum", "сум") } ?? t("saved.tileSale", "ПРОДАЖА")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .bottomLeading) {
                PetAsyncImage(url: animal.imageURL, species: animal.species)
                    .aspectRatio(4 / 3, contentMode: .fill)
                    .frame(maxWidth: .infinity)
                    .frame(height: 124)
                    .clipped()
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                Text(tintLabel)
                    .font(.system(size: 8.5, weight: .black)).tracking(0.3)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6).padding(.vertical, 3)
                    .background(tint, in: Capsule())
                    .padding(7)
            }
            .overlay(alignment: .topTrailing) {
                Image(systemName: "heart.fill")
                    .font(.system(size: 10)).foregroundStyle(.white)
                    .padding(5)
                    .background(.black.opacity(0.45), in: Circle())
                    .padding(7)
            }
            Text(animal.title).font(.caption.weight(.heavy)).lineLimit(1)
            Text((animal.city.isEmpty ? "—" : animal.city) + (animal.breed.isEmpty ? "" : " · \(animal.breed)"))
                .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
        }
        .padding(8)
        .background(Color.zjGroupedElevated,
                    in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}
