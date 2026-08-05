import SwiftUI

/// The first thing the eye lands on: a full-height portrait of one pet that
/// is looking for a home, with the next ones set back behind it. Paging is a
/// native `.viewAligned` scroll (so it never fights the vertical feed), the
/// off-centre cards fall back in scale and turn a few degrees away, and the
/// deck advances itself every few seconds unless Reduce Motion is on.
struct HomeHeroDeck: View {
    let animals: [Animal]
    let reduceMotion: Bool

    @State private var current: Int?

    private let clock = Timer.publish(every: 6, on: .main, in: .common).autoconnect()

    /// Card width leaves a 44pt sliver of the next pet visible — the peek is
    /// what tells you the deck is swipeable without a hint label.
    private var cardWidth: CGFloat { max(220, UIScreen.main.bounds.width - 76) }
    private var cardHeight: CGFloat { min(cardWidth * 1.14, 400) }

    private var activeIndex: Int { min(max(current ?? 0, 0), max(animals.count - 1, 0)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ScrollView(.horizontal) {
                LazyHStack(spacing: 12) {
                    ForEach(Array(animals.enumerated()), id: \.element.id) { index, animal in
                        RouterLink {
                            AnimalDetailView(slug: animal.slug)
                        } label: {
                            HomeHeroCard(animal: animal,
                                         index: index,
                                         total: animals.count,
                                         width: cardWidth,
                                         height: cardHeight)
                        }
                        .buttonStyle(.plain)
                        .id(index)
                        .homeHeroDepth(reduceMotion)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.viewAligned)
            .scrollPosition(id: $current)
            .scrollIndicators(.hidden)
            .contentMargins(.horizontal, 20, for: .scrollContent)
            .frame(height: cardHeight)

            if animals.count > 1 {
                progressRail
                    .padding(.horizontal, 20)
            }
        }
        .onReceive(clock) { _ in
            guard !reduceMotion, animals.count > 1 else { return }
            withAnimation(.easeInOut(duration: 0.65)) {
                current = (activeIndex + 1) % animals.count
            }
        }
        .onChange(of: animals.first?.id) { _, _ in current = 0 }
    }

    /// A segmented rule instead of dots: it reads as an editorial page
    /// indicator and shows how much of the deck is left.
    private var progressRail: some View {
        HStack(spacing: 5) {
            ForEach(animals.indices, id: \.self) { i in
                Capsule()
                    .fill(i == activeIndex ? HomePalette.coral : HomePalette.rule)
                    .frame(width: i == activeIndex ? 26 : 12, height: 3)
            }
            Spacer(minLength: 0)
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: activeIndex)
    }
}

/// One pet, full-bleed, with the type set over the photo: a status pill and
/// a page counter along the top, the name and where it is waiting along the
/// bottom, and a single round arrow as the tap affordance.
private struct HomeHeroCard: View {
    let animal: Animal
    let index: Int
    let total: Int
    let width: CGFloat
    let height: CGFloat

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            PetAsyncImage(url: animal.imageURL, species: animal.species)
                .frame(width: width, height: height)
                .clipped()

            // Darkened at BOTH ends: the bottom carries the name, and the top
            // has to hold the pill and the counter over whatever the photo
            // happens to be — a bright sky up there would swallow them.
            LinearGradient(
                stops: [
                    .init(color: .black.opacity(0.42), location: 0),
                    .init(color: .black.opacity(0.05), location: 0.24),
                    .init(color: .black.opacity(0.30), location: 0.62),
                    .init(color: .black.opacity(0.92), location: 1),
                ],
                startPoint: .top, endPoint: .bottom
            )

            bottomBlock
                .padding(20)
        }
        .frame(width: width, height: height)
        .overlay(alignment: .top) { topBlock.padding(16) }
        .background(Color(hex: 0x1A1A1A))
        .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 30, style: .continuous)
                .strokeBorder(.white.opacity(0.14), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.3), radius: 24, y: 14)
    }

    private var topBlock: some View {
        HStack(alignment: .top) {
            statusPill
            Spacer(minLength: 8)
            if total > 1 {
                Text(String(format: "%02d / %02d", index + 1, total))
                    .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.95))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(.black.opacity(0.32), in: Capsule())
                    .overlay(Capsule().strokeBorder(.white.opacity(0.18), lineWidth: 0.5))
            }
        }
    }

    private var bottomBlock: some View {
        HStack(alignment: .bottom, spacing: 12) {
            VStack(alignment: .leading, spacing: 7) {
                Text(t("home.heroKicker", "ИЩЕТ ДОМ"))
                    .font(.system(size: 10, weight: .black))
                    .tracking(2)
                    .foregroundStyle(.white.opacity(0.72))

                Text(animal.title)
                    .font(.system(size: 32, weight: .black, design: .rounded))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)

                if !meta.isEmpty {
                    Text(meta)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.82))
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 0)

            Image(systemName: "arrow.up.right")
                .font(.system(size: 16, weight: .black))
                .foregroundStyle(Color(hex: 0x1A1A1A))
                .frame(width: 46, height: 46)
                .background(.white, in: Circle())
                .shadow(color: .black.opacity(0.25), radius: 8, y: 4)
        }
    }

    /// "Ташкент · Метис · 2 года" — whichever of those the listing has.
    private var meta: String {
        var parts: [String] = []
        if !animal.city.isEmpty { parts.append(animal.city) }
        if !animal.breed.isEmpty { parts.append(animal.breed) }
        return parts.joined(separator: " · ")
    }

    private var statusPill: some View {
        Text(animal.listingType == .sale
             ? "\(animal.price.map { rubFormat($0) } ?? "") \(t("common.currencySum", "сум"))"
                .trimmingCharacters(in: .whitespaces)
             : animal.listingType.heroPillLabel)
            .font(.system(size: 10.5, weight: .black))
            .tracking(0.6)
            .foregroundStyle(.white)
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background(animal.listingType.heroPillColor, in: Capsule())
            .shadow(color: animal.listingType.heroPillColor.opacity(0.45), radius: 8, y: 3)
    }
}
