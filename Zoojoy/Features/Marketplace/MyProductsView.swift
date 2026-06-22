import SwiftUI

@MainActor
final class MyProductsViewModel: ObservableObject {
    @Published var products: [MyProduct] = []
    @Published var loading = false
    @Published var error: String?
    @Published var errorStatus: Int?
    @Published var actionError: String?

    private let cacheKey = "marketplace.myproducts"

    func load() async {
        loading = true
        error = nil
        errorStatus = nil
        if products.isEmpty, let cached: [MyProduct] = ResponseCache.shared.list(for: cacheKey) {
            products = cached
        }
        do {
            products = try await MarketplaceAPI.listMyProductsCached(cacheKey: cacheKey)
        } catch {
            if products.isEmpty {
                self.error = zjErrorMessage(error)
                self.errorStatus = mktStatus(error)
            }
        }
        loading = false
    }

    func delete(_ id: Int) async {
        let snapshot = products
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
            products.removeAll { $0.id == id }
        }
        do {
            try await MarketplaceAPI.deleteMyProduct(id: id)
        } catch {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { products = snapshot }
            actionError = zjErrorMessage(error)
        }
    }
}

/// Мои товары — seller-owned catalog with edit / delete and an add FAB.
struct MyProductsView: View {
    @StateObject private var model = MyProductsViewModel()
    @State private var pendingDelete: MyProduct?

    var body: some View {
        Group {
            if model.errorStatus == 403 {
                forbiddenState
            } else {
                listContent
            }
        }
        .navigationTitle(t("myProducts.title", "Мои товары"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if model.errorStatus != 403 {
                ToolbarItem(placement: .principal) {
                    VStack(spacing: 1) {
                        Text(t("myProducts.title", "Мои товары")).font(.headline)
                        Text("\(model.products.count) \(t("myProducts.cardsCount", "карточек"))")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .task { if model.products.isEmpty { await model.load() } }
        .alert(t("myProducts.deleteTitle", "Удалить товар?"), isPresented: Binding(
            get: { pendingDelete != nil },
            set: { if !$0 { pendingDelete = nil } }
        )) {
            Button(t("common.cancel", "Отмена"), role: .cancel) {}
            Button(t("common.delete", "Удалить"), role: .destructive) {
                if let p = pendingDelete { Task { await model.delete(p.id) } }
            }
        } message: {
            Text("«\(pendingDelete?.title ?? "")» \(t("myProducts.deleteIrreversible", "будет удалён без возможности восстановить."))")
        }
        .alert(t("myProducts.deleteFailed", "Не удалось удалить"), isPresented: Binding(
            get: { model.actionError != nil },
            set: { if !$0 { model.actionError = nil } }
        )) {
            Button(t("common.ok", "OK"), role: .cancel) {}
        } message: {
            Text(model.actionError ?? "")
        }
    }

    private var forbiddenState: some View {
        VStack(spacing: 12) {
            Image(systemName: "lock.fill").font(.system(size: 44)).foregroundStyle(Color.mktCoral)
            Text(t("myProducts.sellersOnly", "Раздел только для продавцов"))
                .font(.title3.weight(.heavy)).multilineTextAlignment(.center)
            NavigationLink {
                BecomeSellerView()
            } label: {
                Text(t("myProducts.applyAction", "Подать заявку")).font(.headline).foregroundStyle(.white)
                    .padding(.horizontal, 24).padding(.vertical, 12)
                    .background(Color.mktCoral, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
        .padding(24)
    }

    @ViewBuilder
    private var listContent: some View {
        ZStack(alignment: .bottomTrailing) {
            Group {
                if model.loading && model.products.isEmpty {
                    ScrollView { SkeletonList(count: 5, style: .card).padding(.top, 12) }
                } else if let error = model.error, model.products.isEmpty {
                    LoadFailureView(message: error) { Task { await model.load() } }
                } else if model.products.isEmpty {
                    VStack(spacing: 6) {
                        Image(systemName: "shippingbox").font(.largeTitle).foregroundStyle(.tertiary)
                        Text(t("myProducts.emptyTitle", "У вас пока нет товаров."))
                            .font(.subheadline).foregroundStyle(.secondary)
                        Text(t("myProducts.emptySubtitle", "Добавьте первый — это займёт минуту."))
                            .font(.caption).foregroundStyle(.tertiary)
                    }
                    .padding(24)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 12) {
                            ForEach(model.products) { product in
                                MyProductRow(product: product) {
                                    pendingDelete = product
                                } onChanged: {
                                    Task { await model.load() }
                                }
                            }
                        }
                        .padding(16)
                    }
                    .refreshable { await model.load() }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.zjGroupedBackground)
            .zjScreen()

            NavigationLink {
                ProductEditView(mode: .create) { Task { await model.load() } }
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 24, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 60, height: 60)
                    .background(Color.mktCoral, in: Circle())
                    .shadow(color: Color.mktCoral.opacity(0.45), radius: 12, y: 6)
            }
            .padding(20)
        }
    }
}

struct MyProductRow: View {
    let product: MyProduct
    let onDelete: () -> Void
    let onChanged: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            NavigationLink {
                ProductEditView(mode: .edit(product), onChanged: onChanged)
            } label: {
                HStack(spacing: 12) {
                    MktProductThumb(url: product.images.first?.url)
                        .frame(width: 56, height: 56)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    VStack(alignment: .leading, spacing: 4) {
                        Text(product.title).font(.subheadline.weight(.heavy)).lineLimit(1)
                        HStack(spacing: 8) {
                            MktStatusBadge(status: product.status)
                            Text("👁 \(product.viewsCount)")
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    HStack(alignment: .firstTextBaseline, spacing: 2) {
                        Text(mktPrice(product.priceUzs)).font(.callout.weight(.black))
                            .foregroundStyle(Color.mktCoral)
                        Text(t("common.sum", "сум")).font(.caption2).foregroundStyle(Color.mktCoral)
                    }
                }
                .padding(12)
            }
            .buttonStyle(.plain)

            Divider().overlay(Color.mktCoral.opacity(0.15))

            HStack(spacing: 0) {
                NavigationLink {
                    ProductEditView(mode: .edit(product), onChanged: onChanged)
                } label: {
                    Label(t("publicProfile.edit", "Изменить"), systemImage: "pencil")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Color.mktCoral)
                        .frame(maxWidth: .infinity).padding(.vertical, 10)
                }
                .buttonStyle(.plain)

                Divider().frame(height: 28).overlay(Color.mktCoral.opacity(0.15))

                Button(action: onDelete) {
                    Label(t("common.delete", "Удалить"), systemImage: "trash")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.red)
                        .frame(maxWidth: .infinity).padding(.vertical, 10)
                }
                .buttonStyle(.plain)
            }
        }
        .background(Color.zjGroupedElevated,
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.mktCoral.opacity(0.15), lineWidth: 1)
        )
    }
}
