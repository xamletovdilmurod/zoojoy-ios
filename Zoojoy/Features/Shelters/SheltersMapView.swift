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
        guard !coords.isEmpty else {
            return MKCoordinateRegion(
                center: CLLocationCoordinate2D(latitude: 41.2995, longitude: 69.2401),
                span: MKCoordinateSpan(latitudeDelta: 0.4, longitudeDelta: 0.4))
        }
        let lats = coords.map(\.latitude)
        let lons = coords.map(\.longitude)
        let center = CLLocationCoordinate2D(
            latitude: (lats.min()! + lats.max()!) / 2,
            longitude: (lons.min()! + lons.max()!) / 2)
        let span = MKCoordinateSpan(
            latitudeDelta: max(0.05, (lats.max()! - lats.min()!) * 1.4),
            longitudeDelta: max(0.05, (lons.max()! - lons.min()!) * 1.4))
        return MKCoordinateRegion(center: center, span: span)
    }
}

/// Full-screen shelters map. Markers are tappable; tapping pushes the
/// shelter detail. Mirrors the RN `app/shelters/map.tsx`.
struct SheltersMapView: View {
    @StateObject private var model = SheltersMapViewModel()
    @State private var cameraPosition: MapCameraPosition = .automatic
    @State private var selected: Shelter?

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
                Text("\(model.pinned.count) " + pluralRu(model.pinned.count, "приют", "приюта", "приютов") + " на карте")
                    .font(.subheadline.weight(.semibold))
            }
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background(.regularMaterial, in: Capsule())
            .padding(.top, 8)
        }
        .navigationTitle("Карта приютов")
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
