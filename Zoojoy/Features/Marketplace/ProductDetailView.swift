import SwiftUI

@MainActor
final class ProductDetailViewModel: ObservableObject {
    let slug: String
    @Published var detail: ProductDetail?
    @Published var loading = false
    @Published var error: String?
    @Published var startingChat = false
    @Published var chatError: String?
    @Published var openedConversationId: Int?

    init(slug: String) { self.slug = slug }

    private var cacheKey: String { "marketplace.product.\(slug)" }

    func load() async {
        loading = true
        error = nil
        let key = cacheKey
        if detail == nil, let cached: ProductDetail = ResponseCache.shared.object(for: key) {
            detail = cached
        }
        do {
            detail = try await MarketplaceAPI.getProductCached(slug: slug, cacheKey: key)
        } catch {
            if detail == nil { self.error = zjErrorMessage(error) }
        }
        loading = false
    }

    func startChat() async {
        startingChat = true
        chatError = nil
        do {
            openedConversationId = try await MarketplaceAPI.startProductChat(slug: slug)
        } catch {
            chatError = zjErrorMessage(error)
        }
        startingChat = false
    }
}

/// Product detail with image carousel + "Написать продавцу" CTA.
struct ProductDetailView: View {
    @StateObject private var model: ProductDetailViewModel
    @EnvironmentObject private var auth: AuthStore
    @State private var lightboxIndex: Int?

    init(slug: String) {
        _model = StateObject(wrappedValue: ProductDetailViewModel(slug: slug))
    }

    private var currentUserId: Int? {
        if case let .signedIn(user) = auth.phase { return user.id }
        return nil
    }

    var body: some View {
        Group {
            if let d = model.detail {
                content(d)
            } else if model.loading {
                skeleton
            } else if let error = model.error {
                LoadFailureView(message: error) { Task { await model.load() } }
            } else {
                Color.clear
            }
        }
        .navigationTitle("Товар")
        .navigationBarTitleDisplayMode(.inline)
        .task { if model.detail == nil { await model.load() } }
        .fullScreenCover(item: Binding(
            get: { lightboxIndex.map { LightboxStart(index: $0) } },
            set: { lightboxIndex = $0?.index }
        )) { start in
            if let d = model.detail {
                MktImageLightbox(images: d.gallery, start: start.index) { lightboxIndex = nil }
            }
        }
        .alert("Не удалось открыть чат", isPresented: Binding(
            get: { model.chatError != nil },
            set: { if !$0 { model.chatError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.chatError ?? "")
        }
    }

    @ViewBuilder
    private func content(_ d: ProductDetail) -> some View {
        let isOwn = currentUserId == d.seller.id
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if !d.gallery.isEmpty {
                    MktImageCarousel(images: d.gallery) { lightboxIndex = $0 }
                }
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 8) {
                        tag(MktOptions.animalLabel(d.animalType))
                        tag(d.category.uppercased())
                    }
                    Text(d.title)
                        .font(.title.weight(.black))
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(mktPrice(d.priceUzs))
                            .font(.largeTitle.weight(.black))
                            .foregroundStyle(Color.mktCoral)
                        Text("сум").font(.title3).foregroundStyle(Color.mktCoral)
                    }

                    if !d.inStock {
                        Text("Нет в наличии. Можно написать продавцу — сообщит, когда появится.")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(Color.red)
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.red.opacity(0.08),
                                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }

                    if !d.description.isEmpty {
                        Text(d.description)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }

                    sellerCard(d.seller)

                    cta(isOwn: isOwn)
                }
                .padding(20)
            }
        }
        .background(Color(.systemGroupedBackground))
        .navigationDestination(item: Binding(
            get: { model.openedConversationId },
            set: { model.openedConversationId = $0 }
        )) { conversationId in
            // TODO: cross-domain — open the chat conversation owned by the
            // Chat domain. Placeholder until that screen exposes an entry
            // type usable here.
            VStack(spacing: 8) {
                Image(systemName: "bubble.left.and.bubble.right")
                    .font(.largeTitle).foregroundStyle(Color.mktCoral)
                Text("Чат #\(conversationId)").font(.headline)
                Text("Открытие диалога с продавцом").font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }

    private func tag(_ text: String) -> some View {
        Text(text)
            .font(.caption2.weight(.bold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color(.secondarySystemBackground),
                        in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }

    private var skeleton: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Rectangle().fill(Color(.systemGray5))
                    .aspectRatio(1, contentMode: .fit)
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 8) {
                        SkeletonBar(width: 80, height: 22)
                        SkeletonBar(width: 70, height: 22)
                    }
                    SkeletonBar(width: 220, height: 24)
                    SkeletonBar(width: 140, height: 30)
                    VStack(alignment: .leading, spacing: 8) {
                        SkeletonBar(height: 14)
                        SkeletonBar(width: 250, height: 14)
                        SkeletonBar(width: 180, height: 14)
                    }
                    SkeletonBar(height: 72, cornerRadius: 16).padding(.top, 4)
                    SkeletonBar(height: 52, cornerRadius: 16)
                }
                .padding(20)
            }
        }
        .background(Color(.systemGroupedBackground))
        .shimmering()
        .disabled(true)
    }

    private func sellerCard(_ seller: SellerDetail) -> some View {
        NavigationLink {
            SellerView(slug: seller.slug)
        } label: {
            HStack(spacing: 12) {
                MktStoreLogo(url: seller.logoURL, initial: seller.initial, size: 48, corner: 12)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        Text(seller.storeName).font(.headline)
                        if seller.isVerified { MktVerifiedTick(size: 14) }
                    }
                    Text("\(seller.city) · \(seller.productsCount) товаров")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(.tertiary)
            }
            .padding(12)
            .background(Color(.secondarySystemGroupedBackground),
                        in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.mktCoral.opacity(0.15), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func cta(isOwn: Bool) -> some View {
        if currentUserId != nil, !isOwn {
            Button {
                Task { await model.startChat() }
            } label: {
                Group {
                    if model.startingChat {
                        ProgressView().tint(.white)
                    } else {
                        Label("Написать продавцу", systemImage: "bubble.left.fill")
                            .font(.headline)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
                .background(Color.mktCoral, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .foregroundStyle(.white)
            }
            .disabled(model.startingChat)
        } else if currentUserId == nil {
            // TODO: cross-domain — route to the Auth login screen.
            Text("Войдите, чтобы написать продавцу")
                .font(.headline)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
                .background(Color.mktCoral.opacity(0.4),
                            in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .foregroundStyle(.white)
        }
    }
}

/// Horizontal paging image carousel with page dots, used on the product
/// detail page.
struct MktImageCarousel: View {
    let images: [ProductImage]
    var onTap: ((Int) -> Void)? = nil
    @State private var index = 0

    var body: some View {
        GeometryReader { geo in
            let side = geo.size.width
            ZStack(alignment: .bottom) {
                TabView(selection: $index) {
                    ForEach(Array(images.enumerated()), id: \.offset) { i, img in
                        MktProductThumb(url: img.url)
                            .frame(width: side, height: side)
                            .clipped()
                            .contentShape(Rectangle())
                            .onTapGesture { onTap?(i) }
                            .tag(i)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))

                if images.count > 1 {
                    HStack(spacing: 6) {
                        ForEach(images.indices, id: \.self) { i in
                            Capsule()
                                .fill(i == index ? Color.mktCoral : Color.white.opacity(0.7))
                                .frame(width: i == index ? 16 : 6, height: 6)
                        }
                    }
                    .padding(.bottom, 12)
                }
            }
        }
        .aspectRatio(1, contentMode: .fit)
    }
}

/// `Identifiable` wrapper so a tapped carousel index can drive an
/// `item:`-bound `fullScreenCover` (a bare `Int?` of value 0 is falsy).
private struct LightboxStart: Identifiable {
    let index: Int
    var id: Int { index }
}

/// Full-screen, swipeable, pinch-to-zoom gallery. The local Marketplace
/// stand-in for the RN `<ImageLightbox>` — Core has no shared viewer.
struct MktImageLightbox: View {
    let images: [ProductImage]
    let start: Int
    let onClose: () -> Void
    @State private var index: Int
    @State private var scale: CGFloat = 1

    init(images: [ProductImage], start: Int, onClose: @escaping () -> Void) {
        self.images = images
        self.start = start
        self.onClose = onClose
        _index = State(initialValue: min(max(0, start), max(0, images.count - 1)))
    }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()

            TabView(selection: $index) {
                ForEach(Array(images.enumerated()), id: \.offset) { i, img in
                    AsyncImage(url: img.url) { image in
                        image.resizable().scaledToFit()
                    } placeholder: {
                        ProgressView().tint(.white)
                    }
                    .scaleEffect(i == index ? scale : 1)
                    .gesture(
                        MagnificationGesture()
                            .onChanged { scale = max(1, $0) }
                            .onEnded { _ in withAnimation(.spring) { scale = 1 } }
                    )
                    .tag(i)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: images.count > 1 ? .automatic : .never))
            .ignoresSafeArea()

            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 38, height: 38)
                    .background(.ultraThinMaterial, in: Circle())
            }
            .padding(20)
        }
    }
}
