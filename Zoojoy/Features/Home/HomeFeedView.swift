import SwiftUI

// MARK: - View model

@MainActor
final class HomeFeedViewModel: ObservableObject {
    @Published var feed: [Animal] = []
    @Published var adoptionRequests: [AdoptionRequest] = []
    @Published var unreadCount = 0
    @Published var loading = false
    @Published var error: String?

    /// First five active listings drive the auto-rotating hero carousel.
    var heroAnimals: [Animal] { Array(feed.prefix(5)) }
    /// Same first five feed the horizontal "Новые" scroller.
    var freshAnimals: [Animal] { Array(feed.prefix(5)) }

    /// Pending requests this user must answer (owner) + approved requests
    /// this user must still sign (requester). Mirrors the RN badge math.
    func adoptionBadge(myId: Int?) -> Int {
        guard let myId else { return 0 }
        let pendingForOwner = adoptionRequests.filter {
            $0.status == .pending && $0.owner.id == myId
        }.count
        let awaitingSignByMe = adoptionRequests.filter {
            $0.status == .approved && $0.requester.id == myId
        }.count
        return pendingForOwner + awaitingSignByMe
    }

    func adoptionSubtitle(myId: Int?) -> String {
        guard let myId else { return "" }
        let owner = adoptionRequests.filter {
            $0.status == .pending && $0.owner.id == myId
        }.count
        let adopter = adoptionRequests.filter {
            $0.status == .approved && $0.requester.id == myId
        }.count
        if owner > 0 && adopter > 0 {
            return t("home.requestsBoth", "{{owner}} ждут ответа · {{adopter}} ждут подписи")
                .replacingOccurrences(of: "{{owner}}", with: "\(owner)")
                .replacingOccurrences(of: "{{adopter}}", with: "\(adopter)")
        }
        if owner > 0 {
            return t("home.requestsOwner", "{{n}} ждут вашего ответа")
                .replacingOccurrences(of: "{{n}}", with: "\(owner)")
        }
        return t("home.requestsAdopter", "{{n}} ждут подписи соглашения")
            .replacingOccurrences(of: "{{n}}", with: "\(adopter)")
    }

    func load() async {
        loading = true
        error = nil

        // Cache-then-fresh: paint instantly from the last good response so
        // the hero + rail never flash a skeleton on a warm launch.
        if feed.isEmpty,
           let cached: [Animal] = ResponseCache.shared.list(for: HomeAPI.feedCacheKey) {
            feed = cached
        }
        if adoptionRequests.isEmpty,
           let cached: [AdoptionRequest] = ResponseCache.shared.list(for: HomeAPI.adoptionRequestsCacheKey) {
            adoptionRequests = cached
        }

        // Feed is the primary content; the requests list + unread badge are
        // soft extras, so a failure there never blanks the whole screen.
        async let requests = (try? await HomeAPI.fetchAdoptionRequests()) ?? []
        async let unread = (try? await HomeAPI.fetchUnreadCount()) ?? 0
        do {
            feed = try await HomeAPI.fetchFeed()
        } catch {
            if feed.isEmpty { self.error = zjErrorMessage(error) }
        }
        adoptionRequests = await requests
        unreadCount = await unread
        // Seed the live badge from the fetched count; the user socket keeps it
        // current after this.
        RealtimeStore.shared.seedUnread(unreadCount)
        loading = false
    }

    func refresh() async { await load() }
}

// MARK: - Home feed screen

/// The main landing tab. Greeting header, stories rail, an auto-rotating
/// featured-pet hero with a quick-action shortcut row, an actionable
/// adoption-requests banner, and the "Новые питомцы" feed. Ports
/// `app/(app)/index.tsx` from React Native.
///
/// Public entry view.
struct HomeFeedView: View {
    @EnvironmentObject private var auth: AuthStore
    @EnvironmentObject private var realtime: RealtimeStore
    @StateObject private var model = HomeFeedViewModel()
    @State private var showNewListing = false
    @State private var route: HomeRoute?
    @State private var showThanks = false
    @State private var isCreating = false
    @Namespace private var heroNS
    @Namespace private var carouselNS
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// 0→1 header-collapse progress. Never animated — it equals the live scroll
    /// so the search band + inline title track the finger exactly (no lag).
    @State private var headerCollapse: CGFloat = 0
    private let collapseDistance: CGFloat = 56

    private var currentUser: User? {
        if case let .signedIn(user) = auth.phase { return user }
        return nil
    }
    private var myId: Int? { currentUser.flatMap { $0.id >= 0 ? $0.id : nil } }

    /// COLD load = nothing to show yet (no cache, still fetching). Only then
    /// do we paint the skeleton; a warm/cached feed renders straight away.
    private var isColdLoad: Bool { model.feed.isEmpty && model.loading }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 0) {
                    ScrollOffsetReporter(space: "homeScroll")

                    HomeHeader(user: currentUser, unread: realtime.unreadNotifications) { route = $0 }
                        .padding(.horizontal, 16)
                        .padding(.top, 4)
                        .padding(.bottom, 8)
                        .collapsingGreeting(distance: collapseDistance, reduceMotion: reduceMotion)
                        // Once it has faded out, the invisible avatar/bell must
                        // not steal taps meant for the pinned search beneath.
                        .allowsHitTesting(headerCollapse < 0.6)

                    // ONE search bar that lifts with the scroll and sticks to
                    // the top. Its opaque band + hairline start CLEAR at rest
                    // and fade IN with the collapse, so the depth cue appears
                    // only once the feed is actually behind it (no abrupt pop).
                    HomeSearchBar { route = .catalog }
                        .padding(.horizontal, 16)
                        .padding(.top, 2)
                        .padding(.bottom, 8)
                        .background(alignment: .bottom) {
                            Color.zjBackground
                                .opacity(headerCollapse)
                                .overlay(alignment: .bottom) {
                                    Rectangle().fill(Color.primary.opacity(0.06 * headerCollapse)).frame(height: 0.5)
                                }
                        }
                        .overlay(alignment: .top) {
                            // Compact inline title hands off in the last 40% of
                            // the collapse, mirroring Apple's large→inline title.
                            Text(t("tabs.home", "Главная"))
                                .font(.system(size: 13, weight: .heavy))
                                .foregroundStyle(.primary)
                                .opacity(max(0, (headerCollapse - 0.6) / 0.4))
                                .offset(y: -22)
                                .allowsHitTesting(false)
                        }
                        .stickyScrollTop()

                    StoriesBarView()

                    if isColdLoad {
                        HomeSkeleton()
                    } else if let error = model.error, model.feed.isEmpty {
                        LoadFailureView(message: error) { Task { await model.load() } }
                            .padding(.vertical, 40)
                    } else if model.feed.isEmpty {
                        ContentUnavailableView(
                            t("home.emptyTitle", "Пока ничего нет"), systemImage: "pawprint",
                            description: Text(t("home.emptyDescription", "Свежие питомцы появятся здесь."))
                        )
                        .padding(.vertical, 40)
                    } else {
                        content
                    }
                }
                .padding(.bottom, 32)
            }
            // ONE derived, quantized write per ~1% of progress — not per frame.
            .scrollOffset(space: "homeScroll") { y in
                let p = min(1, max(0, y / collapseDistance))
                let q = (p * 100).rounded() / 100
                if q != headerCollapse { headerCollapse = q }
            }
            .modifier(SoftTopEdge())
            .navigationTitle(t("tabs.home", "Главная"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .navigationBar)
            .refreshable { await model.refresh() }
            .overlay(alignment: .bottomTrailing) { newListingFAB }
            .overlay(alignment: .top) { thanksToast }
            .zjScreen()
        }
        .task { if model.feed.isEmpty { await model.load() } }
        .sheet(isPresented: $showNewListing, onDismiss: { isCreating = false }) {
            NewAnimalView(onCreated: { handleCreated($0) })
        }
        .sheet(item: $route) { r in
            r.destination
                .presentationDragIndicator(.visible)
        }
    }

    /// New listing just posted: drop it at the top of the feed instantly
    /// (so it appears with the hero/rail without waiting for a reload) and
    /// flash a self-dismissing thank-you toast.
    private func handleCreated(_ detail: AnimalDetail) {
        isCreating = false
        let card = Animal(detail: detail)
        withAnimation(.spring(response: 0.5, dampingFraction: 0.82)) {
            model.feed.removeAll { $0.id == card.id }
            model.feed.insert(card, at: 0)
            showThanks = true
        }
        Task {
            try? await Task.sleep(nanoseconds: 1_900_000_000)
            withAnimation(.easeOut(duration: 0.4)) { showThanks = false }
        }
    }

    @ViewBuilder
    private var thanksToast: some View {
        if showThanks {
            HStack(spacing: 10) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .font(.title3)
                Text(t("home.thanksPosted", "Спасибо! Объявление опубликовано"))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(0.15), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.18), radius: 12, y: 6)
            .padding(.top, 10)
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }

    @ViewBuilder
    private var content: some View {
        if !model.heroAnimals.isEmpty {
            HomeHeroCarousel(animals: model.heroAnimals, heroNS: carouselNS)
                .padding(.top, 8)

            HomeShortcutRow { route = HomeRoute($0) }
                .padding(.horizontal, 16)
                .padding(.top, 14)
        }

        if model.adoptionBadge(myId: myId) > 0 {
            HomeAdoptionBanner(
                badge: model.adoptionBadge(myId: myId),
                subtitle: model.adoptionSubtitle(myId: myId)
            ) { route = .adoption }
            .padding(.horizontal, 16)
            .padding(.top, 16)
        }

        if !model.freshAnimals.isEmpty {
            HomeSection(
                symbol: "chart.line.uptrend.xyaxis",
                tint: homeCoral,
                title: t("home.freshAll", "Новые питомцы"),
                ctaLabel: t("catalog.all", "Все"),
                onCta: { route = .catalog }
            ) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(model.freshAnimals) { animal in
                            NavigationLink {
                                AnimalDetailView(slug: animal.slug)
                                    .zoomTarget(id: animal.id, in: heroNS)
                            } label: {
                                HomeAnimalChip(animal: animal)
                            }
                            .buttonStyle(.plain)
                            .zoomSource(id: animal.id, in: heroNS)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 4)
                }
            }
            .padding(.top, 28)
        }
    }

    /// Coral "+ Объявление" pill — the primary create CTA.
    private var newListingFAB: some View {
        Button {
            isCreating = true
            showNewListing = true
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "plus")
                    .font(.system(size: 18, weight: .bold))
                Text(t("home.fabNew", "Объявление"))
                    .font(.system(size: 14, weight: .heavy))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
            .background(
                LinearGradient(colors: [Color(hex: 0xFF8C61), homeCoral],
                               startPoint: .topLeading, endPoint: .bottomTrailing),
                in: Capsule()
            )
            .shadow(color: homeCoral.opacity(0.4), radius: 12, y: 6)
        }
        .pressable(scale: 0.93)
        .disabled(isCreating)
        .opacity(isCreating ? 0.55 : 1)
        .animation(.easeInOut(duration: 0.2), value: isCreating)
        .padding(.trailing, 16)
        .padding(.bottom, 20)
    }
}

// MARK: - Header

/// iOS 26 Liquid-Glass scroll pocket at the top edge (feed softly dims/blurs as
/// it slides under the header). No-op on iOS 17/18.
private struct SoftTopEdge: ViewModifier {
    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.scrollEdgeEffectStyle(.soft, for: .top)
        } else {
            content
        }
    }
}

private struct HomeHeader: View {
    let user: User?
    let unread: Int
    let onRoute: (HomeRoute) -> Void

    private var greeting: String {
        if let name = user?.displayName, !name.isEmpty { return name }
        return t("home.helloFallback", "Привет")
    }

    var body: some View {
        HStack(spacing: 12) {
            Button {
                onRoute(.profile)
            } label: {
                avatar
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 2) {
                Text(greeting)
                    .font(.system(size: 17, weight: .heavy))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
            }

            Spacer()

            Button {
                onRoute(.notifications)
            } label: {
                Image(systemName: "bell")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(homeCoral)
                    .frame(width: 40, height: 40)
                    .background(homeCoral.opacity(0.08),
                                in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(homeCoral.opacity(0.18), lineWidth: 1)
                    )
                    .overlay(alignment: .topTrailing) {
                        if unread > 0 {
                            Text(unread > 99 ? "99+" : "\(unread)")
                                .font(.system(size: 10, weight: .heavy))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 5)
                                .frame(minWidth: 18, minHeight: 18)
                                .background(Color.red, in: Capsule())
                                .overlay(Capsule().stroke(Color.zjBackground, lineWidth: 1.5))
                                .offset(x: 5, y: -5)
                        }
                    }
            }
            .buttonStyle(.plain)
        }
    }

    private var avatar: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(homeCoral.opacity(0.12))
            if let url = user?.avatarUrl.flatMap(URL.init(string:)) {
                AsyncImage(url: url) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    initialLabel
                }
            } else {
                initialLabel
            }
        }
        .frame(width: 48, height: 48)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var initialLabel: some View {
        Text((user?.displayName?.first).map { String($0).uppercased() } ?? "?")
            .font(.system(size: 18, weight: .black))
            .foregroundStyle(homeCoral)
    }
}

// MARK: - Hero carousel

private struct HomeHeroCarousel: View {
    let animals: [Animal]
    let heroNS: Namespace.ID
    @State private var index = 0

    private let timer = Timer.publish(every: 5, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(spacing: 8) {
            TabView(selection: $index) {
                ForEach(Array(animals.enumerated()), id: \.element.id) { i, animal in
                    NavigationLink {
                        AnimalDetailView(slug: animal.slug)
                            .zoomTarget(id: animal.id, in: heroNS)
                    } label: {
                        HomeHeroCard(animal: animal)
                    }
                    .buttonStyle(.plain)
                    .zoomSource(id: animal.id, in: heroNS)
                    .tag(i)
                    .padding(.horizontal, 16)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .frame(height: heroHeight)

            if animals.count > 1 {
                HStack(spacing: 6) {
                    ForEach(animals.indices, id: \.self) { i in
                        Capsule()
                            .fill(i == index ? homeCoral : homeCoral.opacity(0.25))
                            .frame(width: i == index ? 18 : 6, height: 6)
                    }
                }
            }
        }
        .onReceive(timer) { _ in
            guard animals.count > 1 else { return }
            withAnimation { index = (index + 1) % animals.count }
        }
        .onChange(of: animals.first?.id) { _, _ in index = 0 }
    }

    /// 16:9 of (screen width − 32pt horizontal padding).
    private var heroHeight: CGFloat {
        (UIScreen.main.bounds.width - 32) * 9 / 16
    }
}

private struct HomeHeroCard: View {
    let animal: Animal

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            PetAsyncImage(url: animal.imageURL, species: animal.species)
                .frame(maxWidth: .infinity)
                .frame(height: (UIScreen.main.bounds.width - 32) * 9 / 16)
                .clipped()

            LinearGradient(
                colors: [.clear, .black.opacity(0.85)],
                startPoint: .center, endPoint: .bottom
            )

            VStack(alignment: .leading, spacing: 6) {
                Text(animal.title)
                    .font(.system(size: 22, weight: .black))
                    .foregroundStyle(.white)
                    .lineLimit(1)

                HStack(spacing: 6) {
                    if !animal.city.isEmpty {
                        Image(systemName: "mappin.and.ellipse")
                            .font(.system(size: 11))
                            .foregroundStyle(.white.opacity(0.85))
                        Text(animal.city)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.85))
                    }
                    if !animal.breed.isEmpty {
                        Text("· \(animal.breed)")
                            .font(.system(size: 12))
                            .foregroundStyle(.white.opacity(0.65))
                    }
                }

                HStack(spacing: 6) {
                    Text(t("home.learnMore", "Узнать больше"))
                        .font(.system(size: 12, weight: .bold))
                    Image(systemName: "arrow.right")
                        .font(.system(size: 12, weight: .bold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(homeCoral, in: Capsule())
                .padding(.top, 4)
            }
            .padding(18)

            statusPill
                .padding(14)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(maxWidth: .infinity)
        .background(Color(hex: 0x1A1A1A))
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private var statusPill: some View {
        Text(animal.listingType == .sale
             ? "\(animal.price.map { rubFormat($0) } ?? "") \(t("common.currencySum", "сум"))".trimmingCharacters(in: .whitespaces)
             : animal.listingType.heroPillLabel)
            .font(.system(size: 11, weight: .black))
            .foregroundStyle(.white)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(animal.listingType.heroPillColor, in: Capsule())
    }
}

// MARK: - Shortcut row

private struct HomeShortcutRow: View {
    let onTap: (HomeShortcutDestination) -> Void

    var body: some View {
        HStack(spacing: 10) {
            ForEach(HomeShortcut.all) { shortcut in
                HomeShortcutChip(shortcut: shortcut) { onTap(shortcut.destination) }
            }
        }
    }
}

private struct HomeShortcutChip: View {
    let shortcut: HomeShortcut
    let onTap: () -> Void
    @State private var pulse = false

    var body: some View {
        Button {
            onTap()
        } label: {
            VStack(spacing: 5) {
                ZStack {
                    if shortcut.sparkle {
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .stroke(shortcut.tint, lineWidth: 2)
                            .frame(width: 56, height: 56)
                            .scaleEffect(pulse ? 1.22 : 1.0)
                            .opacity(pulse ? 0.0 : 0.55)
                            .animation(.easeInOut(duration: 0.9).repeatForever(autoreverses: false),
                                       value: pulse)
                    }
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(shortcut.tint.opacity(0.1))
                        .frame(width: 52, height: 52)
                    Image(systemName: shortcut.symbol)
                        .font(.system(size: 21, weight: .semibold))
                        .foregroundStyle(shortcut.tint)
                }
                .frame(width: 56, height: 56)

                Text(shortcut.label)
                    .font(.system(size: 11, weight: .heavy))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
        .onAppear { if shortcut.sparkle { pulse = true } }
    }
}

// MARK: - Adoption banner

private struct HomeAdoptionBanner: View {
    let badge: Int
    let subtitle: String
    let onTap: () -> Void

    var body: some View {
        Button {
            onTap()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "doc.text.fill")
                    .font(.system(size: 16))
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(homeCoral, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    Text(t("home.requestsTitle", "Заявки на питомцев"))
                        .font(.system(size: 14, weight: .heavy))
                        .foregroundStyle(.primary)
                    Text(subtitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }

                Spacer(minLength: 8)

                Text("\(badge)")
                    .font(.system(size: 12, weight: .black))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 7)
                    .frame(minWidth: 24, minHeight: 24)
                    .background(homeCoral, in: Capsule())
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(homeCoral.opacity(0.1),
                        in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(homeCoral.opacity(0.3), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Section wrapper + animal chip

private struct HomeSection<Content: View>: View {
    let symbol: String
    let tint: Color
    let title: String
    var ctaLabel: String? = nil
    var onCta: (() -> Void)? = nil
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 26, height: 26)
                    .background(tint.opacity(0.12),
                                in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                Text(title)
                    .font(.system(size: 15, weight: .heavy))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer()
                if let ctaLabel, let onCta {
                    Button(action: onCta) {
                        HStack(spacing: 2) {
                            Text(ctaLabel)
                                .font(.system(size: 12, weight: .heavy))
                            Image(systemName: "chevron.right")
                                .font(.system(size: 11, weight: .bold))
                        }
                        .foregroundStyle(homeCoral)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 20)

            content
        }
    }
}

private struct HomeAnimalChip: View {
    let animal: Animal

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .topLeading) {
                PetAsyncImage(url: animal.imageURL, species: animal.species)
                    .frame(width: 144, height: 168)
                    .clipped()

                if animal.listingType == .free {
                    Text("FREE")
                        .font(.system(size: 9, weight: .black))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Color(hex: 0x10B981), in: Capsule())
                        .padding(8)
                }
            }
            .frame(width: 144, height: 168)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

            Text(animal.title)
                .font(.system(size: 13, weight: .heavy))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .padding(.top, 8)

            if !animal.city.isEmpty {
                Text(animal.city)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .padding(.top, 2)
            }
        }
        .frame(width: 144)
    }
}

// MARK: - Search bar

/// Home search bar. RN focuses-and-submits to the catalog with the typed
/// query; the Swift `CatalogView` owns its own search field, so a tap here
/// opens the catalog where the search continues. Local text only — typing
/// never spams the network.
private struct HomeSearchBar: View {
    let onSubmit: () -> Void
    @State private var text = ""

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.secondary)
            TextField(t("home.searchPlaceholder", "Поиск питомцев…"), text: $text)
                .font(.system(size: 14))
                .submitLabel(.search)
                .onSubmit { onSubmit() }
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        // Liquid glass (iOS 26) / translucent material fallback — no border.
        .liquidGlass(Capsule())
        // The catalog is the real search surface — opening it on tap keeps
        // a single source of truth for queries.
        .contentShape(Capsule())
        .onTapGesture { onSubmit() }
    }
}

// MARK: - Cold-load skeleton

/// Home-shaped placeholder shown only on a cold load (no cache yet):
/// a hero block, the shortcut tiles, and the "Новые" chip rail — so the
/// page looks already-built and real data swaps in without a layout shift.
private struct HomeSkeleton: View {
    private var heroHeight: CGFloat { (UIScreen.main.bounds.width - 32) * 9 / 16 }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(Color(.systemGray5))
                .frame(height: heroHeight)
                .padding(.horizontal, 16)
                .padding(.top, 8)

            HStack(spacing: 10) {
                ForEach(0..<5, id: \.self) { _ in
                    VStack(spacing: 5) {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(Color(.systemGray5))
                            .frame(width: 52, height: 52)
                        SkeletonBar(width: 40, height: 9)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 16)

            SkeletonBar(width: 160, height: 16)
                .padding(.horizontal, 20)
                .padding(.top, 28)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(0..<4, id: \.self) { _ in
                        VStack(alignment: .leading, spacing: 8) {
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .fill(Color(.systemGray5))
                                .frame(width: 144, height: 168)
                            SkeletonBar(width: 110, height: 12)
                            SkeletonBar(width: 70, height: 10)
                        }
                    }
                }
                .padding(.horizontal, 16)
            }
            .padding(.top, 12)
        }
        .shimmering()
        .accessibilityHidden(true)
    }
}
