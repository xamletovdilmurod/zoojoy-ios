import SwiftUI

@MainActor
final class SellerViewModel: ObservableObject {
    let slug: String
    @Published var seller: SellerDetail?
    @Published var products: [ProductCard] = []
    @Published var loading = false
    @Published var error: String?

    init(slug: String) { self.slug = slug }

    func load() async {
        loading = true
        error = nil
        do {
            let r = try await MarketplaceAPI.getSeller(slug: slug)
            seller = r.seller
            products = r.products
        } catch {
            self.error = zjErrorMessage(error)
        }
        loading = false
    }
}

/// Public storefront — cover + logo header, contacts, and a product grid.
struct SellerView: View {
    @StateObject private var model: SellerViewModel
    @Environment(\.openURL) private var openURL

    init(slug: String) {
        _model = StateObject(wrappedValue: SellerViewModel(slug: slug))
    }

    private let columns = [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)]

    var body: some View {
        Group {
            if let seller = model.seller {
                content(seller)
            } else if model.loading {
                ProgressView("Загрузка…")
            } else if let error = model.error {
                LoadFailureView(message: error) { Task { await model.load() } }
            } else {
                Color.clear
            }
        }
        .navigationTitle(model.seller?.storeName ?? "Магазин")
        .navigationBarTitleDisplayMode(.inline)
        .task { if model.seller == nil { await model.load() } }
    }

    @ViewBuilder
    private func content(_ seller: SellerDetail) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header(seller)

                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 6) {
                        Text(seller.storeName).font(.title.weight(.black))
                        if seller.isVerified { MktVerifiedTick(size: 18) }
                    }
                    Text("📍 \(seller.city) · \(model.products.count) товаров")
                        .font(.subheadline).foregroundStyle(.secondary)

                    contacts(seller)

                    if !seller.bio.isEmpty {
                        Text(seller.bio)
                            .font(.subheadline).foregroundStyle(.secondary)
                            .padding(.top, 4)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 12)

                Text("Товары")
                    .font(.headline)
                    .padding(.horizontal, 20)
                    .padding(.top, 24)
                    .padding(.bottom, 12)

                if model.products.isEmpty {
                    Text("Этот продавец ещё не добавил товары.")
                        .font(.subheadline).foregroundStyle(.secondary)
                        .padding(.horizontal, 20).padding(.vertical, 16)
                } else {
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
                    .padding(.horizontal, 12)
                    .padding(.bottom, 24)
                }
            }
        }
        .background(Color(.systemGroupedBackground))
    }

    private func header(_ seller: SellerDetail) -> some View {
        ZStack(alignment: .bottomLeading) {
            Group {
                if let url = seller.coverURL {
                    AsyncImage(url: url) { image in
                        image.resizable().scaledToFill()
                    } placeholder: {
                        LinearGradient(colors: [Color(red: 1.0, green: 0x8C / 255, blue: 0x61 / 255), .mktCoral],
                                       startPoint: .topLeading, endPoint: .bottomTrailing)
                    }
                } else {
                    LinearGradient(colors: [Color(red: 1.0, green: 0x8C / 255, blue: 0x61 / 255), .mktCoral],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                }
            }
            .frame(height: 140)
            .frame(maxWidth: .infinity)
            .clipped()

            MktStoreLogo(url: seller.logoURL, initial: seller.initial, size: 80, corner: 18)
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(Color(.systemBackground), lineWidth: 4)
                )
                .padding(.leading, 20)
                .offset(y: 40)
        }
        .padding(.bottom, 40)
    }

    @ViewBuilder
    private func contacts(_ seller: SellerDetail) -> some View {
        if seller.phoneURL != nil || seller.telegramURL != nil || seller.instagramURL != nil {
            HStack(spacing: 8) {
                if let url = seller.phoneURL {
                    contactChip("📞 \(seller.phone)", color: .primary) { openURL(url) }
                }
                if let url = seller.telegramURL {
                    contactChip("Telegram", color: .blue) { openURL(url) }
                }
                if let url = seller.instagramURL {
                    contactChip("Instagram", color: .pink) { openURL(url) }
                }
            }
            .padding(.top, 4)
        }
    }

    private func contactChip(_ text: String, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(text)
                .font(.caption.weight(.bold))
                .foregroundStyle(color)
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(Color(.secondarySystemBackground),
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}
