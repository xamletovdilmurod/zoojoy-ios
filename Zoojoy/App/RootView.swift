import SwiftUI

/// Top-level switch: splash while we validate the stored session, then
/// either the auth flow or the signed-in tab bar.
struct RootView: View {
    @EnvironmentObject private var auth: AuthStore
    /// Once the safety timer fires we stop showing the splash even if the
    /// store is still `.loading`, so the app can never hang on launch.
    @State private var bootTimedOut = false

    var body: some View {
        ZStack {
            switch auth.phase {
            case .loading:
                if bootTimedOut {
                    // Bootstrap stalled (slow/no network). AuthStore keeps the
                    // session when offline, so fall back to whatever a stored
                    // token implies: signed-in shell vs. the auth gate.
                    if TokenStore.shared.isLoggedIn {
                        SignedInView(user: ResponseCache.shared.object(for: AuthStore.meCacheKey) ?? User(id: -1))
                            .transition(launchHandoff)
                    } else {
                        AuthGateView()
                            .transition(launchHandoff)
                    }
                } else {
                    LaunchView()
                        .transition(launchHandoff)
                }
            case .signedOut:
                AuthGateView()
                    .transition(launchHandoff)
            case let .signedIn(user):
                SignedInView(user: user)
                    .transition(launchHandoff)
            }
        }
        // Smooth crossfade + gentle scale as the splash hands off to the
        // resolved app, instead of a hard cut.
        .animation(.easeInOut(duration: 0.45), value: handoffKey)
        .task(id: phaseIsLoading) {
            // Arm a safety timeout only while we're on the splash. If the
            // phase resolves the task is cancelled and the timeout never trips.
            guard auth.phase == .loading else { return }
            bootTimedOut = false
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            if !Task.isCancelled { bootTimedOut = true }
        }
    }

    /// Re-arms the safety timer task whenever we (re)enter the loading phase.
    private var phaseIsLoading: Bool { auth.phase == .loading }

    /// Crossfade + a touch of scale so the launch sequence dissolves into the
    /// app rather than snapping. The splash shrinks slightly as it leaves; the
    /// app eases up from a hair below full size.
    private var launchHandoff: AnyTransition {
        .asymmetric(
            insertion: .opacity.combined(with: .scale(scale: 1.02)),
            removal: .opacity.combined(with: .scale(scale: 0.98))
        )
    }

    /// A single value that flips whenever the visible top-level branch should
    /// change, so `.animation(value:)` drives exactly the splash→app handoff.
    private var handoffKey: Int {
        switch auth.phase {
        case .loading: return bootTimedOut ? 1 : 0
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

/// The signed-in app: five tabs, with "Ещё" fanning out to every
/// secondary section. Each entry view owns its own NavigationStack, so
/// the shell places them directly (no nesting).
struct SignedInView: View {
    let user: User
    /// Injected app-wide so every screen reached from any tab — including
    /// the «Ещё» menu's pushed sections — has ProfileStore in its environment.
    /// Without this, opening Settings/Support from the menu crashed with
    /// "No ObservableObject of type ProfileStore found".
    @StateObject private var profileStore = ProfileStore()

    var body: some View {
        TabView {
            HomeFeedView()
                .tabItem { Label("Главная", systemImage: "house.fill") }

            CatalogView()
                .tabItem { Label("Каталог", systemImage: "pawprint.fill") }

            ChatListView()
                .tabItem { Label("Чаты", systemImage: "bubble.left.and.bubble.right.fill") }

            MoreMenuView(isStaff: user.isStaff == true)
                .tabItem { Label("Ещё", systemImage: "square.grid.2x2.fill") }

            ProfileView()
                .tabItem { Label("Профиль", systemImage: "person.crop.circle.fill") }
        }
        .glassTabBar()
        .environmentObject(profileStore)
        .dismissKeyboardOnTap()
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

/// The "Ещё" hub. Rows push each section onto this menu's own
/// NavigationStack, so sections slide in from the right (a normal
/// navigation push) instead of rising from the bottom like a sheet.
///
/// Single nav bar + working back is the tricky part: most section views
/// own their OWN NavigationStack (and we may not edit them). Pushing such
/// a view naively would double-nest two bars. So we route by whether the
/// destination self-stacks:
///   • self-stacking views are pushed with this menu's pushed bar hidden,
///     so the view's own inner bar is the single visible bar (keeping its
///     real title + toolbar). Back is restored with an overlaid chevron
///     plus the still-active interactive edge-swipe.
///   • bare views (no inner stack) are pushed normally, letting this menu's
///     stack supply the one bar (title from the view + a system back).
struct MoreMenuView: View {
    let isStaff: Bool
    @State private var path: [MoreRoute] = []

    var body: some View {
        NavigationStack(path: $path) {
            ZStack {
                GlassBackdrop()
                List {
                    Section("Сообщество") {
                        row(.shelters); row(.lostPets); row(.volunteer); row(.curators); row(.channels)
                    }
                    Section("Магазин") {
                        row(.shop); row(.sellers); row(.sellerDashboard)
                    }
                    Section("Информация") {
                        row(.directory); row(.articles); row(.clinics); row(.contacts)
                    }
                    Section("Аккаунт") {
                        row(.notifications); row(.search); row(.saved); row(.paws); row(.myAnimals); row(.settings)
                    }
                    if isStaff {
                        Section("Администрирование") { row(.admin) }
                    }
                }
                .glassListChrome()
            }
            .navigationTitle("Ещё")
            .navigationDestination(for: MoreRoute.self) { r in
                MoreSectionHost(route: r)
            }
        }
    }

    private func row(_ route: MoreRoute) -> some View {
        // Plain NavigationLink label (NO .glassRow on the tappable content
        // and NO .buttonStyle(.plain)) — on iOS 26 a .glassEffect wrapper
        // around the link's label intercepts hit-testing and .plain on a
        // List NavigationLink can suppress activation, which is why the rows
        // felt dead. The glass now lives in .listRowBackground (behind, non-
        // interactive), so the whole row stays reliably tappable + shows a
        // system chevron.
        NavigationLink(value: route) {
            Label(route.title, systemImage: route.icon)
                .foregroundStyle(.primary)
                .padding(.vertical, 12)
                .padding(.horizontal, 6)
        }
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
}

/// Hosts a pushed «Ещё» section so the result is a single nav bar with a
/// working back affordance and a right-slide push — regardless of whether
/// the section view brings its own NavigationStack.
private struct MoreSectionHost: View {
    let route: MoreRoute
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if route.ownsNavigationStack {
            // The section already renders its own NavigationStack + bar.
            // Hide THIS push's bar so only the section's inner bar shows
            // (one bar). The outer stack's swipe-back stays live; add a
            // visible back chevron that pops this push.
            route.destination
                .toolbar(.hidden, for: .navigationBar)
                .overlay(alignment: .topLeading) { backChevron }
        } else {
            // Bare section (no inner stack): let this push's bar be the one
            // bar. Its `.navigationTitle` surfaces here and the system adds
            // a back button automatically.
            route.destination
        }
    }

    /// Compact glass back control for self-stacking sections whose inner
    /// bar has no back button of its own. Sits above the inner bar's
    /// leading edge and pops the outer push.
    private var backChevron: some View {
        Button(action: { dismiss() }) {
            Image(systemName: "chevron.backward")
                .font(.headline)
                .foregroundStyle(.primary)
                .frame(width: 38, height: 38)
                .glassRow(cornerRadius: 19)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .padding(.leading, 8)
        .padding(.top, 4)
        .accessibilityLabel("Назад")
    }
}

enum MoreRoute: String, Identifiable, Hashable {
    case shelters, lostPets, volunteer, curators, channels
    case shop, sellers, sellerDashboard
    case directory, articles, clinics, contacts
    case notifications, search, saved, paws, myAnimals, settings
    case admin

    var id: String { rawValue }

    /// Whether this section's destination view supplies its OWN
    /// NavigationStack (and therefore its own visible nav bar). Used by
    /// `MoreSectionHost` to avoid double-nesting two bars: self-stacking
    /// views are pushed with the outer push bar hidden; the four bare
    /// views (Settings/Saved/Paws/SellerDashboard) ride the outer bar.
    var ownsNavigationStack: Bool {
        switch self {
        case .settings, .saved, .paws, .sellerDashboard: return false
        default: return true
        }
    }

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
        case .admin: AdminHomeView()
        }
    }
}
