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
    /// Active listings across the whole catalog, not just this page.
    @Published var totalSeeking = 0
    /// Volunteer missions still open; nil until we know, so the invitation
    /// card can stay quiet rather than claim zero.
    @Published var openTasks: Int?
    /// How full the signed-in profile is; nil until `/users/me/` has said.
    @Published var completion: ProfileCompletion?
    /// True for the beat right after the profile crosses into 100% with the
    /// app open, so the nudge can take a victory lap before it retires. Set in
    /// the SAME turn as `completion`, otherwise the card would unmount on the
    /// "complete" pass and flash back in on the "celebrating" one.
    @Published var completionCelebrating = false
    @Published var loading = false
    @Published var error: String?

    /// True once the SERVER has answered this session. A percentage seeded
    /// from the boot cache does not count: celebrating off a stale
    /// "unfinished" would fire the burst again on every launch after the
    /// profile was actually finished.
    private var completionConfirmed = false
    private var celebrationTask: Task<Void, Never>?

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
            if totalSeeking == 0 { totalSeeking = cached.count }
        }
        if adoptionRequests.isEmpty,
           let cached: [AdoptionRequest] = ResponseCache.shared.list(for: HomeAPI.adoptionRequestsCacheKey) {
            adoptionRequests = cached
        }
        if openTasks == nil,
           let cached: [Mission] = ResponseCache.shared.list(for: HomeAPI.openMissionsCacheKey) {
            openTasks = cached.filter { $0.status == .open }.count
        }
        seedCompletionFromCache()

        // Feed is the primary content; the requests list, the unread badge, the
        // mission count and the profile percentage are soft extras, so a
        // failure there never blanks the whole screen.
        async let requests = (try? await HomeAPI.fetchAdoptionRequests()) ?? []
        async let unread = (try? await HomeAPI.fetchUnreadCount()) ?? 0
        async let missions = try? await HomeAPI.fetchOpenMissions()
        async let profile = try? await HomeAPI.fetchProfileCompletion()
        do {
            let page = try await HomeAPI.fetchFeedPage()
            feed = page.animals
            totalSeeking = page.total
        } catch {
            if feed.isEmpty { self.error = zjErrorMessage(error) }
        }
        adoptionRequests = await requests
        unreadCount = await unread
        // Only overwrite the cached count when the call actually came back —
        // a failed fetch must not silently zero the live number.
        if let open = await missions {
            openTasks = open.filter { $0.status == .open }.count
        }
        if let fresh = await profile { applyCompletion(fresh) }
        // Seed the live badge from the fetched count; the user socket keeps it
        // current after this.
        RealtimeStore.shared.seedUnread(unreadCount)
        loading = false
    }

    func refresh() async { await load() }

    /// Re-reads how full the profile is. Called when the editor closes, which
    /// is the one moment the answer can change while the app is open. A failed
    /// read keeps the last-known state — nudging someone with a stale 0% would
    /// be worse than saying nothing.
    func loadCompletion() async {
        seedCompletionFromCache()
        guard let fresh = try? await HomeAPI.fetchProfileCompletion() else { return }
        applyCompletion(fresh)
    }

    /// Paints the last-known percentage from the `/users/me/` body AuthStore
    /// cached at boot, so the ring is never blank while the live read is still
    /// in flight. Never overwrites an answer the server has already given.
    private func seedCompletionFromCache() {
        guard completion == nil,
              let cached: User = ResponseCache.shared.object(for: AuthStore.meCacheKey),
              let known = cached.profileCompletion else { return }
        withAnimation(.spring(response: 0.5, dampingFraction: 0.9)) { completion = known }
    }

    /// Stores a server answer and, when the fifth item has just landed with the
    /// app open, lets the card take a victory lap before the host retires it.
    private func applyCompletion(_ fresh: ProfileCompletion) {
        // Only a profile the SERVER already told us was unfinished can be
        // "finished just now": a first read that lands on 100%, or one that
        // corrects a stale cache, has nothing to applaud.
        let justFinished = completionConfirmed
            && (completion.map { !$0.isComplete } ?? false)
            && fresh.isComplete
        completionConfirmed = true
        // Both in one turn, or the card would unmount on the "complete" pass
        // and flash back in on the "celebrating" one.
        withAnimation(.spring(response: 0.5, dampingFraction: 0.9)) {
            completion = fresh
            if justFinished { completionCelebrating = true }
        }
        guard justFinished else { return }
        celebrationTask?.cancel()
        celebrationTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_600_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.4)) { self?.completionCelebrating = false }
        }
    }
}

// MARK: - Home feed screen

/// The main landing tab, composed as an issue of a magazine: the masthead,
/// a swipeable full-height portrait of one pet who is waiting, the live
/// numbers underneath it, the invitation to volunteer, the mosaic of places
/// to go, the newest listings, and a closing way into the catalog.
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
    /// Profile-completion nudge: the editor it opens, and whether it was put
    /// away — for this session only, so it comes back on a later visit while
    /// the profile is still under 100%.
    @State private var showProfileEditor = false
    @State private var nudgeDismissed = false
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
    private var scopedFresh: [Animal] { Array(scopedFeed.prefix(10)) }

    /// The nudge shows while the profile is unfinished and the user hasn't
    /// waved it away this session — plus the extra beat it needs to celebrate
    /// reaching 100% before it takes itself off the page for good.
    private var showsProfileNudge: Bool {
        guard !nudgeDismissed, let c = model.completion else { return false }
        return !c.isComplete || model.completionCelebrating
    }

    var body: some View {
            ScrollView {
                VStack(spacing: 0) {
                    ScrollOffsetReporter(space: "homeScroll")

                    let entryNotices = notices
                    if !entryNotices.isEmpty {
                        HomeNoticeRail(notices: entryNotices)
                            .padding(.top, 4)
                    }

                    StoriesBarView()

                    if currentUser?.isStaff == true { staffWorkLauncher }

                    // Personal business, so it sits with the notices rather
                    // than inside the feed — a failed feed must not take the
                    // one prompt a brand-new account needs off the page.
                    profileNudge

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
                .padding(.bottom, 42)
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
                    seekingCount: model.totalSeeking,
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
                // The same five fields can be filled from the Profile tab, so
                // re-read the percentage whenever home comes back into view —
                // otherwise the card sits on a number the user has moved past.
                // Only while the card can still act on the answer, and never
                // on the very first appear (`load()` is already asking).
                if !nudgeDismissed, model.completion?.isComplete == false {
                    Task { await model.loadCompletion() }
                }
                guard !appeared else { return }
                if reduceMotion { appeared = true }
                else { withAnimation(.spring(response: 0.5, dampingFraction: 0.9)) { appeared = true } }
            }
        // Closing the editor is the moment the answer changes, so re-read it
        // there rather than waiting for the next feed load.
        .sheet(isPresented: $showProfileEditor,
               onDismiss: { Task { await model.loadCompletion() } }) {
            HomeProfileEditorHost()
                .environment(\.router, nil)
        }
        .sheet(isPresented: $showNewListing, onDismiss: { isCreating = false }) {
            NewAnimalView(onCreated: { handleCreated($0) })
                .environment(\.router, nil)
        }
        .sheet(isPresented: $showGuide) { QuestGuideSheet() }
        .fullScreenCover(isPresented: $showWork) { WorkMiniAppView() }
        .sheet(item: $route) { r in
            // A modal is its own world: clear the router so any router-aware
            // view inside navigates within the sheet's own NavigationStack
            // instead of pushing behind the sheet onto the tab's UIKit stack.
            r.destination
                .environment(\.router, nil)
                // Profile hides its own nav bar and rides a full-bleed
                // refreshable scroll, so the sheet grabber is the only way out
                // and it's easily lost on the vibrant hero. Give that route an
                // explicit, always-hittable close; other routes keep their own
                // chrome and the standard drag indicator.
                .presentationDragIndicator(r == .profile ? .hidden : .visible)
                .overlay(alignment: .top) {
                    if r == .profile {
                        Button { route = nil } label: {
                            Image(systemName: "chevron.down")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 40, height: 40)
                                .background(.ultraThinMaterial, in: Circle())
                                .overlay(Circle().strokeBorder(.white.opacity(0.25), lineWidth: 1))
                                .shadow(color: .black.opacity(0.2), radius: 6, y: 3)
                        }
                        .buttonStyle(.plain)
                        .padding(.top, 10)
                        .accessibilityLabel(t("common.close", "Закрыть"))
                    }
                }
        }
    }

    // MARK: - Profile-completion nudge

    @ViewBuilder
    private var profileNudge: some View {
        if showsProfileNudge, let completion = model.completion {
            HomeProfileNudge(
                completion: completion,
                celebrating: model.completionCelebrating,
                reduceMotion: reduceMotion,
                onFill: { showProfileEditor = true },
                onDismiss: { withAnimation(.easeOut(duration: 0.25)) { nudgeDismissed = true } }
            )
            .padding(.top, 12)
            .transition(.opacity.combined(with: .move(edge: .top)))
        }
    }

    // MARK: - The page

    @ViewBuilder
    private var content: some View {
        let hero = scopedHero
        let fresh = scopedFresh

        if !hero.isEmpty {
            HomeHeroDeck(animals: hero, reduceMotion: reduceMotion)
                .padding(.top, 6)
                .homeRise(0, appeared, reduceMotion)
        }

        HomePulseStrip(seeking: model.totalSeeking > 0 ? model.totalSeeking : model.feed.count,
                       tasks: model.openTasks,
                       city: model.dominantCity)
            .padding(.top, hero.isEmpty ? 10 : 16)
            .homeRise(1, appeared, reduceMotion)

        if model.adoptionBadge(myId: myId) > 0 {
            HomeAdoptionCard(
                badge: model.adoptionBadge(myId: myId),
                subtitle: model.adoptionSubtitle(myId: myId)
            ) { route = .adoption }
            .padding(.top, 18)
            .homeRise(2, appeared, reduceMotion)
        }

        HomeVolunteerInvite(openTasks: model.openTasks,
                            reduceMotion: reduceMotion) { route = .volunteer }
            .padding(.top, 22)
            .homeRise(3, appeared, reduceMotion)

        VStack(spacing: 14) {
            HomeSectionHeader(kicker: t("home.whereTo", "Куда пойти"))
            HomeMosaic(reduceMotion: reduceMotion) { route = HomeRoute($0) }
        }
        .padding(.top, 30)
        .homeRise(4, appeared, reduceMotion)

        if fresh.isEmpty {
            HomeScopeEmpty { withAnimation(.spring(response: 0.4, dampingFraction: 0.9)) { scope = .all } }
                .padding(.top, 28)
        } else {
            VStack(spacing: 14) {
                HomeSectionHeader(
                    kicker: scope == .all ? t("home.freshAll", "Новые питомцы") : scope.label,
                    ctaLabel: t("catalog.all", "Все"),
                    onCta: { route = .catalog }
                )
                HomeFreshRail(animals: fresh, reduceMotion: reduceMotion) { route = .catalog }
            }
            .padding(.top, 30)
            .homeRise(5, appeared, reduceMotion)
        }

        HomeClosing { route = .catalog }
            .padding(.top, 32)
            .homeRise(6, appeared, reduceMotion)
    }

    // MARK: - Notices

    /// Everything the app wants to say on entry, in priority order. They ride
    /// one swipeable rail so four announcements can never bury the content.
    private var notices: [HomeNotice] {
        var out: [HomeNotice] = []

        if remote.config?.suggestsUpdate == true {
            out.append(HomeNotice(
                id: "update",
                symbol: "arrow.down.app.fill",
                colors: [Color(hex: 0x34C759), Color(hex: 0x30B0C7)],
                title: t("update.availableTitle", "Доступна новая версия"),
                subtitle: t("update.availableSub", "Обновите Zoojoy — новые функции уже ждут"),
                actionLabel: t("update.get", "Обновить"),
                action: { if let url = remote.config?.storeURL { UIApplication.shared.open(url) } }
            ))
        }

        if let a = remote.config?.announcement, a.enabled, a.id != announceDismissed {
            out.append(HomeNotice(
                id: "announce-\(a.id)",
                symbol: "megaphone.fill",
                colors: [HomePalette.coral, Color(hex: 0xFFB86B)],
                title: a.title,
                subtitle: a.text,
                action: {
                    if let url = URL(string: a.url), !a.url.isEmpty { UIApplication.shared.open(url) }
                },
                onDismiss: { announceDismissed = a.id }
            ))
        }

        if !tourDone, remote.config?.flag("tour_enabled") ?? true {
            out.append(HomeNotice(
                id: "tour",
                symbol: "safari.fill",
                colors: [HomePalette.violet, HomePalette.coral],
                title: t("home.tourTitle", "Первый раз в Zoojoy?"),
                subtitle: t("home.tourSub", "Пройдите быстрый тур по всему приложению"),
                actionLabel: t("home.tourStart", "Начать"),
                action: { AppTourBus.shared.start() }
            ))
        }

        if !guideDismissed, remote.config?.flag("guide_banner_enabled") ?? true {
            out.append(HomeNotice(
                id: "guide",
                symbol: "questionmark.bubble.fill",
                colors: [HomePalette.coral, HomePalette.violet],
                title: remote.config?.text("home_guide_title")
                    ?? t("home.guideTitle", "Пропал питомец? Нашли животное?"),
                subtitle: remote.config?.text("home_guide_sub")
                    ?? t("home.guideSub", "Узнайте, как правильно сообщить об этом"),
                actionLabel: t("home.guideShow", "Гайд"),
                action: { showGuide = true },
                onDismiss: { withAnimation(.easeOut(duration: 0.2)) { guideDismissed = true } }
            ))
        }

        return out
    }

    // MARK: - Staff launcher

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

    // MARK: - Create

    /// New listing just posted: drop it at the top of the feed instantly
    /// (so it appears with the hero/rail without waiting for a reload) and
    /// flash a self-dismissing thank-you toast.
    private func handleCreated(_ detail: AnimalDetail) {
        isCreating = false
        let card = Animal(detail: detail)
        withAnimation(.spring(response: 0.5, dampingFraction: 0.82)) {
            model.feed.removeAll { $0.id == card.id }
            model.feed.insert(card, at: 0)
            model.totalSeeking += 1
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
                LinearGradient(colors: [HomePalette.ember, HomePalette.coral],
                               startPoint: .topLeading, endPoint: .bottomTrailing),
                in: Capsule()
            )
            .shadow(color: HomePalette.coral.opacity(0.4), radius: 12, y: 6)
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
        (Text(word).foregroundStyle(HomePalette.coral) + Text(".").foregroundStyle(HomePalette.violet))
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
                    .foregroundStyle(HomePalette.coral)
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
                .foregroundStyle(HomePalette.ember)
                .lineLimit(1)
            Spacer(minLength: 8)
            Button { onRoute(.notifications) } label: { bell }.buttonStyle(.plain)
            Button { onRoute(.profile) } label: { avatar }.buttonStyle(.plain)
        }
    }

    private var bell: some View {
        Image(systemName: "bell.fill")
            .font(.system(size: 17, weight: .medium))
            .foregroundStyle(HomePalette.ink)
            .frame(width: 40, height: 40)
            .overlay(alignment: .topTrailing) {
                if unread > 0 {
                    Circle().fill(HomePalette.violet).frame(width: 7, height: 7)
                        .overlay(Circle().stroke(Color.zjBackground, lineWidth: 2))
                        .offset(x: -7, y: 9)
                }
            }
            .contentShape(Circle())
    }

    private var avatar: some View {
        ZStack {
            Circle().fill(HomePalette.coral.opacity(0.14))
            if let url = user?.avatarUrl.flatMap(URL.init(string:)) {
                AsyncImage(url: url) { $0.resizable().scaledToFill() } placeholder: { initialLabel }
            } else { initialLabel }
        }
        .frame(width: 30, height: 30)
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(HomePalette.coral, lineWidth: 1.5))
        .frame(width: 40, height: 40)
        .contentShape(Circle())
    }

    private var initialLabel: some View {
        Text((name.first).map { String($0).uppercased() } ?? "?")
            .font(.system(size: 13, weight: .black))
            .foregroundStyle(HomePalette.coral)
    }

    // MARK: Headline (the hero)

    private var headline: some View {
        VStack(alignment: .leading, spacing: -4) {
            Text(lineA)
                .font(.system(size: 30, weight: .thin, design: .rounded))
                .foregroundStyle(HomePalette.ink)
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
                        .foregroundStyle(HomePalette.muted)
                    Spacer()
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(HomePalette.coral)
                }
                Rectangle().fill(HomePalette.rule).frame(height: 1)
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
                        .foregroundStyle(on ? HomePalette.ink : HomePalette.muted)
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
                .foregroundStyle(HomePalette.coral)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 32)
    }
}

// MARK: - Cold-load skeleton

/// Home-shaped placeholder shown only on a cold load (no cache yet): the tall
/// hero, the numbers line, the invitation block, the mosaic and the rail — so
/// the page looks already-built and real data swaps in without a layout shift.
private struct HomeSkeleton: View {
    private var heroWidth: CGFloat { max(220, UIScreen.main.bounds.width - 76) }
    private var heroHeight: CGFloat { min(heroWidth * 1.14, 400) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            RoundedRectangle(cornerRadius: 30, style: .continuous)
                .fill(Color(.systemGray5))
                .frame(width: heroWidth, height: heroHeight)
                .padding(.horizontal, 20)
                .padding(.top, 6)

            HStack(spacing: 24) {
                SkeletonBar(width: 62, height: 30)
                SkeletonBar(width: 62, height: 30)
                Spacer()
            }
            .padding(.horizontal, 20)
            .padding(.top, 22)

            RoundedRectangle(cornerRadius: 30, style: .continuous)
                .fill(Color(.systemGray5))
                .frame(height: 250)
                .padding(.horizontal, 20)
                .padding(.top, 22)

            HStack(spacing: 10) {
                ForEach(0..<2, id: \.self) { _ in
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .fill(Color(.systemGray5))
                        .frame(height: 100)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 22)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(0..<4, id: \.self) { _ in
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .fill(Color(.systemGray5))
                            .frame(width: 158, height: 212)
                    }
                }
                .padding(.horizontal, 20)
            }
            .padding(.top, 24)
        }
        .shimmering()
        .accessibilityHidden(true)
    }
}
