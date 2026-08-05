import SwiftUI

/// The newest listings as portrait cards — photo first, name and city set
/// over it — with a ghost card at the end of the rail that opens the full
/// catalog, so the row has a proper ending instead of trailing off.
struct HomeFreshRail: View {
    let animals: [Animal]
    let reduceMotion: Bool
    let onAll: () -> Void

    private let cardWidth: CGFloat = 158
    private let cardHeight: CGFloat = 212

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 12) {
                ForEach(animals) { animal in
                    RouterLink {
                        AnimalDetailView(slug: animal.slug)
                    } label: {
                        HomePetCard(animal: animal, width: cardWidth, height: cardHeight)
                    }
                    .buttonStyle(.plain)
                    .homeRailDepth(reduceMotion)
                }

                Button(action: onAll) { allCard }
                    .buttonStyle(.plain)
                    .pressable(scale: 0.96)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 4)
        }
    }

    private var allCard: some View {
        VStack(spacing: 12) {
            Image(systemName: "arrow.right")
                .font(.system(size: 17, weight: .black))
                .foregroundStyle(HomePalette.coral)
                .frame(width: 48, height: 48)
                .background(HomePalette.coral.opacity(0.12), in: Circle())
            Text(t("home.allPets", "Смотреть всех питомцев"))
                .font(.system(size: 12.5, weight: .heavy))
                .foregroundStyle(HomePalette.ink)
                .multilineTextAlignment(.center)
                .lineLimit(2)
        }
        .padding(.horizontal, 14)
        .frame(width: cardWidth, height: cardHeight)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(HomePalette.rule, style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
        )
    }
}

/// One listing: full-bleed photo, a scrim only where the type sits, and the
/// price / free badge when there is one to show.
private struct HomePetCard: View {
    let animal: Animal
    let width: CGFloat
    let height: CGFloat

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            PetAsyncImage(url: animal.imageURL, species: animal.species)
                .frame(width: width, height: height)
                .clipped()

            LinearGradient(colors: [.clear, .black.opacity(0.1), .black.opacity(0.82)],
                           startPoint: .center, endPoint: .bottom)

            VStack(alignment: .leading, spacing: 2) {
                Text(animal.title)
                    .font(.system(size: 14.5, weight: .black))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                if !animal.city.isEmpty {
                    Text(animal.city)
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.82))
                        .lineLimit(1)
                }
            }
            .padding(12)
        }
        .frame(width: width, height: height)
        .overlay(alignment: .topLeading) {
            if let badge {
                Text(badge)
                    .font(.system(size: 9, weight: .black))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(animal.listingType.heroPillColor, in: Capsule())
                    .padding(10)
            }
        }
        .background(Color.zjElevated)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(.white.opacity(0.08), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.14), radius: 10, y: 6)
    }

    /// Adoption listings are the norm here, so only the exceptions get a
    /// badge — free pets and priced ones.
    private var badge: String? {
        switch animal.listingType {
        case .free:
            return animal.listingType.heroPillLabel
        case .sale:
            guard let price = animal.price else { return nil }
            return "\(rubFormat(price)) \(t("common.currencySum", "сум"))"
        case .adoption:
            return nil
        }
    }
}
