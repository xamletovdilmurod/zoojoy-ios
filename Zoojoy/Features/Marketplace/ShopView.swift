import SwiftUI

@MainActor
final class ShopViewModel: ObservableObject {
    @Published var products: [ProductCard] = []
    @Published var total = 0
    @Published var animalType = ""
    @Published var loading = false
    @Published var error: String?

    private var cacheKey: String { "marketplace.products.\(animalType.isEmpty ? "all" : animalType)" }

    func load() async {
        loading = true
        error = nil
        let key = cacheKey
        if products.isEmpty, let cached: ProductPage = ResponseCache.shared.object(for: key) {
            products = cached.results
            total = cached.total
        }
        do {
            let page = try await MarketplaceAPI.listProductsCached(
                .init(animalType: animalType.isEmpty ? nil : animalType), cacheKey: key
            )
            products = page.results
            total = page.total
        } catch {
            if products.isEmpty { self.error = zjErrorMessage(error) }
        }
        loading = false
    }

    func select(_ value: String) async {
        guard value != animalType else { return }
        // Drop the previous filter's rows so the new filter paints from its
        // own cache (or a skeleton when uncached), mirroring per-filter query
        // keys on the RN side.
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
            animalType = value
            products = []
            total = 0
        }
        await load()
    }
}

/// Магазин — products list with animal-type chip filter (2-column grid).
struct ShopView: View {
    @StateObject private var model = ShopViewModel()
    @Namespace private var heroNS

    private let columns = [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)]

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                chips
                content
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle(t("shop.title", "Магазин"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    VStack(spacing: 1) {
                        Text(t("shop.title", "Магазин")).font(.headline)
                        Text("\(model.total) \(t("shop.itemsCountSuffix", "товаров"))")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .task { if model.products.isEmpty { await model.load() } }
    }

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(MktOptions.animalFilters, id: \.value) { filter in
                    let active = model.animalType == filter.value
                    Button {
                        Task { await model.select(filter.value) }
                    } label: {
                        Text(filter.label)
                            .font(.subheadline.weight(.bold))
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                            .background(active ? Color.mktCoral : Color(.secondarySystemBackground),
                                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .foregroundStyle(active ? .white : .primary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
    }

    @ViewBuilder
    private var content: some View {
        if model.loading && model.products.isEmpty {
            ScrollView {
                LazyVGrid(columns: columns, spacing: 8) {
                    ForEach(0..<6, id: \.self) { _ in ProductGridSkeleton() }
                }
                .padding(12)
            }
            .shimmering()
            .disabled(true)
        } else if let error = model.error, model.products.isEmpty {
            LoadFailureView(message: error) { Task { await model.load() } }
        } else if model.products.isEmpty {
            Spacer()
            Text(t("shop.emptyFilter", "По выбранному фильтру товары не найдены."))
                .font(.subheadline).foregroundStyle(.secondary)
                .multilineTextAlignment(.center).padding(.horizontal, 24)
            Spacer()
        } else {
            ScrollView {
                LazyVGrid(columns: columns, spacing: 8) {
                    ForEach(model.products) { product in
                        NavigationLink {
                            ProductDetailView(slug: product.slug)
                                .zoomTarget(id: product.id, in: heroNS)
                        } label: {
                            ProductGridCard(product: product)
                        }
                        .buttonStyle(.plain)
                        .zoomSource(id: product.id, in: heroNS)
                    }
                }
                .padding(12)
            }
            .refreshable { await model.load() }
        }
    }
}

struct ProductGridCard: View {
    let product: ProductCard

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            MktProductThumb(url: product.imageURL)
                .aspectRatio(1, contentMode: .fill)
                .frame(maxWidth: .infinity)
                .clipped()
            VStack(alignment: .leading, spacing: 3) {
                Text(product.title)
                    .font(.subheadline.weight(.heavy))
                    .lineLimit(1)
                Text(product.seller.storeName)
                    .font(.caption2).foregroundStyle(.secondary)
                    .lineLimit(1)
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text(mktPrice(product.priceUzs))
                        .font(.callout.weight(.black))
                        .foregroundStyle(Color.mktCoral)
                    Text(t("shop.currencySum", "сум")).font(.caption2).foregroundStyle(Color.mktCoral)
                }
                if !product.inStock {
                    Text(t("shop.outOfStock", "Нет в наличии"))
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.red)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.mktCoral.opacity(0.15), lineWidth: 1)
        )
    }
}

/// Placeholder card matching `ProductGridCard`: square image, then title /
/// seller / price filler bars. Shown in the cold-load grid.
struct ProductGridSkeleton: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Rectangle()
                .fill(Color(.systemGray5))
                .aspectRatio(1, contentMode: .fill)
                .frame(maxWidth: .infinity)
                .clipped()
            VStack(alignment: .leading, spacing: 6) {
                SkeletonBar(width: 110, height: 13)
                SkeletonBar(width: 70, height: 10)
                SkeletonBar(width: 60, height: 15)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}
