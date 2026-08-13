import SwiftUI

/// Top-level switch: splash while we validate the stored session, then
/// either the auth flow or the signed-in tab bar.
struct RootView: View {
    @EnvironmentObject private var auth: AuthStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @ObservedObject private var remoteConfig = RemoteConfig.shared

    var body: some View {
        ZStack {
            if remoteConfig.config?.forcesUpdate == true {
                ForceUpdateView(storeURL: remoteConfig.config?.storeURL)
            } else if showLaunch {
                // Hold the branded splash while we validate the session AND
                // warm the first content (so the user never lands on empty
                // tabs). On a transient boot failure we keep the splash but
                // swap the spinner for a status line + Retry, rather than
                // dissolving into a blank signed-in shell.
                LaunchView(
                    message: auth.bootError,
                    isError: auth.bootError != nil,
                    onRetry: auth.bootError != nil
                        ? { Task { await auth.bootstrap() } }
                        : nil
                )
                .transition(launchHandoff)
            } else {
                switch auth.phase {
                case .loading:
                    // Covered by showLaunch above; this is just exhaustiveness.
                    LaunchView().transition(launchHandoff)
                case .signedOut:
                    AuthGateView()
                        .transition(launchHandoff)
                case let .signedIn(user):
                    SignedInView(user: user)
                        .transition(launchHandoff)
                }
            }
        }
        // Smooth crossfade + gentle scale as the splash hands off to the
        // resolved app, instead of a hard cut.
        .animation(.easeInOut(duration: 0.45), value: handoffKey)
        // Tap anywhere outside a field dismisses the keyboard, app-wide
        // (window-level, idempotent — covers login, tabs, sheets).
        .dismissKeyboardOnTap()
        .task(id: bootGateActive) {
            // Arm a safety cap only while the boot gate is up. If the gate
            // clears (bootReady / signed-out / bootError) the task is
            // cancelled and the cap never trips. On expiry we DON'T force the
            // splash away — we ask the store to surface a retryable bootError,
            // so the screen offers Retry instead of an empty app.
            guard bootGateActive else { return }
            try? await Task.sleep(nanoseconds: 12_000_000_000)
            if !Task.isCancelled { auth.markBootTimedOut() }
        }
    }

    /// The splash stays up while the session is resolving, or while a signed-in
    /// session is still warming its first content — including when a transient
    /// boot error needs the Retry affordance shown over the branded backdrop.
    private var showLaunch: Bool {
        if auth.bootError != nil { return true }
        switch auth.phase {
        case .loading: return true
        case .signedIn: return !auth.bootReady
        case .signedOut: return false
        }
    }

    /// True while the safety cap should be armed: we're gating boot and no
    /// retryable error has surfaced yet.
    private var bootGateActive: Bool {
        auth.bootError == nil && showLaunch
    }

    /// Crossfade + a touch of scale so the launch sequence dissolves into the
    /// app rather than snapping. The splash shrinks slightly as it leaves; the
    /// app eases up from a hair below full size. Under Reduce Motion we drop
    /// the scale and hand off with a plain crossfade.
    private var launchHandoff: AnyTransition {
        if reduceMotion { return .opacity }
        return .asymmetric(
            insertion: .opacity.combined(with: .scale(scale: 1.02)),
            removal: .opacity.combined(with: .scale(scale: 0.98))
        )
    }

    /// A single value that flips whenever the visible top-level branch should
    /// change, so `.animation(value:)` drives exactly the splash→app handoff.
    private var handoffKey: Int {
        if showLaunch { return auth.bootError != nil ? 1 : 0 }
        switch auth.phase {
        case .loading: return 0
        case .signedOut: return 2
        case .signedIn: return 3
        }
    }
}

/// First launch shows onboarding once, then the login screen.
struct AuthGateView: View {
    @AppStorage("zj_onboarding_seen") private var onboardingSeen = false

    var body: some View {
        if onboardingSeen {
            LoginView()
        } else {
            OnboardingView(onFinish: { onboardingSeen = true })
        }
    }
}

/// The signed-in app: five tab items — Home, Catalog, the Zoya launcher
/// (center), Chats and the Telegram-style Profile, which carries every
/// secondary section that used to live in «Ещё».
struct SignedInView: View {
    let user: User
    /// Injected app-wide so every screen reached from any tab — including
    /// the «Ещё» menu's pushed sections — has ProfileStore in its environment.
    /// Without this, opening Settings/Support from the menu crashed with
    /// "No ObservableObject of type ProfileStore found".
    @EnvironmentObject private var auth: AuthStore
    @EnvironmentObject private var realtime: RealtimeStore
    @EnvironmentObject private var loc: LocStore
    @AppStorage("pref.theme") private var theme = "system"
    @StateObject private var profileStore = ProfileStore()
    /// Bound tab selection; the shell fires a selection haptic on change.
    @State private var tab = ProcessInfo.processInfo.environment["ZJ_OPEN_PROFILE"] == "1" ? 4 : 0
    /// Zoya support-assistant cover, opened from the center tab-bar item.
    @State private var showZoya = false
    /// Guided app tour — started from the Home offer; drives the real tabs.
    @ObservedObject private var tour = AppTourBus.shared
    /// App-wide round-video playback: the floating mini-player is hosted HERE so
    /// it keeps playing + follows you across tabs / when you leave the chat.
    @ObservedObject private var circlePlayback = CirclePlaybackBus.shared

    private var scheme: ColorScheme? {
        switch theme {
        case "light": return .light
        case "dark": return .dark
        default: return nil
        }
    }

    var body: some View {
        let env = AppEnvironment(auth: auth, realtime: realtime,
                                 profile: profileStore, loc: loc, colorScheme: scheme)
        // UIKit UITabBarController shell (not SwiftUI TabView) so a pushed chat
        // can hide the tab bar with the native slide. Stage 1: only the Chats
        // tab is router-driven; the other four host their existing SwiftUI nav
        // with the UIKit bar hidden, so they look and behave exactly as before.
        // The "Ещё" hub folded into the Telegram-style Profile, freeing the
        // center slot for Zoya — a launcher item (action) that opens the
        // assistant cover instead of switching tabs.
        return AppShell(
            selection: $tab,
            env: env,
            tabs: [
                AppTab(tag: 0, title: t("tabs.home", "Главная"),
                       systemImage: "house.fill", hidesNavBar: false) { router in
                    AnyView(env.inject(HomeFeedView()).environment(\.router, router))
                },
                AppTab(tag: 1, title: t("tabs.catalog", "Каталог"),
                       systemImage: "pawprint.fill", hidesNavBar: false) { router in
                    AnyView(env.inject(CatalogView()).environment(\.router, router))
                },
                AppTab(tag: 2, title: "Zoya",
                       systemImage: "bubbles.and.sparkles.fill", hidesNavBar: true,
                       action: { showZoya = true }) { _ in
                    AnyView(Color.clear)
                },
                AppTab(tag: 3, title: t("tabs.chats", "Чаты"),
                       systemImage: "bubble.left.and.bubble.right.fill", hidesNavBar: false) { router in
                    AnyView(env.inject(ChatListView()).environment(\.router, router))
                },
                AppTab(tag: 4, title: t("tabs.profile", "Профиль"),
                       systemImage: "person.crop.circle.fill", hidesNavBar: false) { router in
                    AnyView(env.inject(ProfileView(staffHint: user.isStaff == true)).environment(\.router, router))
                },
            ],
            badge: { tag in
                tag == 3 && realtime.chatUnread > 0 ? String(realtime.chatUnread) : nil
            }
        )
        .ignoresSafeArea()
        .id(theme)
        .overlay {
            if tour.active {
                AppTourOverlay(tab: $tab)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.25), value: tour.active)
        .fullScreenCover(isPresented: $showZoya) { ZoyaChatView() }
        .task { PushRegistrar.register() }
        .dismissKeyboardOnTap()
        // Floating round-video mini-player, hosted at the signed-in root so it
        // keeps playing and follows you across tabs / out of the chat. Shows
        // only once the sounding round's own bubble has scrolled off-screen.
        .overlay {
            if circlePlayback.isActive && !circlePlayback.sourceVisible {
                CircleMiniPlayer(bus: circlePlayback) {
                    circlePlayback.onReturnToSource?()
                }
                .transition(.scale.combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.85),
                   value: circlePlayback.sourceVisible)
    }
}

private extension View {
    /// Liquid-glass bottom tab bar via system materials. Gated to iOS 16+
    /// where the toolbar-background APIs exist; older systems get the
    /// default opaque bar.
    @ViewBuilder
    func glassTabBar() -> some View {
        if #available(iOS 26.0, *) {
            // iOS 26 renders the tab bar as native Liquid Glass automatically
            // when built with the iOS 26 SDK — don't override its background.
            self
        } else if #available(iOS 16.0, *) {
            self
                .toolbarBackground(.ultraThinMaterial, for: .tabBar)
                .toolbarBackground(.visible, for: .tabBar)
        } else {
            self
        }
    }
}

/// The "Ещё" hub. Selecting a row swaps this view's content to the chosen
/// section (sliding in from the right) instead of pushing onto a stack.
///
/// Single nav bar + no nesting is the tricky part: most section views own
/// their OWN NavigationStack (and we may not edit them). A SwiftUI
/// NavigationStack nested inside another stack's `navigationDestination`
/// traps, so we never keep two stacks on screen at once:
///   • the menu itself lives in its own NavigationStack (only while shown);
///   • a self-stacking section is rendered DIRECTLY — its own stack is then
///     the single stack on screen — with an overlaid glass back chevron;
///   • a bare section (no inner stack) is wrapped in a fresh NavigationStack
///     here that supplies the one bar plus a leading back button.
struct MoreMenuView: View {
    let isStaff: Bool
    @State private var route: MoreRoute? = nil
    /// The staff Работа mini-app launches full-screen (its own tabs + chrome),
    /// so it's a cover — NOT a swapped-in section page like the other rows.
    @State private var showWork = false
    /// ZooQuest launches full-screen with its own liquid-glass bar — also a cover.
    @State private var showZooQuest = false

    var body: some View {
        ZStack {
            if let route {
                section(route)
                    .transition(.move(edge: .trailing))
            } else {
                menu
                    .transition(.move(edge: .leading))
            }
        }
        .fullScreenCover(isPresented: $showWork) {
            WorkMiniAppView()
        }
        .fullScreenCover(isPresented: $showZooQuest) {
            ZooQuestView()
        }
    }

    private var menu: some View {
        NavigationStack {
            ZStack {
                GlassBackdrop()
                List {
                    Section(t("more.section.community", "Сообщество")) {
                        row(.shelters); row(.lostPets); row(.volunteer); row(.curators); row(.channels)
                    }
                    Section(t("more.section.shop", "Магазин")) {
                        row(.shop); row(.sellers)
                    }
                    Section(t("more.section.play", "Игры")) {
                        Button {
                            var tx = Transaction(); tx.disablesAnimations = true
                            withTransaction(tx) { showZooQuest = true }
                        } label: {
                            Label("ZooQuest", systemImage: "map.circle.fill")
                                .foregroundStyle(.primary)
                                .padding(.vertical, 12).padding(.horizontal, 6)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .listRowInsets(EdgeInsets(top: 4, leading: 14, bottom: 4, trailing: 14))
                        .listRowBackground(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(.ultraThinMaterial)
                                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .strokeBorder(.white.opacity(0.12), lineWidth: 0.5))
                                .padding(.vertical, 3))
                        .listRowSeparator(.hidden)
                    }
                    Section(t("more.section.info", "Информация")) {
                        row(.directory); row(.articles); row(.clinics); row(.contacts)
                    }
                    Section(t("more.section.account", "Аккаунт")) {
                        row(.notifications); row(.search); row(.saved); row(.paws); row(.myAnimals); row(.settings)
                    }
                    if isStaff {
                        Section(t("more.section.staff", "Персонал")) { row(.work) }
                        Section(t("more.section.admin", "Администрирование")) { row(.admin) }
                    }
                }
                .glassListChrome()
            }
            .navigationTitle(t("publicProfile.more", "Ещё"))
        }
    }

    /// Renders the chosen section inside the ONE menu-owned NavigationStack,
    /// with a leading "back to menu" button. Sections mark themselves with
    /// `.sectionNavStack()` + read `inMoreMenu`, so they don't add a second
    /// stack here (which is what gave every card→detail two back buttons).
    /// The back-to-menu button lives on the section root only, so a pushed
    /// detail shows just its own system back.
    @ViewBuilder
    private func section(_ route: MoreRoute) -> some View {
        NavigationStack {
            route.destination
                .environment(\.inMoreMenu, true)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button(action: back) {
                            Label(t("common.back", "Назад"), systemImage: "chevron.backward")
                        }
                    }
                }
        }
    }

    private func row(_ route: MoreRoute) -> some View {
        // A Button (not a NavigationLink) drives the state-swap, so no path
        // push and no nested stack ever occurs. The glass lives in
        // .listRowBackground (behind, non-interactive) so the whole row
        // stays reliably tappable.
        Button {
            if route == .work {
                var tx = Transaction(); tx.disablesAnimations = true
                withTransaction(tx) { showWork = true }
            } else {
                withAnimation(.easeInOut(duration: 0.28)) { self.route = route }
            }
        } label: {
            Group {
                if route == .work {
                    Label { Text(localizedTitle(route)) } icon: { WorkAppIcon(size: 28) }
                } else {
                    Label(localizedTitle(route), systemImage: route.icon)
                }
            }
                .foregroundStyle(.primary)
                .padding(.vertical, 12)
                .padding(.horizontal, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowInsets(EdgeInsets(top: 4, leading: 14, bottom: 4, trailing: 14))
        .listRowBackground(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(.white.opacity(0.12), lineWidth: 0.5))
                .padding(.vertical, 3)
        )
        .listRowSeparator(.hidden)
    }

    /// Localized row/section title for a route. Lives on the @MainActor View
    /// (not on `MoreRoute`, which is a plain non-isolated enum where `t(...)`
    /// can't be called); the enum's `title` supplies the Russian fallback.
    private func localizedTitle(_ route: MoreRoute) -> String {
        switch route {
        case .shelters: return t("profile.shelters", route.title)
        case .lostPets: return t("home.shortLostPets", route.title)
        case .volunteer: return t("more.volunteer", route.title)
        case .curators: return t("more.curators", route.title)
        case .channels: return t("home.channelsTitle", route.title)
        case .shop: return t("more.shop", route.title)
        case .sellers: return t("more.sellers", route.title)
        case .sellerDashboard: return t("more.sellerDashboard", route.title)
        case .directory: return t("home.directoryTitle", route.title)
        case .articles: return t("more.articles", route.title)
        case .clinics: return t("more.clinics", route.title)
        case .contacts: return t("more.contacts", route.title)
        case .notifications: return t("notifications.title", route.title)
        case .search: return t("more.search", route.title)
        case .saved: return t("tabs.saved", route.title)
        case .paws: return t("more.paws", route.title)
        case .myAnimals: return t("profileOwner.rowMyListings", route.title)
        case .settings: return t("profile.settings", route.title)
        case .work: return t("work.title", route.title)
        case .admin: return t("more.admin", route.title)
        }
    }

    private func back() {
        withAnimation(.easeInOut(duration: 0.28)) { route = nil }
    }
}

enum MoreRoute: String, Identifiable, Hashable {
    case shelters, lostPets, volunteer, curators, channels
    case shop, sellers, sellerDashboard
    case directory, articles, clinics, contacts
    case notifications, search, saved, paws, myAnimals, settings
    case work
    case admin

    var id: String { rawValue }

    var title: String {
        switch self {
        case .shelters: return "Приюты"
        case .lostPets: return "Потеряшки"
        case .volunteer: return "Волонтёрство"
        case .curators: return "Кураторство"
        case .channels: return "Каналы"
        case .shop: return "Магазин товаров"
        case .sellers: return "Продавцы"
        case .sellerDashboard: return "Кабинет продавца"
        case .directory: return "Справочник"
        case .articles: return "Статьи"
        case .clinics: return "Клиники 24/7"
        case .contacts: return "Контакты"
        case .notifications: return "Уведомления"
        case .search: return "Поиск"
        case .saved: return "Избранное"
        case .paws: return "Лапки"
        case .myAnimals: return "Мои объявления"
        case .settings: return "Настройки"
        case .work: return "Работа"
        case .admin: return "Админ-панель"
        }
    }

    var icon: String {
        switch self {
        case .shelters: return "house.lodge.fill"
        case .lostPets: return "exclamationmark.magnifyingglass"
        case .volunteer: return "hand.raised.fill"
        case .curators: return "heart.text.square.fill"
        case .channels: return "megaphone.fill"
        case .shop: return "bag.fill"
        case .sellers: return "storefront.fill"
        case .sellerDashboard: return "chart.bar.fill"
        case .directory: return "book.closed.fill"
        case .articles: return "doc.richtext.fill"
        case .clinics: return "cross.case.fill"
        case .contacts: return "phone.fill"
        case .notifications: return "bell.fill"
        case .search: return "magnifyingglass"
        case .saved: return "heart.fill"
        case .paws: return "pawprint.circle.fill"
        case .myAnimals: return "list.bullet.rectangle.fill"
        case .settings: return "gearshape.fill"
        case .work: return "checklist"
        case .admin: return "lock.shield.fill"
        }
    }

    @ViewBuilder var destination: some View {
        switch self {
        case .shelters: SheltersListView()
        case .lostPets: LostAnimalsView()
        case .volunteer: VolunteerView()
        case .curators: CuratorsView()
        case .channels: ChannelsListView()
        case .shop: ShopView()
        case .sellers: SellersListView()
        case .sellerDashboard: SellerDashboardView()
        case .directory: DirectoryView()
        case .articles: ArticlesView()
        case .clinics: ClinicsView()
        case .contacts: ContactsView()
        case .notifications: NotificationsView()
        case .search: SearchView()
        case .saved: SavedView()
        case .paws: PawsView()
        case .myAnimals: MyAnimalsView()
        case .settings: SettingsView()
        case .work: WorkMiniAppView()
        case .admin: AdminHomeView()
        }
    }
}
