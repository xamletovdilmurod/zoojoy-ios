import SwiftUI
import MapKit

/// Every справочник place on one in-app map — geocoded server-side. Pins are
/// tinted by category; tapping one raises a card with the essentials and
/// jumps into the full entry.
struct DirectoryMapView: View {
    @State private var cards: [DirectoryCard] = []
    @State private var selected: DirectoryCard?
    @State private var camera: MapCameraPosition = .region(
        MKCoordinateRegion(center: .init(latitude: 41.3111, longitude: 69.2797),
                           span: MKCoordinateSpan(latitudeDelta: 0.25, longitudeDelta: 0.25)))

    private static let tints: [String: Color] = [
        "vet": .red, "vet_pharmacy": .pink, "vet_store": .orange,
        "grooming": .purple, "boarding": .teal, "transport": .blue,
        "ngo": .green, "channel": .cyan, "pet_friendly": .mint,
    ]
    private static let icons: [String: String] = [
        "vet": "cross.case.fill", "vet_pharmacy": "pills.fill", "vet_store": "bag.fill",
        "grooming": "scissors", "boarding": "house.fill", "transport": "car.fill",
        "ngo": "heart.fill", "channel": "megaphone.fill", "pet_friendly": "pawprint.fill",
    ]

    private var placed: [DirectoryCard] {
        cards.filter { $0.latitude != nil && $0.longitude != nil }
    }

    var body: some View {
        Map(position: $camera) {
            ForEach(placed) { card in
                Annotation(card.name, coordinate: .init(latitude: card.latitude!, longitude: card.longitude!)) {
                    Button { select(card) } label: {
                        ZStack {
                            Circle().fill(.white).frame(width: 38, height: 38)
                                .overlay(Circle().stroke(Self.tints[card.category, default: .gray], lineWidth: 2.5))
                                .shadow(color: .black.opacity(0.25), radius: 4, y: 2)
                            Image(systemName: Self.icons[card.category, default: "mappin"])
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(Self.tints[card.category, default: .gray])
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            UserAnnotation()
        }
        .mapStyle(.standard(pointsOfInterest: .excludingAll))
        .overlay(alignment: .bottom) {
            if let card = selected { placeCard(card) }
        }
        .navigationTitle(t("directory.mapTitle", "Карта мест"))
        .navigationBarTitleDisplayMode(.inline)
        .task {
            if cards.isEmpty {
                cards = (try? await DirectoryAPI.list()) ?? []
                fit()
            }
        }
    }

    private func select(_ card: DirectoryCard) {
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { selected = card }
        if let la = card.latitude, let lo = card.longitude {
            withAnimation(.easeInOut(duration: 0.5)) {
                camera = .region(MKCoordinateRegion(center: .init(latitude: la, longitude: lo),
                    span: MKCoordinateSpan(latitudeDelta: 0.02, longitudeDelta: 0.02)))
            }
        }
    }

    /// Frame all pins on first load.
    private func fit() {
        let pts = placed
        guard !pts.isEmpty else { return }
        let lats = pts.map { $0.latitude! }, lons = pts.map { $0.longitude! }
        let center = CLLocationCoordinate2D(latitude: (lats.min()! + lats.max()!) / 2,
                                            longitude: (lons.min()! + lons.max()!) / 2)
        let span = MKCoordinateSpan(latitudeDelta: max(0.05, (lats.max()! - lats.min()!) * 1.4),
                                    longitudeDelta: max(0.05, (lons.max()! - lons.min()!) * 1.4))
        camera = .region(MKCoordinateRegion(center: center, span: span))
    }

    private func placeCard(_ card: DirectoryCard) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: Self.icons[card.category, default: "mappin"])
                    .font(.title3).foregroundStyle(Self.tints[card.category, default: .gray])
                    .frame(width: 40, height: 40)
                    .background(Self.tints[card.category, default: .gray].opacity(0.14),
                                in: RoundedRectangle(cornerRadius: 12))
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(card.name).font(.subheadline.weight(.bold)).lineLimit(1)
                        if card.isVerified {
                            Image(systemName: "checkmark.seal.fill").font(.caption).foregroundStyle(.blue)
                        }
                        if card.isEmergency {
                            Text("24/7").font(.system(size: 9, weight: .black)).foregroundStyle(.white)
                                .padding(.horizontal, 5).padding(.vertical, 2)
                                .background(Color.red, in: Capsule())
                        }
                    }
                    if !card.address.isEmpty {
                        Text(card.address).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
                Spacer(minLength: 4)
                Button { withAnimation { selected = nil } } label: {
                    Image(systemName: "xmark.circle.fill").font(.title3).foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
            HStack(spacing: 10) {
                NavigationLink { DirectoryEntryView(slug: card.slug) } label: {
                    Label(t("directory.mapOpen", "Подробнее"), systemImage: "info.circle.fill")
                        .font(.caption.weight(.bold))
                        .frame(maxWidth: .infinity).padding(.vertical, 10)
                        .background(Self.tints[card.category, default: .gray].opacity(0.14),
                                    in: RoundedRectangle(cornerRadius: 12))
                }
                Button {
                    guard let la = card.latitude, let lo = card.longitude else { return }
                    let item = MKMapItem(placemark: MKPlacemark(coordinate: .init(latitude: la, longitude: lo)))
                    item.name = card.name
                    item.openInMaps()
                } label: {
                    Label(t("quest.route", "Маршрут"), systemImage: "arrow.triangle.turn.up.right.circle.fill")
                        .font(.caption.weight(.bold))
                        .frame(maxWidth: .infinity).padding(.vertical, 10)
                        .background(Color.blue.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
            .strokeBorder(.white.opacity(0.12), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.2), radius: 14, y: 6)
        .padding(.horizontal, 16).padding(.bottom, 14)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }
}
