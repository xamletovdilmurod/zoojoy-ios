import SwiftUI

@MainActor
final class ShopViewModel: ObservableObject {
    @Published var products: [ProductCard] = []
    @Published var total = 0
    @Published var animalType = ""
    @Published var loading = false
    @Published var error: String?

    func load() async {
        loading = true
        error = nil
        do {
            let page = try await MarketplaceAPI.listProducts(
                .init(animalType: animalType.isEmpty ? nil : animalType)
            )
            products = page.results
            total = page.total
        } catch {
            self.error = zjErrorMessage(error)
        }
        loading = false
    }

    func select(_ value: String) async {
        guard value != animalType else { return }
        animalType = value
        await load()
    }
}

/// Магазин — products list with animal-type chip filter (2-column grid).
struct ShopView: View {
    @StateObject private var model = ShopViewModel()

    private let columns = [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)]

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                chips
                content
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Магазин")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    VStack(spacing: 1) {
                        Text("Магазин").font(.headline)
                        Text("\(model.total) товаров")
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
            Spacer(); ProgressView("Загрузка…"); Spacer()
        } else if let error = model.error, model.products.isEmpty {
            LoadFailureView(message: error) { Task { await model.load() } }
        } else if model.products.isEmpty {
            Spacer()
            Text("По выбранному фильтру товары не найдены.")
                .font(.subheadline).foregroundStyle(.secondary)
                .multilineTextAlignment(.center).padding(.horizontal, 24)
            Spacer()
        } else {
            ScrollView {
                LazyVGrid(columns: columns, spacing: 8) {
                    ForEach(model.products) { product in
                        NavigationLink {
                            ProductDetailView(slug: product.slug)
                        } label: {
                            ProductGridCard(product: product)
                        }
                        .buttonStyle(.plain)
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
                    Text("сум").font(.caption2).foregroundStyle(Color.mktCoral)
                }
                if !product.inStock {
                    Text("Нет в наличии")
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
