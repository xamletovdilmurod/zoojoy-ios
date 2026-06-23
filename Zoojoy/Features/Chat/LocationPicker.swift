import SwiftUI
import MapKit
import CoreLocation

/// Telegram-style "Send Location" screen: a map you pan under a fixed pin,
/// then a list — «Отправить эту геопозицию» (with the reverse-geocoded
/// address), «Моё местоположение», a places search, and NEARBY VENUES — plus
/// a live-broadcast bar (15 мин / 1 час / 8 часов). Tapping a list row sends a
/// static pin instantly; the bar shares the map centre LIVE. Returns the picked
/// coordinate + optional label + live-minutes via `onSend`.
struct LocationPickerView: View {
    var initialLiveMinutes: Int = 0
    /// liveMinutes == 0 → static pin; > 0 → live share for that many minutes.
    let onSend: (_ lat: Double, _ lon: Double, _ label: String?, _ liveMinutes: Int) -> Void
    @Environment(\.dismiss) private var dismiss

    @StateObject private var locator = OneShotLocator()
    @StateObject private var venues = VenueSearch()
    @State private var camera: MapCameraPosition = .automatic
    @State private var centre = CLLocationCoordinate2D(latitude: 41.311, longitude: 69.279) // Tashkent fallback
    @State private var centreAddress: String?
    @State private var hasFix = false
    @State private var liveMinutes = 0
    @State private var pinBounce = false

    init(initialLiveMinutes: Int = 0,
         onSend: @escaping (_ lat: Double, _ lon: Double, _ label: String?, _ liveMinutes: Int) -> Void) {
        self.initialLiveMinutes = initialLiveMinutes
        self.onSend = onSend
        _liveMinutes = State(initialValue: initialLiveMinutes)
    }

    private var liveOptions: [(mins: Int, label: String)] {
        [(15, t("locationPicker.live15", "15 мин")),
         (60, t("locationPicker.live1h", "1 час")),
         (480, t("locationPicker.live8h", "8 часов"))]
    }

    private var isLive: Bool { liveMinutes > 0 }
    private var accent: Color {
        isLive ? Color(red: 0.02, green: 0.78, blue: 0.93) : Color(red: 1, green: 0.42, blue: 0.42)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ZStack {
                    mapLayer
                    centrePin
                }
                .frame(height: 280)

                placesList
            }
            .safeAreaInset(edge: .bottom) { liveBar }
            .navigationTitle(t("locationPicker.title", "Поделиться местом"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { recentre() } label: {
                        Label(t("locationPicker.imHere", "Я здесь"), systemImage: "location.fill")
                            .font(.subheadline.weight(.semibold))
                    }
                    .disabled(locator.coordinate == nil)
                }
            }
            .task {
                locator.request()
                await venues.loadNearby(around: centre)
                await reverseGeocodeCentre()
            }
            .onChange(of: locator.coordinate?.latitude) { _, _ in
                guard let c = locator.coordinate, !hasFix else { return }
                hasFix = true
                centre = c
                withAnimation(.spring(response: 0.5, dampingFraction: 0.6)) {
                    camera = .region(MKCoordinateRegion(center: c,
                        span: MKCoordinateSpan(latitudeDelta: 0.01, longitudeDelta: 0.01)))
                }
                pinBounce = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { pinBounce = false }
                Task { await venues.loadNearby(around: c); await reverseGeocodeCentre() }
            }
        }
    }

    // MARK: - Map

    private var mapLayer: some View {
        Map(position: $camera)
            .mapStyle(.standard(elevation: .flat))
            .ignoresSafeArea(edges: .top)
            .onMapCameraChange(frequency: .onEnd) { ctx in
                centre = ctx.region.center
                Task { await venues.loadNearby(around: centre); await reverseGeocodeCentre() }
            }
    }

    private var centrePin: some View {
        VStack(spacing: 0) {
            ZStack {
                Circle().fill(accent).frame(width: 30, height: 30)
                    .overlay(Circle().stroke(.white, lineWidth: 3))
                    .shadow(color: accent.opacity(0.5), radius: 8)
                Image(systemName: isLive ? "location.fill" : "mappin")
                    .font(.system(size: 13, weight: .bold)).foregroundStyle(.white)
            }
            Rectangle().fill(accent).frame(width: 3, height: 10)
            Circle().fill(.black.opacity(0.25)).frame(width: 8, height: 3)
        }
        .scaleEffect(pinBounce ? 1.25 : 1)
        .offset(y: -16)
        .animation(.spring(response: 0.35, dampingFraction: 0.55), value: pinBounce)
        .allowsHitTesting(false)
    }

    // MARK: - Places list (current · search · nearby)

    private var placesList: some View {
        List {
            Section {
                searchField
            }

            Section {
                row(icon: "mappin.circle.fill", tint: Color(red: 1, green: 0.42, blue: 0.42),
                    title: t("locationPicker.sendStatic", "Отправить эту геопозицию"),
                    subtitle: centreAddress ?? String(format: "%.5f°, %.5f°", centre.latitude, centre.longitude)) {
                    send(centre.latitude, centre.longitude, label: centreAddress)
                }
                if let c = locator.coordinate {
                    row(icon: "location.circle.fill", tint: Color(red: 0.02, green: 0.6, blue: 0.95),
                        title: t("locationPicker.myLocation", "Моё местоположение"),
                        subtitle: t("locationPicker.myLocationSub", "Точная геопозиция")) {
                        send(c.latitude, c.longitude, label: t("locationPicker.myLocation", "Моё местоположение"))
                    }
                }
            }

            let showSearch = !venues.query.trimmingCharacters(in: .whitespaces).isEmpty
            Section(showSearch ? t("locationPicker.results", "Результаты")
                              : t("locationPicker.nearby", "Поблизости")) {
                if venues.loading && (showSearch ? venues.results : venues.nearby).isEmpty {
                    HStack { ProgressView(); Text(t("common.loading", "Загрузка…")).foregroundStyle(.secondary) }
                }
                ForEach(showSearch ? venues.results : venues.nearby) { v in
                    row(icon: "mappin.and.ellipse", tint: .secondary,
                        title: v.name, subtitle: v.subtitle) {
                        send(v.coordinate.latitude, v.coordinate.longitude, label: v.name)
                    }
                }
            }
        }
        .listStyle(.plain)
        .scrollDismissesKeyboard(.interactively)
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField(t("locationPicker.searchPlaces", "Поиск мест"), text: $venues.query)
                .textFieldStyle(.plain)
                .autocorrectionDisabled()
                .onChange(of: venues.query) { _, q in
                    Task { await venues.runSearch(q, around: centre) }
                }
            if !venues.query.isEmpty {
                Button { venues.query = ""; venues.results = [] } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder
    private func row(icon: String, tint: Color, title: String, subtitle: String?,
                     action: @escaping () -> Void) -> some View {
        Button(action: { UIImpactFeedbackGenerator(style: .light).impactOccurred(); action() }) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 30)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary).lineLimit(1)
                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Live bar

    private var liveBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "dot.radiowaves.left.and.right")
                .foregroundStyle(isLive ? accent : .secondary)
            ForEach(liveOptions, id: \.mins) { opt in
                Button {
                    withAnimation(.snappy) { liveMinutes = liveMinutes == opt.mins ? 0 : opt.mins }
                } label: {
                    Text(opt.label)
                        .font(.caption2.weight(.bold))
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(liveMinutes == opt.mins ? accent : Color(.tertiarySystemFill), in: Capsule())
                        .foregroundStyle(liveMinutes == opt.mins ? .white : .secondary)
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 4)
            Button {
                send(centre.latitude, centre.longitude,
                     label: isLive ? nil : centreAddress,
                     minutes: liveMinutes)
            } label: {
                Image(systemName: isLive ? "location.fill.viewfinder" : "paperplane.fill")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 46, height: 38)
                    .background(accent, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
        .background(.bar)
    }

    // MARK: - Actions

    private func send(_ lat: Double, _ lon: Double, label: String?, minutes: Int = 0) {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        onSend(lat, lon, label, minutes)
        dismiss()
    }

    private func recentre() {
        guard let c = locator.coordinate else { return }
        centre = c
        withAnimation(.spring(response: 0.5, dampingFraction: 0.7)) {
            camera = .region(MKCoordinateRegion(center: c,
                span: MKCoordinateSpan(latitudeDelta: 0.01, longitudeDelta: 0.01)))
        }
        Task { await venues.loadNearby(around: c); await reverseGeocodeCentre() }
    }

    private func reverseGeocodeCentre() async {
        let loc = CLLocation(latitude: centre.latitude, longitude: centre.longitude)
        let marks = try? await CLGeocoder().reverseGeocodeLocation(loc)
        if let p = marks?.first {
            let parts = [p.name, p.thoroughfare, p.locality].compactMap { $0 }
            var seen = Set<String>(); var ordered: [String] = []
            for s in parts where !seen.contains(s) { seen.insert(s); ordered.append(s) }
            centreAddress = ordered.isEmpty ? nil : ordered.joined(separator: ", ")
        }
    }
}

// MARK: - Venue search (MapKit POIs + text search)

struct Venue: Identifiable {
    let id = UUID()
    let name: String
    let subtitle: String?
    let coordinate: CLLocationCoordinate2D

    init(item: MKMapItem, from center: CLLocationCoordinate2D) {
        self.name = item.name ?? t("chat.location", "Местоположение")
        let coord = item.placemark.coordinate
        self.coordinate = coord
        let dist = CLLocation(latitude: center.latitude, longitude: center.longitude)
            .distance(from: CLLocation(latitude: coord.latitude, longitude: coord.longitude))
        let distStr = dist >= 1000 ? String(format: "%.1f km", dist / 1000) : "\(Int(dist)) m"
        let place = [item.placemark.thoroughfare, item.placemark.locality].compactMap { $0 }.first
        self.subtitle = [distStr, place].compactMap { $0 }.joined(separator: " · ")
    }
}

@MainActor
final class VenueSearch: ObservableObject {
    @Published var nearby: [Venue] = []
    @Published var results: [Venue] = []
    @Published var query = ""
    @Published var loading = false

    func loadNearby(around center: CLLocationCoordinate2D) async {
        loading = true
        defer { loading = false }
        let req = MKLocalPointsOfInterestRequest(center: center, radius: 1500)
        if let resp = try? await MKLocalSearch(request: req).start() {
            nearby = resp.mapItems.prefix(30).map { Venue(item: $0, from: center) }
        }
    }

    func runSearch(_ text: String, around center: CLLocationCoordinate2D) async {
        let q = text.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { results = []; return }
        loading = true
        defer { loading = false }
        let req = MKLocalSearch.Request()
        req.naturalLanguageQuery = q
        req.region = MKCoordinateRegion(center: center,
                                        span: MKCoordinateSpan(latitudeDelta: 0.2, longitudeDelta: 0.2))
        if let resp = try? await MKLocalSearch(request: req).start() {
            // Only keep the latest query's results.
            guard q == query.trimmingCharacters(in: .whitespaces) else { return }
            results = resp.mapItems.prefix(30).map { Venue(item: $0, from: center) }
        }
    }
}

// MARK: - One-shot locator

/// Minimal CoreLocation wrapper: asks for when-in-use permission and
/// publishes the first fix. No continuous tracking here — the picker only
/// needs an initial centre + a "recentre on me" coordinate.
@MainActor
final class OneShotLocator: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published var coordinate: CLLocationCoordinate2D?

    private let manager = CLLocationManager()

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
    }

    func request() {
        switch manager.authorizationStatus {
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse, .authorizedAlways:
            manager.requestLocation()
        default:
            break
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        if status == .authorizedWhenInUse || status == .authorizedAlways {
            manager.requestLocation()
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let loc = locations.last else { return }
        let coord = loc.coordinate
        Task { @MainActor in self.coordinate = coord }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}
}
