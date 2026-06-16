import SwiftUI

@MainActor
final class SellersListViewModel: ObservableObject {
    @Published var sellers: [SellerCard] = []
    @Published var loading = false
    @Published var error: String?

    private let cacheKey = "marketplace.sellers"

    func load() async {
        loading = true
        error = nil
        if sellers.isEmpty, let cached: [SellerCard] = ResponseCache.shared.list(for: cacheKey) {
            sellers = cached
        }
        do {
            sellers = try await MarketplaceAPI.listSellersCached(cacheKey: cacheKey)
        } catch {
            if sellers.isEmpty { self.error = zjErrorMessage(error) }
        }
        loading = false
    }
}

/// Продавцы — list of all shops.
struct SellersListView: View {
    @StateObject private var model = SellersListViewModel()

    var body: some View {
        NavigationStack {
            content
                .background(Color(.systemGroupedBackground))
                .navigationTitle(t("marketplace.sellers.title", "Продавцы"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .principal) {
                        VStack(spacing: 1) {
                            Text(t("marketplace.sellers.title", "Продавцы")).font(.headline)
                            Text("\(model.sellers.count) \(t("marketplace.sellers.shopsCount", "магазинов"))")
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }
        }
        .task { if model.sellers.isEmpty { await model.load() } }
    }

    @ViewBuilder
    private var content: some View {
        if model.loading && model.sellers.isEmpty {
            ScrollView {
                SkeletonList(count: 6, style: .row)
                    .padding(.top, 12)
            }
        } else if let error = model.error, model.sellers.isEmpty {
            LoadFailureView(message: error) { Task { await model.load() } }
        } else if model.sellers.isEmpty {
            VStack(spacing: 16) {
                Text(t("marketplace.sellers.emptyPrompt", "Пока ни одного продавца. Хотите стать первым?"))
                    .font(.subheadline).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                NavigationLink {
                    BecomeSellerView()
                } label: {
                    Text(t("marketplace.sellers.apply", "Подать заявку"))
                        .font(.headline).foregroundStyle(.white)
                        .padding(.horizontal, 24).padding(.vertical, 12)
                        .background(Color.mktCoral, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
            }
            .padding(24)
        } else {
            ScrollView {
                LazyVStack(spacing: 12) {
                    ForEach(model.sellers) { seller in
                        NavigationLink {
                            SellerView(slug: seller.slug)
                        } label: {
                            SellerRow(seller: seller)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(16)
            }
            .refreshable { await model.load() }
        }
    }
}

struct SellerRow: View {
    let seller: SellerCard

    var body: some View {
        HStack(spacing: 12) {
            MktStoreLogo(url: seller.logoURL, initial: seller.initial, size: 56)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(seller.storeName).font(.headline)
                    if seller.isVerified { MktVerifiedTick(size: 14) }
                }
                Text("\(seller.city) · \(seller.productsCount) \(t("marketplace.sellers.productsCount", "товаров"))")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: "chevron.right").foregroundStyle(.tertiary)
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.mktCoral.opacity(0.15), lineWidth: 1)
        )
    }
}
