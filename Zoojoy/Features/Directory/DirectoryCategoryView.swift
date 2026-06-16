import SwiftUI

@MainActor
final class DirectoryCategoryViewModel: ObservableObject {
    @Published var entries: [DirectoryCard] = []
    @Published var loading = false
    @Published var error: String?
    @Published var city = ""
    @Published var q = ""

    let category: String
    private var task: Task<Void, Never>?

    init(category: String) { self.category = category }

    func load() async {
        loading = true
        error = nil
        // Instant paint from the cached base list — only when no filter is
        // active, so we don't show a stale full set under a typed query.
        if entries.isEmpty, city.isEmpty, q.isEmpty,
           let cached: [DirectoryCard] = ResponseCache.shared.list(
               for: DirectoryAPI.listCacheKey(category: category)) {
            entries = cached
        }
        do {
            entries = try await DirectoryAPI.list(
                category: category,
                city: city.isEmpty ? nil : city,
                q: q.isEmpty ? nil : q
            )
        } catch {
            if entries.isEmpty { self.error = zjErrorMessage(error) }
        }
        loading = false
    }

    /// Debounced reload as the user types into the search / city fields.
    func reloadDebounced() {
        task?.cancel()
        task = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard let self, !Task.isCancelled else { return }
            await self.load()
        }
    }
}

/// Entries within one directory category. Filterable by city + name.
/// Public entry point: `DirectoryCategoryView(category:)`.
struct DirectoryCategoryView: View {
    @StateObject private var model: DirectoryCategoryViewModel
    @Namespace private var heroNS

    init(category: String) {
        _model = StateObject(wrappedValue: DirectoryCategoryViewModel(category: category))
    }

    var body: some View {
        VStack(spacing: 0) {
            filters
            Divider()
            content
        }
        .navigationTitle(dirCategoryListTitle(model.category))
        .navigationBarTitleDisplayMode(.inline)
        .dismissKeyboardOnTap()
        .task { if model.entries.isEmpty { await model.load() } }
    }

    private var filters: some View {
        VStack(spacing: 8) {
            if !model.entries.isEmpty {
                Text("\(model.entries.count) \(pluralRu(model.entries.count, t("directory.entryOne", "запись"), t("directory.entryFew", "записи"), t("directory.entryMany", "записей")))")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").font(.system(size: 14)).foregroundStyle(Color.dirWarm)
                TextField(t("directory.searchByName", "Поиск по имени"), text: $model.q)
                    .font(.system(size: 14))
                    .autocorrectionDisabled()
                    .onChange(of: model.q) { _, _ in model.reloadDebounced() }
                if !model.q.isEmpty {
                    Button { model.q = ""; model.reloadDebounced() } label: {
                        Image(systemName: "xmark").font(.system(size: 13)).foregroundStyle(Color.dirWarm)
                    }
                }
            }
            .padding(.horizontal, 12).frame(height: 40)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.primary.opacity(0.08), lineWidth: 1))

            TextField(t("directory.cityOptional", "Город (необязательно)"), text: $model.city)
                .font(.system(size: 14))
                .autocorrectionDisabled()
                .onChange(of: model.city) { _, _ in model.reloadDebounced() }
                .padding(.horizontal, 12).frame(height: 40)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.primary.opacity(0.08), lineWidth: 1))
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
    }

    @ViewBuilder private var content: some View {
        if model.loading && model.entries.isEmpty {
            ScrollView {
                VStack(spacing: 12) {
                    ForEach(0..<6, id: \.self) { _ in dirCardSkeleton }
                }
                .padding(16)
                .shimmering()
            }
            .allowsHitTesting(false)
        } else if let error = model.error, model.entries.isEmpty {
            LoadFailureView(message: error) { Task { await model.load() } }
        } else if model.entries.isEmpty {
            VStack {
                Spacer()
                Text(t("directory.noResults", "По выбранным фильтрам ничего не найдено."))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
                Spacer()
            }
        } else {
            ScrollView {
                VStack(spacing: 12) {
                    ForEach(model.entries) { card in
                        NavigationLink {
                            DirectoryEntryView(slug: card.slug)
                                .zoomTarget(id: card.id, in: heroNS)
                        } label: {
                            DirectoryCardRow(card: card)
                        }
                        .buttonStyle(.plain)
                        .zoomSource(id: card.id, in: heroNS)
                    }
                }
                .padding(16)
                .padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.interactively)
            .refreshable { await model.load() }
        }
    }
}

/// One directory entry row — logo + name + ticks + city + description.
struct DirectoryCardRow: View {
    let card: DirectoryCard

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            DirLogo(url: card.logoUrl, initial: String(card.name.prefix(1)))

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(card.name)
                        .font(.system(size: 14, weight: .heavy))
                        .lineLimit(1)
                    if card.isVerified { DirVerifiedTick(size: 14) }
                    if card.isEmergency {
                        Text("24/7")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(Color.dirEmergency)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Color.dirEmergency.opacity(0.14), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                }
                Text("📍 \(card.city)")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                if !card.description.isEmpty {
                    Text(card.description)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .padding(.top, 1)
                }
            }

            Spacer(minLength: 4)
            Image(systemName: "chevron.right").font(.system(size: 14)).foregroundStyle(Color.dirWarm)
        }
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Color.dirCoral.opacity(0.12), lineWidth: 1))
    }
}
