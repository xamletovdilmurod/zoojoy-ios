import SwiftUI
import MapKit

@MainActor
final class SheltersMapViewModel: ObservableObject {
    @Published var pinned: [Shelter] = []
    @Published var loading = false
    @Published var error: String?

    func load() async {
        loading = true
        error = nil
        if pinned.isEmpty, let cached: [Shelter] = ResponseCache.shared.list(for: SheltersAPI.CacheKey.shelters) {
            pinned = cached.filter { $0.hasCoordinate }
        }
        do {
            let all = try await SheltersAPI.listShelters()
            pinned = all.filter { $0.hasCoordinate }
        } catch {
            if pinned.isEmpty { self.error = zjErrorMessage(error) }
        }
        loading = false
    }

    /// Camera region centred on the bounding box of all pinned shelters.
    /// Falls back to Tashkent when nothing is geocoded yet.
    var region: MKCoordinateRegion {
        let coords = pinned.compactMap { s -> CLLocationCoordinate2D? in
            guard let lat = s.latitude, let lon = s.longitude else { return nil }
            return CLLocationCoordinate2D(latitude: lat, longitude: lon)
        }
        let tashkent = MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: 41.2995, longitude: 69.2401),
            span: MKCoordinateSpan(latitudeDelta: 0.4, longitudeDelta: 0.4))
        let lats = coords.map(\.latitude)
        let lons = coords.map(\.longitude)
        guard let minLat = lats.min(), let maxLat = lats.max(),
              let minLon = lons.min(), let maxLon = lons.max() else {
            return tashkent
        }
        let center = CLLocationCoordinate2D(
            latitude: (minLat + maxLat) / 2,
            longitude: (minLon + maxLon) / 2)
        let span = MKCoordinateSpan(
            latitudeDelta: max(0.05, (maxLat - minLat) * 1.4),
            longitudeDelta: max(0.05, (maxLon - minLon) * 1.4))
        return MKCoordinateRegion(center: center, span: span)
    }
}

/// Full-screen shelters map. Markers are tappable; tapping pushes the
/// shelter detail. Mirrors the RN `app/shelters/map.tsx`.
struct SheltersMapView: View {
    @StateObject private var model = SheltersMapViewModel()
    @State private var cameraPosition: MapCameraPosition = .automatic
    @State private var selected: Shelter?

    /// Localized "<n> shelters on the map" caption. The bundled key carries the
    /// per-language phrasing (RU uses the precise plural fallback below); the
    /// `{{count}}` token is substituted with the live pin count.
    private var pinCountLabel: String {
        let n = model.pinned.count
        let fallback = "\(n) " + pluralRu(n, "приют", "приюта", "приютов") + " на карте"
        return t("shelters.mapPinCount", fallback)
            .replacingOccurrences(of: "{{count}}", with: "\(n)")
    }

    var body: some View {
        Map(position: $cameraPosition) {
            ForEach(model.pinned) { shelter in
                if let lat = shelter.latitude, let lon = shelter.longitude {
                    Annotation(shelter.name,
                               coordinate: CLLocationCoordinate2D(latitude: lat, longitude: lon)) {
                        Button {
                            selected = shelter
                        } label: {
                            Image(systemName: "house.fill")
                                .font(.title3)
                                .foregroundStyle(.white)
                                .padding(8)
                                .background(.pink, in: Circle())
                        }
                    }
                }
            }
        }
        .mapControls {
            MapUserLocationButton()
            MapCompass()
        }
        .ignoresSafeArea(edges: .bottom)
        .overlay(alignment: .top) {
            HStack {
                Image(systemName: model.loading ? "hourglass" : "mappin.and.ellipse")
                Text(pinCountLabel)
                    .font(.subheadline.weight(.semibold))
            }
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background(.regularMaterial, in: Capsule())
            .padding(.top, 8)
        }
        .navigationTitle(t("shelters.mapTitle", "Карта приютов"))
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $selected) { shelter in
            ShelterView(slug: shelter.slug)
        }
        .task {
            if model.pinned.isEmpty { await model.load() }
            cameraPosition = .region(model.region)
        }
        .onChange(of: model.pinned) { _, _ in
            cameraPosition = .region(model.region)
        }
    }
}
