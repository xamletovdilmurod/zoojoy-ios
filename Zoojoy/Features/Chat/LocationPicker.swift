import SwiftUI
import MapKit
import CoreLocation

/// In-app location picker, mirroring `components/chat/LocationPicker.tsx`.
/// The user sees a live MapKit map, can pan to move the centre pin (or tap
/// «Я здесь» to recentre on their current fix), and sends either a static
/// pin («Отправить эту геопозицию») or a LIVE share for 15 мин / 1 час /
/// 8 часов. Returns the picked coordinate + optional live-minutes via
/// `onSend`; the caller posts it through `ChatAPI.sendLocation`.
struct LocationPickerView: View {
    /// When opened from «Трансляция», the live-share defaults are pre-armed
    /// (15 мин) so the primary action is "share live" out of the box.
    var initialLiveMinutes: Int = 0
    /// liveMinutes == 0 → static pin; > 0 → live share for that many minutes.
    let onSend: (_ lat: Double, _ lon: Double, _ label: String?, _ liveMinutes: Int) -> Void
    @Environment(\.dismiss) private var dismiss

    @StateObject private var locator = OneShotLocator()
    @State private var camera: MapCameraPosition = .automatic
    /// The map's current centre — the pin sits dead-centre (Telegram /
    /// Apple Maps "move the map under a fixed pin" model), so this updates
    /// as the user pans.
    @State private var centre = CLLocationCoordinate2D(latitude: 41.311, longitude: 69.279) // Tashkent fallback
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
        [
            (15, t("locationPicker.live15", "15 мин")),
            (60, t("locationPicker.live1h", "1 час")),
            (480, t("locationPicker.live8h", "8 часов")),
        ]
    }

    private var isLive: Bool { liveMinutes > 0 }
    private var accent: Color {
        isLive ? Color(red: 0.02, green: 0.78, blue: 0.93) : Color(red: 1, green: 0.42, blue: 0.42)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                mapLayer
                centrePin
            }
            .safeAreaInset(edge: .bottom) { bottomPanel }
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
            }
            .onChange(of: locator.coordinate?.latitude) { _, _ in
                // First GPS fix: drop the pin on the user with a small bounce.
                guard let c = locator.coordinate, !hasFix else { return }
                hasFix = true
                centre = c
                withAnimation(.spring(response: 0.5, dampingFraction: 0.6)) {
                    camera = .region(MKCoordinateRegion(center: c,
                        span: MKCoordinateSpan(latitudeDelta: 0.01, longitudeDelta: 0.01)))
                }
                pinBounce = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { pinBounce = false }
            }
        }
    }

    // MARK: - Map

    private var mapLayer: some View {
        Map(position: $camera)
            .mapStyle(.standard(elevation: .flat))
            .ignoresSafeArea(edges: .top)
            .onMapCameraChange(frequency: .continuous) { ctx in
                centre = ctx.region.center
            }
    }

    /// A fixed centre pin (the map moves under it). Bounces in on first fix.
    private var centrePin: some View {
        VStack(spacing: 0) {
            ZStack {
                Circle()
                    .fill(accent)
                    .frame(width: 30, height: 30)
                    .overlay(Circle().stroke(.white, lineWidth: 3))
                    .shadow(color: accent.opacity(0.5), radius: 8)
                Image(systemName: isLive ? "location.fill" : "mappin")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white)
            }
            // Little stem so the pin "points" at the centre coordinate.
            Rectangle()
                .fill(accent)
                .frame(width: 3, height: 10)
            Circle().fill(.black.opacity(0.25)).frame(width: 8, height: 3)
        }
        .scaleEffect(pinBounce ? 1.25 : 1)
        .offset(y: -16) // lift so the stem tip lands on the centre
        .animation(.spring(response: 0.35, dampingFraction: 0.55), value: pinBounce)
        .allowsHitTesting(false)
    }

    // MARK: - Bottom panel

    private var bottomPanel: some View {
        VStack(spacing: 12) {
            liveRow

            Text(String(format: "%.5f°, %.5f°", centre.latitude, centre.longitude))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)

            Button {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                onSend(centre.latitude, centre.longitude, nil, liveMinutes)
                dismiss()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: isLive ? "location.fill.viewfinder" : "paperplane.fill")
                    Text(isLive ? t("locationPicker.shareLive", "Транслировать геопозицию") : t("locationPicker.sendStatic", "Отправить эту геопозицию"))
                        .font(.subheadline.weight(.bold))
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(accent, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 8)
        .background(.bar)
    }

    private var liveRow: some View {
        HStack(spacing: 8) {
            Image(systemName: "dot.radiowaves.left.and.right")
                .foregroundStyle(isLive ? accent : .secondary)
            Text(t("locationPicker.broadcast", "Транслировать"))
                .font(.subheadline.weight(.semibold))
            Spacer()
            ForEach(liveOptions, id: \.mins) { opt in
                Button {
                    withAnimation(.snappy) {
                        liveMinutes = liveMinutes == opt.mins ? 0 : opt.mins
                    }
                } label: {
                    Text(opt.label)
                        .font(.caption2.weight(.bold))
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(liveMinutes == opt.mins ? accent : Color(.tertiarySystemFill),
                                    in: Capsule())
                        .foregroundStyle(liveMinutes == opt.mins ? .white : .secondary)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func recentre() {
        guard let c = locator.coordinate else { return }
        centre = c
        withAnimation(.spring(response: 0.5, dampingFraction: 0.7)) {
            camera = .region(MKCoordinateRegion(center: c,
                span: MKCoordinateSpan(latitudeDelta: 0.01, longitudeDelta: 0.01)))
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
            // CLLocationManager methods are safe to call off the main actor.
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
