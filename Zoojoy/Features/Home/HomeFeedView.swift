import SwiftUI

// MARK: - View model

@MainActor
final class HomeFeedViewModel: ObservableObject {
    @Published var feed: [Animal] = []
    @Published var adoptionRequests: [AdoptionRequest] = []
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
            return "\(owner) ждут ответа · \(adopter) ждут подписи"
        }
        if owner > 0 { return "\(owner) ждут вашего ответа" }
        return "\(adopter) ждут подписи соглашения"
    }

    func load() async {
        loading = true
        error = nil
        do {
            // Feed is the primary content; the requests list is a soft
            // extra, so a failure there never blanks the whole screen.
            async let feedPage = HomeAPI.fetchFeed()
            async let requests = (try? await HomeAPI.fetchAdoptionRequests()) ?? []
            let page = try await feedPage
            feed = page.results
            adoptionRequests = await requests
        } catch {
            self.error = zjErrorMessage(error)
        }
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
    @StateObject private var model = HomeFeedViewModel()
    @State private var showNewListing = false

    private var currentUser: User? {
        if case let .signedIn(user) = auth.phase { return user }
        return nil
    }
    private var myId: Int? { currentUser.flatMap { $0.id >= 0 ? $0.id : nil } }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 0) {
                    HomeHeader(user: currentUser)
                        .padding(.horizontal, 16)
                        .padding(.top, 4)
                        .padding(.bottom, 8)

                    StoriesBarView()

                    if model.loading && model.feed.isEmpty {
                        ProgressView("Загрузка…")
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 60)
                    } else if let error = model.error, model.feed.isEmpty {
                        LoadFailureView(message: error) { Task { await model.load() } }
                            .padding(.vertical, 40)
                    } else {
                        content
                    }
                }
                .padding(.bottom, 32)
            }
            .navigationTitle("Главная")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .navigationBar)
            .refreshable { await model.refresh() }
            .overlay(alignment: .bottomTrailing) { newListingFAB }
        }
        .task { if model.feed.isEmpty { await model.load() } }
        .sheet(isPresented: $showNewListing) {
            NewAnimalView()
        }
    }

    @ViewBuilder
    private var content: some View {
        if !model.heroAnimals.isEmpty {
            HomeHeroCarousel(animals: model.heroAnimals)
                .padding(.top, 8)

            HomeShortcutRow()
                .padding(.horizontal, 16)
                .padding(.top, 14)
        }

        if model.adoptionBadge(myId: myId) > 0 {
            HomeAdoptionBanner(
                badge: model.adoptionBadge(myId: myId),
                subtitle: model.adoptionSubtitle(myId: myId)
            )
            .padding(.horizontal, 16)
            .padding(.top, 16)
        }

        if !model.freshAnimals.isEmpty {
            HomeSection(
                symbol: "chart.line.uptrend.xyaxis",
                tint: homeCoral,
                title: "Новые питомцы",
                ctaLabel: "Все",
                onCta: { /* TODO: wire nav → CatalogView */ }
            ) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(model.freshAnimals) { animal in
                            NavigationLink {
                                AnimalDetailView(slug: animal.slug)
                            } label: {
                                HomeAnimalChip(animal: animal)
                            }
                            .buttonStyle(.plain)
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
            showNewListing = true
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "plus")
                    .font(.system(size: 18, weight: .bold))
                Text("Объявление")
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
        .buttonStyle(.plain)
        .padding(.trailing, 16)
        .padding(.bottom, 20)
    }
}

// MARK: - Header

private struct HomeHeader: View {
    let user: User?

    private var greeting: String {
        if let name = user?.displayName, !name.isEmpty { return name }
        return "Привет"
    }

    var body: some View {
        HStack(spacing: 12) {
            Button {
                // TODO: wire nav → ProfileView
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
                // TODO: wire nav → notifications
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
    @State private var index = 0

    private let timer = Timer.publish(every: 5, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(spacing: 8) {
            TabView(selection: $index) {
                ForEach(Array(animals.enumerated()), id: \.element.id) { i, animal in
                    NavigationLink {
                        AnimalDetailView(slug: animal.slug)
                    } label: {
                        HomeHeroCard(animal: animal)
                    }
                    .buttonStyle(.plain)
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
                    Text("Узнать больше")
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
             ? "\(animal.price.map { rubFormat($0) } ?? "") сум".trimmingCharacters(in: .whitespaces)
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
    var body: some View {
        HStack(spacing: 10) {
            ForEach(HomeShortcut.all) { shortcut in
                HomeShortcutChip(shortcut: shortcut)
            }
        }
    }
}

private struct HomeShortcutChip: View {
    let shortcut: HomeShortcut
    @State private var pulse = false

    var body: some View {
        Button {
            // TODO: wire nav — opens the cross-domain screen for
            // shortcut.destination (shelters / directory / volunteer /
            // clinics247 / lostPets) during the main integration step.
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

    var body: some View {
        Button {
            // TODO: wire nav → AdoptionListView
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "doc.text.fill")
                    .font(.system(size: 16))
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(homeCoral, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    Text("Заявки на питомцев")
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
