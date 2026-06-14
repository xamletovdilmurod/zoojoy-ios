import SwiftUI

/// Top-level switch: splash while we validate the stored session, then
/// either the auth flow or the signed-in tab bar.
struct RootView: View {
    @EnvironmentObject private var auth: AuthStore

    var body: some View {
        switch auth.phase {
        case .loading:
            VStack(spacing: 16) {
                Image(systemName: "pawprint.fill")
                    .font(.system(size: 52))
                    .foregroundStyle(.tint)
                ProgressView()
            }
        case .signedOut:
            AuthGateView()
        case let .signedIn(user):
            SignedInView(user: user)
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
            List {
                Section("Сообщество") {
                    row(.shelters); row(.lostPets); row(.volunteer); row(.curators); row(.channels)
                }
                Section("Магазин") {
                    row(.shop); row(.sellers); row(.becomeSeller); row(.sellerDashboard)
                }
                Section("Информация") {
                    row(.directory); row(.articles); row(.clinics); row(.contacts)
                }
                Section("Аккаунт") {
                    row(.notifications); row(.search); row(.saved); row(.premium); row(.paws); row(.myAnimals); row(.settings)
                }
                if isStaff {
                    Section("Администрирование") { row(.admin) }
                }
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
        }
    }
}

enum MoreRoute: String, Identifiable {
    case shelters, lostPets, volunteer, curators, channels
    case shop, sellers, becomeSeller, sellerDashboard
    case directory, articles, clinics, contacts
    case notifications, search, saved, premium, paws, myAnimals, settings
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
        case .becomeSeller: return "Стать продавцом"
        case .sellerDashboard: return "Кабинет продавца"
        case .directory: return "Справочник"
        case .articles: return "Статьи"
        case .clinics: return "Клиники 24/7"
        case .contacts: return "Контакты"
        case .notifications: return "Уведомления"
        case .search: return "Поиск"
        case .saved: return "Избранное"
        case .premium: return "Премиум"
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
        case .becomeSeller: return "person.badge.plus"
        case .sellerDashboard: return "chart.bar.fill"
        case .directory: return "book.closed.fill"
        case .articles: return "doc.richtext.fill"
        case .clinics: return "cross.case.fill"
        case .contacts: return "phone.fill"
        case .notifications: return "bell.fill"
        case .search: return "magnifyingglass"
        case .saved: return "heart.fill"
        case .premium: return "crown.fill"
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
        case .becomeSeller: BecomeSellerView()
        case .sellerDashboard: SellerDashboardView()
        case .directory: DirectoryView()
        case .articles: ArticlesView()
        case .clinics: ClinicsView()
        case .contacts: ContactsView()
        case .notifications: NotificationsView()
        case .search: SearchView()
        case .saved: SavedView()
        case .premium: PremiumView()
        case .paws: PawsView()
        case .myAnimals: MyAnimalsView()
        case .settings: SettingsView()
        case .admin: AdminHomeView()
        }
    }
}
