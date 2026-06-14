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
    /// the «Ещё» menu's sheets — has ProfileStore in its environment.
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

/// The "Ещё" hub. Rows open each section as a sheet (swipe-to-dismiss),
/// which keeps every section's own NavigationStack intact without
/// nesting navigation containers.
struct MoreMenuView: View {
    let isStaff: Bool
    @State private var route: MoreRoute?

    var body: some View {
        NavigationStack {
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
            .sheet(item: $route) { r in
                r.destination
                    .presentationDragIndicator(.visible)
            }
        }
    }

    private func row(_ route: MoreRoute) -> some View {
        Button {
            self.route = route
        } label: {
            Label(route.title, systemImage: route.icon)
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 12)
                .padding(.horizontal, 14)
                .glassRow()
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowInsets(EdgeInsets(top: 4, leading: 12, bottom: 4, trailing: 12))
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
    }
}

enum MoreRoute: String, Identifiable {
    case shelters, lostPets, volunteer, curators, channels
    case shop, sellers, sellerDashboard
    case directory, articles, clinics, contacts
    case notifications, search, saved, paws, myAnimals, settings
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
