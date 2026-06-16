import SwiftUI

@MainActor
final class SellerDashboardViewModel: ObservableObject {
    @Published var dashboard: SellerDashboard?
    @Published var analytics: SellerAnalytics?
    @Published var loading = false
    @Published var error: String?
    /// HTTP status of the dashboard load failure, so the view can branch
    /// on 403 (not a seller) vs 404 (endpoint missing) vs generic.
    @Published var errorStatus: Int?

    private let cacheKey = "marketplace.dashboard"
    private let analyticsKey = "marketplace.analytics"

    func load() async {
        loading = true
        error = nil
        errorStatus = nil
        if dashboard == nil, let cached: SellerDashboard = ResponseCache.shared.object(for: cacheKey) {
            dashboard = cached
        }
        if analytics == nil, let cached: SellerAnalytics = ResponseCache.shared.object(for: analyticsKey) {
            analytics = cached
        }
        do {
            dashboard = try await MarketplaceAPI.getSellerDashboardCached(cacheKey: cacheKey)
        } catch {
            if dashboard == nil {
                self.error = zjErrorMessage(error)
                self.errorStatus = mktStatus(error)
            }
        }
        // Analytics is best-effort — a failure here never blocks the page.
        if let fresh = try? await MarketplaceAPI.getSellerAnalyticsCached(cacheKey: analyticsKey) {
            analytics = fresh
        }
        loading = false
    }
}

/// Кабинет продавца — stats, quick actions, analytics chart, recent products.
struct SellerDashboardView: View {
    @StateObject private var model = SellerDashboardViewModel()
    @State private var showStoryComposer = false
    @Namespace private var heroNS

    var body: some View {
        Group {
            if let d = model.dashboard {
                content(d)
            } else if model.loading {
                skeleton
            } else if model.errorStatus == 403 {
                notSellerState
            } else if model.error != nil {
                errorState
            } else {
                Color.clear
            }
        }
        .navigationTitle(t("seller.dashboard.title", "Кабинет продавца"))
        .navigationBarTitleDisplayMode(.inline)
        .task { if model.dashboard == nil { await model.load() } }
        .sheet(isPresented: $showStoryComposer) {
            StoryComposerView { showStoryComposer = false }
        }
    }

    private var notSellerState: some View {
        VStack(spacing: 12) {
            Image(systemName: "bag.fill").font(.system(size: 48)).foregroundStyle(Color.mktCoral)
            Text(t("seller.dashboard.notSellerTitle", "Сначала станьте продавцом"))
                .font(.title3.weight(.heavy)).multilineTextAlignment(.center)
            Text(t("seller.dashboard.notSellerBody", "Нужна короткая заявка и одобрение модератора."))
                .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            NavigationLink {
                BecomeSellerView()
            } label: {
                Text(t("seller.dashboard.apply", "Подать заявку")).font(.headline).foregroundStyle(.white)
                    .padding(.horizontal, 28).padding(.vertical, 14)
                    .background(Color.mktCoral, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .padding(.top, 8)
        }
        .padding(24)
    }

    private var errorState: some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 44)).foregroundStyle(.red)
            Text(t("seller.dashboard.errorTitle", "Не удалось загрузить кабинет"))
                .font(.title3.weight(.heavy)).multilineTextAlignment(.center)
            Text(model.errorStatus == 404
                 ? t("seller.dashboard.error404", "Раздел временно недоступен — обновление сервера ещё не применено. Попробуйте через несколько минут.")
                 : t("seller.dashboard.errorGeneric", "Проверьте интернет и попробуйте снова."))
                .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button {
                Task { await model.load() }
            } label: {
                Text(t("seller.dashboard.retry", "Повторить")).font(.headline).foregroundStyle(.white)
                    .padding(.horizontal, 28).padding(.vertical, 14)
                    .background(Color.mktCoral, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .padding(.top, 8)
        }
        .padding(24)
    }

    @ViewBuilder
    private func content(_ d: SellerDashboard) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                hero(d.seller)
                statsStrip(d.stats).padding(.horizontal, 16).padding(.top, 12)
                actionGrid(d.stats).padding(.horizontal, 16).padding(.top, 12)

                if let a = model.analytics, !a.topProducts.isEmpty {
                    analyticsCard(a).padding(.horizontal, 16).padding(.top, 12)
                }

                Text(t("seller.dashboard.recentProducts", "Последние товары"))
                    .font(.headline)
                    .padding(.horizontal, 20).padding(.top, 20).padding(.bottom, 8)

                recentProducts(d.recentProducts).padding(.horizontal, 16)
            }
            .padding(.bottom, 24)
        }
        .background(Color(.systemGroupedBackground))
        .refreshable { await model.load() }
    }

    private var skeleton: some View {
        let cols = [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)]
        return ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Rectangle().fill(Color(.systemGray5)).frame(height: 130)
                HStack(spacing: 8) {
                    ForEach(0..<4, id: \.self) { _ in
                        SkeletonBar(height: 64, cornerRadius: 16)
                    }
                }
                .padding(.horizontal, 16)
                LazyVGrid(columns: cols, spacing: 8) {
                    ForEach(0..<4, id: \.self) { _ in
                        SkeletonBar(height: 96, cornerRadius: 16)
                    }
                }
                .padding(.horizontal, 16)
                VStack(spacing: 8) {
                    ForEach(0..<3, id: \.self) { _ in SkeletonCard() }
                }
                .padding(.horizontal, 16)
            }
            .padding(.bottom, 24)
        }
        .background(Color(.systemGroupedBackground))
        .shimmering()
        .disabled(true)
    }

    private func hero(_ seller: SellerDetail) -> some View {
        ZStack(alignment: .bottomLeading) {
            Group {
                if let url = seller.coverURL {
                    AsyncImage(url: url) { image in
                        image.resizable().scaledToFill()
                    } placeholder: { heroGradient }
                } else {
                    heroGradient
                }
            }
            .frame(height: 130).frame(maxWidth: .infinity).clipped()

            HStack(spacing: 12) {
                MktStoreLogo(url: seller.logoURL, initial: seller.initial, size: 64, corner: 16)
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(Color(.systemBackground), lineWidth: 4)
                    )
                VStack(alignment: .leading, spacing: 2) {
                    Text(seller.storeName).font(.headline).lineLimit(1)
                    Text(t("seller.dashboard.storeSubtitle", "Магазин зоотоваров")).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(12)
            .background(Color(.secondarySystemGroupedBackground),
                        in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.mktCoral.opacity(0.15), lineWidth: 1)
            )
            .padding(.horizontal, 16)
            .offset(y: 40)
        }
        .padding(.bottom, 40)
    }

    private var heroGradient: some View {
        LinearGradient(colors: [Color(red: 1.0, green: 0x8C / 255, blue: 0x61 / 255), .mktCoral],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    private func statsStrip(_ s: SellerStats) -> some View {
        HStack(spacing: 8) {
            StatTile(label: t("seller.dashboard.statActive", "АКТИВНЫЕ"), value: s.activeProducts, icon: "shippingbox.fill", color: .mktCoral)
            StatTile(label: t("seller.dashboard.statHidden", "СКРЫТО"), value: s.hiddenProducts, icon: "eye.slash.fill",
                     color: Color(red: 0x8B / 255, green: 0x7E / 255, blue: 0x74 / 255))
            StatTile(label: t("seller.dashboard.statViews", "ПРОСМОТРЫ"), value: s.totalViews, icon: "chart.line.uptrend.xyaxis",
                     color: Color(red: 0x7C / 255, green: 0x5C / 255, blue: 0xFC / 255))
            StatTile(label: t("seller.dashboard.statChats", "ЧАТЫ"), value: s.unreadChats, icon: "message.fill",
                     color: s.unreadChats > 0 ? .red : Color(red: 0x10 / 255, green: 0xB9 / 255, blue: 0x81 / 255))
        }
    }

    private func actionGrid(_ s: SellerStats) -> some View {
        let cols = [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)]
        return LazyVGrid(columns: cols, spacing: 8) {
            NavigationLink {
                MyProductsView()
            } label: {
                ActionCard(icon: "shippingbox.fill", title: t("seller.dashboard.myProducts", "Мои товары"),
                           subtitle: t("seller.dashboard.myProductsSub", "Добавить и редактировать"), color: .mktCoral)
            }.buttonStyle(.plain)

            NavigationLink {
                SellerTeamView()
            } label: {
                ActionCard(icon: "person.2.fill", title: t("seller.dashboard.team", "Команда магазина"),
                           subtitle: t("seller.dashboard.teamSub", "Сотрудники и доступы"),
                           color: Color(red: 0x10 / 255, green: 0xB9 / 255, blue: 0x81 / 255))
            }.buttonStyle(.plain)

            NavigationLink {
                ChatListView()
            } label: {
                ActionCard(icon: "message.fill", title: t("seller.dashboard.chats", "Чаты с покупателями"),
                           subtitle: s.unreadChats > 0 ? "\(s.unreadChats) \(t("seller.dashboard.unread", "непрочитанных"))" : t("seller.dashboard.allRead", "Все прочитаны"),
                           color: Color(red: 0x0E / 255, green: 0xA5 / 255, blue: 0xE9 / 255))
            }.buttonStyle(.plain)

            Button {
                showStoryComposer = true
            } label: {
                ActionCard(icon: "film.fill", title: t("seller.dashboard.publishStory", "Опубликовать историю"),
                           subtitle: t("seller.dashboard.publishStorySub", "24 часа · фото или видео"),
                           color: Color(red: 0x7C / 255, green: 0x5C / 255, blue: 0xFC / 255))
            }.buttonStyle(.plain)
        }
    }

    private func analyticsCard(_ a: SellerAnalytics) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(t("seller.dashboard.topProducts", "Топ товаров по просмотрам")).font(.headline)
            Text("\(t("seller.dashboard.allTime", "За всё время")) · \(a.totals.chats30d) \(t("seller.dashboard.chats30d", "чатов за 30 дней"))")
                .font(.caption).foregroundStyle(.secondary)
            MktBarChart(items: a.topProducts).padding(.top, 8)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.mktCoral.opacity(0.15), lineWidth: 1)
        )
    }

    @ViewBuilder
    private func recentProducts(_ products: [ProductCard]) -> some View {
        if products.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "shippingbox").font(.title).foregroundStyle(Color.mktCoral.opacity(0.6))
                Text(t("seller.dashboard.noProducts", "Пока нет товаров. Добавьте первый через «Мои товары»."))
                    .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity).padding(24)
            .background(Color(.secondarySystemGroupedBackground),
                        in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        } else {
            VStack(spacing: 8) {
                ForEach(products) { p in
                    NavigationLink {
                        ProductDetailView(slug: p.slug)
                            .zoomTarget(id: p.id, in: heroNS)
                    } label: {
                        HStack(spacing: 12) {
                            MktProductThumb(url: p.imageURL)
                                .frame(width: 48, height: 48)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(p.title).font(.subheadline.weight(.bold)).lineLimit(1)
                                Text(MktOptions.animalLabel(p.animalType))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            HStack(alignment: .firstTextBaseline, spacing: 2) {
                                Text(mktPrice(p.priceUzs)).font(.callout.weight(.black))
                                    .foregroundStyle(Color.mktCoral)
                                Text(t("seller.dashboard.currency", "сум")).font(.caption2).foregroundStyle(Color.mktCoral)
                            }
                        }
                        .padding(10)
                        .background(Color(.secondarySystemGroupedBackground),
                                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(Color.mktCoral.opacity(0.15), lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                    .zoomSource(id: p.id, in: heroNS)
                }
            }
        }
    }
}

private struct StatTile: View {
    let label: String
    let value: Int
    let icon: String
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 3) {
                Image(systemName: icon).font(.system(size: 9)).foregroundStyle(color)
                Text(label).font(.system(size: 8, weight: .heavy)).foregroundStyle(.secondary)
                    .lineLimit(1).minimumScaleFactor(0.6)
            }
            Text(mktPrice(value)).font(.title3.weight(.black)).foregroundStyle(color)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.mktCoral.opacity(0.15), lineWidth: 1)
        )
    }
}

private struct ActionCard: View {
    let icon: String
    let title: String
    let subtitle: String
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 16)).foregroundStyle(color)
                .frame(width: 36, height: 36)
                .background(color.opacity(0.13), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            Text(title).font(.subheadline.weight(.heavy)).lineLimit(1)
            Text(subtitle).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, minHeight: 96, alignment: .leading)
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.mktCoral.opacity(0.15), lineWidth: 1)
        )
    }
}

/// Simple horizontal bar chart for "top products by views".
struct MktBarChart: View {
    let items: [MktChartItem]

    private var maxValue: Int { max(1, items.map(\.value).max() ?? 1) }

    var body: some View {
        VStack(spacing: 8) {
            ForEach(items) { item in
                HStack(spacing: 8) {
                    Text(item.label)
                        .font(.caption).foregroundStyle(.secondary)
                        .lineLimit(1).frame(width: 90, alignment: .leading)
                    GeometryReader { geo in
                        let fraction = CGFloat(item.value) / CGFloat(maxValue)
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color(.tertiarySystemBackground))
                            Capsule().fill(Color.mktCoral)
                                .frame(width: max(4, geo.size.width * fraction))
                        }
                    }
                    .frame(height: 14)
                    Text("\(item.value)")
                        .font(.caption.weight(.bold)).frame(width: 36, alignment: .trailing)
                }
            }
        }
    }
}
