import SwiftUI

// MARK: - View model

@MainActor
final class HomeFeedViewModel: ObservableObject {
    @Published var feed: [Animal] = [] { didSet { recomputeDominantCity() } }
    /// Cached so the search bar's location chip never runs Dictionary(grouping:)
    /// over the whole feed on a body evaluation. Recomputed only when the feed
    /// actually changes.
    @Published private(set) var dominantCity: String = t("home.locationAll", "Везде")

    private func recomputeDominantCity() {
        let counts = Dictionary(grouping: feed.map(\.city).filter { !$0.isEmpty },
                                by: { $0 }).mapValues(\.count)
        dominantCity = counts.max { $0.value < $1.value }?.key
            ?? t("home.locationAll", "Везде")
    }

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
    /// Staff-only: launches the Работа mini-app full-screen from the home feed.
    @State private var showWork = false
    @Namespace private var heroNS
    @Namespace private var carouselNS
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// TWO-STATE header collapse with hysteresis — re-renders the masthead only
    /// at the two boundary crossings, NOT per scroll frame (per-frame re-render +
    /// per-frame layout is what froze the feed).
    @State private var collapsed = false
    /// Selected scope chip — narrows the hero + "Новые" rail to one species.
    @State private var scope: HomeScope = .all
    /// Drives the staggered content entrance on first appear.
    @State private var appeared = false
    /// "How to report a lost/found pet" guide — offered on top at every app
    /// entry, dismissible for the session.
    @State private var showGuide = false
    @State private var guideDismissed = false
    /// Guided app tour offer — shown until the user takes (or skips) the tour.
    @AppStorage("zj.tour.done") private var tourDone = false
    /// Server-driven banners/flags/texts (see Core/Update/RemoteConfig.swift).
    @ObservedObject private var remote = RemoteConfig.shared
    @AppStorage("zj.announce.dismissed") private var announceDismissed = ""


    private var currentUser: User? {
        if case let .signedIn(user) = auth.phase { return user }
        return nil
    }
    private var myId: Int? { currentUser.flatMap { $0.id >= 0 ? $0.id : nil } }

    /// COLD load = nothing to show yet (no cache, still fetching). Only then
    /// do we paint the skeleton; a warm/cached feed renders straight away.
    private var isColdLoad: Bool { model.feed.isEmpty && model.loading }

    /// Feed narrowed to the selected scope chip; `.all` shows everything.
    private var scopedFeed: [Animal] {
        guard let sp = scope.species else { return model.feed }
        return model.feed.filter { $0.species == sp }
    }
    private var scopedHero: [Animal] { Array(scopedFeed.prefix(5)) }
    private var scopedFresh: [Animal] { Array(scopedFeed.prefix(8)) }

    /// Staff-only launcher for the Работа mini-app — its own icon, opens the
    /// full-screen mini-app. Shown on the home feed for admins + moderators.
    private var staffWorkLauncher: some View {
        Button {
            var tx = Transaction(); tx.disablesAnimations = true
            withTransaction(tx) { showWork = true }
        } label: {
            HStack(spacing: 12) {
                WorkAppIcon(size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(t("work.title", "Работа"))
                        .font(.subheadline.weight(.bold)).foregroundStyle(.primary)
                    Text(t("work.tagline", "Рабочее пространство команды"))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            }
            .padding(14)
            .glassCard(cornerRadius: 18)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 20)
        .padding(.top, 10)
    }

    var body: some View {
            ScrollView {
                VStack(spacing: 0) {
                    ScrollOffsetReporter(space: "homeScroll")

                    if remote.config?.suggestsUpdate == true { updateBanner }
                    if let a = remote.config?.announcement, a.enabled, a.id != announceDismissed {
                        announcementBanner(a)
                    }
                    if !tourDone, remote.config?.flag("tour_enabled") ?? true { tourOfferBanner }
                    if !guideDismissed, remote.config?.flag("guide_banner_enabled") ?? true { lostGuideBanner }

                    StoriesBarView()

                    if currentUser?.isStaff == true { staffWorkLauncher }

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
            // HYSTERESIS: flip to collapsed past 96pt, back to expanded under 36pt.
            // Only TWO state writes per scroll session (not per frame), and the
            // gap stops the boundary from flip-flopping mid-scroll → no thrash.
            .scrollOffset(space: "homeScroll") { y in
                if !collapsed, y > 96 {
                    withAnimation(.easeInOut(duration: 0.26)) { collapsed = true }
                } else if collapsed, y < 36 {
                    withAnimation(.easeInOut(duration: 0.26)) { collapsed = false }
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                MastheadHeader(
                    user: currentUser,
                    unread: realtime.unreadNotifications,
                    seekingCount: model.feed.count,
                    scope: $scope,
                    collapsed: collapsed,
                    onRoute: { route = $0 },
                    onSearch: { route = .catalog }
                )
                // Two states only — full magazine cover (208) ⇄ compact bar (98).
                .frame(height: collapsed ? 98 : 208, alignment: .top)
                .clipped()
                .padding(.horizontal, 20)
                .padding(.top, 2)
                .background {
                    Color.zjBackground.ignoresSafeArea(edges: .top)
                }
            }
            .modifier(SoftTopEdge())
            .navigationTitle(t("tabs.home", "Главная"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .navigationBar)
            .refreshable { await model.refresh() }
            .overlay(alignment: .bottomTrailing) { newListingFAB }
            .overlay(alignment: .top) { thanksToast }
            .zjScreen()
            .task { if model.feed.isEmpty { await model.load() } }
            .onAppear {
                guard !appeared else { return }
                if reduceMotion { appeared = true }
                else { withAnimation(.spring(response: 0.5, dampingFraction: 0.9)) { appeared = true } }
            }
        .sheet(isPresented: $showNewListing, onDismiss: { isCreating = false }) {
            NewAnimalView(onCreated: { handleCreated($0) })
                .environment(\.router, nil)
        }
        .fullScreenCover(isPresented: $showWork) { WorkMiniAppView() }
        .sheet(item: $route) { r in
            // A modal is its own world: clear the router so any router-aware
            // view inside navigates within the sheet's own NavigationStack
            // instead of pushing behind the sheet onto the tab's UIKit stack.
            r.destination
                .environment(\.router, nil)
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
        let hero = scopedHero
        let fresh = scopedFresh

        if !hero.isEmpty {
            HomeHeroCarousel(animals: hero, heroNS: carouselNS)
                .padding(.top, 8)
                .homeRise(0, appeared)
        }

        HomeShortcutRow { route = HomeRoute($0) }
            .padding(.horizontal, 16)
            .padding(.top, hero.isEmpty ? 16 : 18)
            .homeRise(1, appeared)

        if model.adoptionBadge(myId: myId) > 0 {
            HomeAdoptionBanner(
                badge: model.adoptionBadge(myId: myId),
                subtitle: model.adoptionSubtitle(myId: myId)
            ) { route = .adoption }
            .padding(.horizontal, 16)
            .padding(.top, 16)
            .homeRise(2, appeared)
        }

        if fresh.isEmpty {
            HomeScopeEmpty { withAnimation(.spring(response: 0.4, dampingFraction: 0.9)) { scope = .all } }
                .padding(.top, 28)
        } else {
            HomeSection(
                symbol: "chart.line.uptrend.xyaxis",
                tint: homeCoral,
                title: scope == .all ? t("home.freshAll", "Новые питомцы") : scope.label,
                ctaLabel: t("catalog.all", "Все"),
                onCta: { route = .catalog }
            ) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(fresh) { animal in
                            RouterLink {
                                AnimalDetailView(slug: animal.slug)
                            } label: {
                                HomeAnimalChip(animal: animal)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
                }
            }
            .padding(.top, 28)
            .homeRise(3, appeared)
        }
    }

    /// Gentle "a newer version exists" card — driven by latest_build in the
    /// remote config, links straight to the App Store page.
    private var updateBanner: some View {
        Button {
            if let url = remote.config?.storeURL { UIApplication.shared.open(url) }
        } label: {
            HStack(spacing: 11) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(LinearGradient(colors: [Color(hex: 0x34C759), Color(hex: 0x30B0C7)],
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(width: 40, height: 40)
                    Image(systemName: "arrow.down.app.fill")
                        .font(.system(size: 19, weight: .semibold)).foregroundStyle(.white)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(t("update.availableTitle", "Доступна новая версия"))
                        .font(.system(size: 13.5, weight: .heavy)).foregroundStyle(.primary)
                    Text(t("update.availableSub", "Обновите Zoojoy — новые функции уже ждут"))
                        .font(.system(size: 11.5)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 6)
                Text(t("update.get", "Обновить"))
                    .font(.system(size: 12, weight: .black)).foregroundStyle(.white)
                    .padding(.horizontal, 13).padding(.vertical, 7)
                    .background(Color(hex: 0x34C759), in: Capsule())
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .background(Color.zjGroupedElevated, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color(hex: 0x34C759).opacity(0.3), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
        .padding(.top, 6).padding(.bottom, 4)
    }

    /// Server-pushed announcement — Farruh edits /ota/app-config.json on the
    /// server and every phone shows this card on its next foreground. Tapping
    /// opens the optional URL; X dismisses this announcement id for good.
    private func announcementBanner(_ a: AppRemoteConfig.Announcement) -> some View {
        HStack(spacing: 11) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(LinearGradient(colors: [homeCoral, Color(hex: 0xFFB86B)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 40, height: 40)
                Image(systemName: "megaphone.fill")
                    .font(.system(size: 18, weight: .semibold)).foregroundStyle(.white)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(a.title).font(.system(size: 13.5, weight: .heavy)).lineLimit(2)
                if !a.text.isEmpty {
                    Text(a.text).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(3)
                }
            }
            Spacer(minLength: 6)
            Button { announceDismissed = a.id } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold)).foregroundStyle(.tertiary)
                    .frame(width: 26, height: 26)
            }
            .buttonStyle(.plain)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            if let url = URL(string: a.url), !a.url.isEmpty { UIApplication.shared.open(url) }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(Color.zjGroupedElevated, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
            .stroke(homeCoral.opacity(0.3), lineWidth: 1))
        .padding(.horizontal, 16)
        .padding(.top, 6).padding(.bottom, 4)
    }

    /// First-visits offer: start the guided tour through the whole app.
    /// Disappears for good once the tour is taken or skipped.
    private var tourOfferBanner: some View {
        Button { AppTourBus.shared.start() } label: {
            HStack(spacing: 11) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(LinearGradient(colors: [Color(hex: 0x7C5CFC), homeCoral],
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(width: 40, height: 40)
                    Image(systemName: "safari.fill")
                        .font(.system(size: 19, weight: .semibold)).foregroundStyle(.white)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(t("home.tourTitle", "Первый раз в Zoojoy?"))
                        .font(.system(size: 13.5, weight: .heavy))
                        .foregroundStyle(.primary)
                    Text(t("home.tourSub", "Пройдите быстрый тур по всему приложению"))
                        .font(.system(size: 11.5)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 6)
                Text(t("home.tourStart", "Начать"))
                    .font(.system(size: 12, weight: .black)).foregroundStyle(.white)
                    .padding(.horizontal, 13).padding(.vertical, 7)
                    .background(Color(hex: 0x7C5CFC), in: Capsule())
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .background(Color.zjGroupedElevated, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color(hex: 0x7C5CFC).opacity(0.3), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .pressable(scale: 0.98)
        .padding(.horizontal, 16)
        .padding(.top, 6).padding(.bottom, 4)
    }

    /// Top-of-home offer: "знаете, как сообщить о пропаже питомца?" → the
    /// step-by-step guide. Appears at every app entry; X hides it for the session.
    private var lostGuideBanner: some View {
        HStack(spacing: 11) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(LinearGradient(colors: [homeCoral, Color(hex: 0x7C5CFC)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 40, height: 40)
                Image(systemName: "questionmark.bubble.fill")
                    .font(.system(size: 19, weight: .semibold)).foregroundStyle(.white)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(remote.config?.text("home_guide_title") ?? t("home.guideTitle", "Пропал питомец? Нашли животное?"))
                    .font(.system(size: 13.5, weight: .heavy))
                Text(remote.config?.text("home_guide_sub") ?? t("home.guideSub", "Узнайте, как правильно сообщить об этом"))
                    .font(.system(size: 11.5)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 6)
            Button { showGuide = true } label: {
                Text(t("home.guideShow", "Гайд"))
                    .font(.system(size: 12, weight: .black)).foregroundStyle(.white)
                    .padding(.horizontal, 13).padding(.vertical, 7)
                    .background(homeCoral, in: Capsule())
            }
            .buttonStyle(.plain)
            Button { withAnimation(.easeOut(duration: 0.2)) { guideDismissed = true } } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold)).foregroundStyle(.tertiary)
                    .frame(width: 26, height: 26)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(Color.zjGroupedElevated, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
            .stroke(homeCoral.opacity(0.25), lineWidth: 1))
        .padding(.horizontal, 16)
        .padding(.top, 6).padding(.bottom, 10)
        .transition(.move(edge: .top).combined(with: .opacity))
        .sheet(isPresented: $showGuide) { QuestGuideSheet() }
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

// MARK: - Entrance

private extension View {
    /// Staggered content entrance: each home block fades in and rises a touch,
    /// one after another, on first appear. Inert once `appeared` settles.
    func homeRise(_ index: Int, _ appeared: Bool) -> some View {
        self
            .opacity(appeared ? 1 : 0)
            .offset(y: appeared ? 0 : 18)
            .animation(.spring(response: 0.55, dampingFraction: 0.88).delay(Double(index) * 0.06),
                       value: appeared)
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

/// Row A of the top bar: a warm, time-aware greeting (avatar + eyebrow + name +
/// bell). It is DECORATION, so it leaves on scroll — fading and (driven by the
/// caller's height interpolation) collapsing to zero so the search pill rises.
/// `collapse` 0 = at rest, 1 = gone. Per-element shrinking is gone on purpose:
/// one lockup that cleanly departs reads more professional than three pieces
/// independently resizing.
/// Sub-progress within a [lo, hi] slice of the 0…1 collapse — lets header
/// elements leave in a staggered order instead of all at once.
@inline(__always) private func hBand(_ c: CGFloat, _ lo: CGFloat, _ hi: CGFloat) -> CGFloat {
    min(1, max(0, (c - lo) / (hi - lo)))
}
/// Ease-out so fades/scales settle softly instead of stopping abruptly.
@inline(__always) private func hEaseOut(_ x: CGFloat) -> CGFloat { 1 - pow(1 - x, 2.2) }

/// A hand-inked tapered underline (Canvas), the masthead's signature accent —
/// glides under the active category word via matchedGeometryEffect.
private struct InkStroke: View {
    var color: Color = homeCoral
    var body: some View {
        Canvas { ctx, size in
            var p = Path()
            p.move(to: CGPoint(x: 1, y: size.height * 0.65))
            p.addQuadCurve(to: CGPoint(x: size.width - 1, y: size.height * 0.65),
                           control: CGPoint(x: size.width * 0.5, y: size.height * 0.1))
            ctx.stroke(p, with: .color(color), style: StrokeStyle(lineWidth: 3, lineCap: .round))
        }
    }
}

/// "The Masthead" — an editorial, type-led home header: a folio status line,
/// a two-weight headline (the hero), a manuscript-rule search, and word-tabs
/// underlined by a hand-inked stroke. NO glass container — it lives on the flat
/// background; the absence of chrome is the design. Collapses on scroll via
/// pure render transforms (no layout thrash), keyed off the quantized `collapse`.
private struct MastheadHeader: View {
    let user: User?
    let unread: Int
    let seekingCount: Int
    @Binding var scope: HomeScope
    var collapsed: Bool = false
    let onRoute: (HomeRoute) -> Void
    let onSearch: () -> Void

    @Namespace private var inkNS

    // AA-tuned palette on Telegram-night.
    @Environment(\.colorScheme) private var scheme
    // Masthead colours adapt to the active scheme — the dark values were
    // near-white/near-black and vanished in light mode.
    private var ink: Color   { scheme == .dark ? Color(hex: 0xF2F4F7) : Color(hex: 0x1A1A1A) }
    private var muted: Color { scheme == .dark ? Color(hex: 0x7C899B) : Color(hex: 0x8A8A8E) }
    private var rule: Color  { scheme == .dark ? Color(hex: 0x2A3140) : Color(hex: 0xE3E0DA) }
    private let orange = Color(hex: 0xFF8C61)
    private let violet = Color(hex: 0x7C5CFC)

    // Cached — building a DateFormatter on every render is what froze the scroll.
    private static let folioFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ru_RU")
        f.dateFormat = "EE d MMMM"
        return f
    }()

    private var name: String { user?.displayName.flatMap { $0.isEmpty ? nil : $0 } ?? "" }
    private var loggedIn: Bool { !name.isEmpty }
    private var lineA: String { loggedIn ? t("home.mastheadWelcome", "С возвращением,") : t("home.mastheadFindThin", "Найди") }
    private var word: String { loggedIn ? name : t("home.mastheadFindBold", "друга") }

    private var folio: String {
        let date = Self.folioFormatter.string(from: Date()).uppercased()
        return seekingCount > 0 ? "\(date) · \(seekingCount) " + t("home.folioSeeking", "ИЩУТ ДОМ") : date
    }

    /// Coral wordmark with the violet full-stop — the constant identity glyph.
    private func wordmark(size: CGFloat) -> some View {
        (Text(word).foregroundStyle(homeCoral) + Text(".").foregroundStyle(violet))
            .font(.system(size: size, weight: .black, design: .rounded))
            .lineLimit(1).minimumScaleFactor(0.7)
    }

    var body: some View {
        // Two discrete states (crossfaded by the caller's withAnimation): the full
        // magazine cover, or a compact running bar. No per-scroll re-render.
        VStack(alignment: .leading, spacing: collapsed ? 6 : 10) {
            if collapsed {
                compactTopRow.transition(.opacity)
            } else {
                folioRow.transition(.opacity)
                headline.transition(.opacity)
                searchRule.transition(.opacity)
            }
            wordTabs   // ALWAYS rendered (one instance → ink matchedGeometry safe)
            Spacer(minLength: 0)
        }
    }

    // MARK: Collapsed compact bar

    private var compactTopRow: some View {
        HStack(spacing: 8) {
            wordmark(size: 22)
            Spacer(minLength: 8)
            Button(action: onSearch) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(homeCoral)
                    .frame(width: 40, height: 40)
                    .contentShape(Circle())
            }.buttonStyle(.plain)
            Button { onRoute(.notifications) } label: { bell }.buttonStyle(.plain)
            Button { onRoute(.profile) } label: { avatar }.buttonStyle(.plain)
        }
    }

    // MARK: Folio + actions (expanded)

    private var folioRow: some View {
        HStack(alignment: .center) {
            Text(folio)
                .font(.system(size: 12, weight: .semibold))
                .tracking(2)
                .foregroundStyle(orange)
                .lineLimit(1)
            Spacer(minLength: 8)
            Button { onRoute(.notifications) } label: { bell }.buttonStyle(.plain)
            Button { onRoute(.profile) } label: { avatar }.buttonStyle(.plain)
        }
    }

    private var bell: some View {
        Image(systemName: "bell.fill")
            .font(.system(size: 17, weight: .medium))
            .foregroundStyle(ink)
            .frame(width: 40, height: 40)
            .overlay(alignment: .topTrailing) {
                if unread > 0 {
                    Circle().fill(violet).frame(width: 7, height: 7)
                        .overlay(Circle().stroke(Color.zjBackground, lineWidth: 2))
                        .offset(x: -7, y: 9)
                }
            }
            .contentShape(Circle())
    }

    private var avatar: some View {
        ZStack {
            Circle().fill(homeCoral.opacity(0.14))
            if let url = user?.avatarUrl.flatMap(URL.init(string:)) {
                AsyncImage(url: url) { $0.resizable().scaledToFill() } placeholder: { initialLabel }
            } else { initialLabel }
        }
        .frame(width: 30, height: 30)
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(homeCoral, lineWidth: 1.5))
        .frame(width: 40, height: 40)
        .contentShape(Circle())
    }

    private var initialLabel: some View {
        Text((name.first).map { String($0).uppercased() } ?? "?")
            .font(.system(size: 13, weight: .black))
            .foregroundStyle(homeCoral)
    }

    // MARK: Headline (the hero)

    private var headline: some View {
        VStack(alignment: .leading, spacing: -4) {
            Text(lineA)
                .font(.system(size: 30, weight: .thin, design: .rounded))
                .foregroundStyle(ink)
                .lineLimit(1).minimumScaleFactor(0.7)
            wordmark(size: 30)
        }
    }

    // MARK: Manuscript-rule search

    private var searchRule: some View {
        Button(action: onSearch) {
            VStack(spacing: 7) {
                HStack {
                    Text(t("home.searchGhost", "Кого ищете?"))
                        .font(.system(size: 17))
                        .foregroundStyle(muted)
                    Spacer()
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(homeCoral)
                }
                Rectangle().fill(rule).frame(height: 1)
            }
            .frame(minHeight: 40, alignment: .bottom)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: Word-tab category index

    private var wordTabs: some View {
        HStack(spacing: 20) {
            ForEach(HomeScope.allCases, id: \.self) { s in
                let on = s == scope
                Button {
                    withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) { scope = s }
                } label: {
                    Text(s.label)
                        .font(.system(size: 16, weight: on ? .semibold : .medium))
                        .foregroundStyle(on ? ink : muted)
                        .overlay(alignment: .bottom) {
                            if on {
                                InkStroke()
                                    .frame(height: 6)
                                    .offset(y: 7)
                                    .matchedGeometryEffect(id: "ink", in: inkNS)
                            }
                        }
                        .frame(minHeight: 40)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 0)
        }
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
                    RouterLink {
                        AnimalDetailView(slug: animal.slug)
                    } label: {
                        HomeHeroCard(animal: animal)
                    }
                    .buttonStyle(.plain)
                    .pressable(scale: 0.98)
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
                .animation(.spring(response: 0.35, dampingFraction: 0.8), value: index)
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
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .shadow(color: .black.opacity(0.22), radius: 16, y: 10)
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
            VStack(spacing: 6) {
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
                        .fill(LinearGradient(colors: [shortcut.tint.opacity(0.95), shortcut.tint.opacity(0.7)],
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(width: 52, height: 52)
                        .shadow(color: shortcut.tint.opacity(0.35), radius: 8, y: 4)
                    Image(systemName: shortcut.symbol)
                        .font(.system(size: 21, weight: .semibold))
                        .foregroundStyle(.white)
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
        .pressable(scale: 0.9)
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
                    .frame(width: 144, height: 156)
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
            .frame(width: 144, height: 156)
            .clipShape(UnevenRoundedRectangle(topLeadingRadius: 16, topTrailingRadius: 16,
                                              style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text(animal.title)
                    .font(.system(size: 13, weight: .heavy))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                if !animal.city.isEmpty {
                    Text(animal.city)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .frame(width: 144, alignment: .leading)
        }
        .frame(width: 144)
        .background(Color.zjGroupedElevated,
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .shadow(color: .black.opacity(0.08), radius: 6, y: 3)
    }
}

// MARK: - Search bar

/// Row B — the hero search pill: the bar's PERMANENT identity. Tapping it
/// opens the catalog (the real search surface, so there's one source of truth
/// for queries). A leading location chip is seeded from the live feed; the
/// coral magnifier is the only saturated accent. On scroll it docks (52→48pt)
/// as the greeting above it leaves. Recessed neutral fill ON the bar's single
/// glass — never a second pane (that would seam).
/// The home header's backing: a frosted panel whose BOTTOM corners are curved
/// (top stays full-bleed under the status bar) with a soft floating shadow, and
/// a gentle light that sweeps along the curved bottom edge. The sweep is purely
/// time-based (never scroll-driven) so it can't relayout the feed.
// MARK: - Scope taxonomy + scope-empty

/// Home feed scope, mapped to the `Species` taxonomy. `.all` = no filter.
enum HomeScope: CaseIterable, Hashable {
    case all, cats, dogs, other

    var label: String {
        switch self {
        case .all:   return t("catalog.all",   "Все")
        case .cats:  return t("catalog.cats",  "Кошки")
        case .dogs:  return t("catalog.dogs",  "Собаки")
        case .other: return t("catalog.other", "Другие")
        }
    }
    var species: Species? {
        switch self {
        case .all:   return nil
        case .cats:  return .cat
        case .dogs:  return .dog
        case .other: return .other
        }
    }
}

/// Shown when a scope filters the feed down to nothing.
private struct HomeScopeEmpty: View {
    let onReset: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "pawprint")
                .font(.system(size: 30, weight: .semibold))
                .foregroundStyle(.secondary)
            Text(t("home.scopeEmpty", "Здесь пока пусто"))
                .font(.system(size: 15, weight: .heavy))
                .foregroundStyle(.primary)
            Button(t("catalog.all", "Все")) { onReset() }
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(homeCoral)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 32)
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


