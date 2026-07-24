import SwiftUI
import MapKit
import CoreLocation
import PhotosUI

// MARK: - Palette / rarity

enum QuestTint {
    static let coral  = Color(red: 1.00, green: 0.42, blue: 0.42)
    static let violet = Color(red: 0.49, green: 0.36, blue: 0.99)
    static let grad = LinearGradient(colors: [coral, violet], startPoint: .topLeading, endPoint: .bottomTrailing)
    static func rarity(_ r: String) -> Color {
        switch r {
        case "epic": return Color(red: 1.0, green: 0.72, blue: 0.2)
        case "rare": return violet
        default:     return Color.gray
        }
    }
    static func rarityLabel(_ r: String) -> String {
        switch r {
        case "epic": return t("quest.epic", "Эпический")
        case "rare": return t("quest.rare", "Редкий")
        default:     return t("quest.common", "Обычный")
        }
    }
}

extension GameAPI.Creature {
    var coord: CLLocationCoordinate2D { .init(latitude: lat, longitude: lon) }
    var inRange: Bool { (distanceM ?? .max) <= catchRadiusM }
}

extension GameAPI.LostPet {
    var coord: CLLocationCoordinate2D? {
        guard let la = lastSeenLat.flatMap(Double.init),
              let lo = lastSeenLon.flatMap(Double.init) else { return nil }
        return .init(latitude: la, longitude: lo)
    }
}

/// Straight-line distance in metres between two coordinates (haversine).
func questDistanceM(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Int {
    Int(CLLocation(latitude: a.latitude, longitude: a.longitude)
        .distance(from: CLLocation(latitude: b.latitude, longitude: b.longitude)))
}

func questDistanceText(_ m: Int) -> String {
    m < 1000 ? "\(m) " + t("quest.m", "м") : String(format: "%.1f " + t("quest.km", "км"), Double(m) / 1000)
}

// MARK: - Location

final class GameLocation: NSObject, ObservableObject, CLLocationManagerDelegate {
    private let mgr = CLLocationManager()
    @Published var coord: CLLocationCoordinate2D?
    @Published var denied = false
    /// Compass heading in degrees (0 = north, clockwise). Drives the direction
    /// beacon + proximity radar arrows so they point at the animal in the real
    /// world, not just relative to map-north.
    @Published var heading: CLLocationDirection?

    override init() {
        super.init()
        mgr.delegate = self
        mgr.desiredAccuracy = kCLLocationAccuracyBest
        mgr.headingFilter = 2   // degrees — smooth but responsive arrow
    }
    func start() {
        mgr.requestWhenInUseAuthorization()
        mgr.startUpdatingLocation()
        if CLLocationManager.headingAvailable() { mgr.startUpdatingHeading() }
    }
    func stop() { mgr.stopUpdatingLocation(); mgr.stopUpdatingHeading() }

    func locationManager(_ m: CLLocationManager, didUpdateLocations locs: [CLLocation]) {
        guard let l = locs.last else { return }
        Task { @MainActor in self.coord = l.coordinate }
    }
    func locationManager(_ m: CLLocationManager, didUpdateHeading h: CLHeading) {
        guard h.headingAccuracy >= 0 else { return }   // negative = invalid
        let deg = h.trueHeading >= 0 ? h.trueHeading : h.magneticHeading
        Task { @MainActor in self.heading = deg }
    }
    func locationManagerDidChangeAuthorization(_ m: CLLocationManager) {
        switch m.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways:
            m.startUpdatingLocation()
            if CLLocationManager.headingAvailable() { m.startUpdatingHeading() }
        case .denied, .restricted: Task { @MainActor in self.denied = true }
        default: break
        }
    }
}

// MARK: - View model

@MainActor
final class ZooQuestVM: ObservableObject {
    @Published var creatures: [GameAPI.Creature] = []
    @Published var collection: GameAPI.Collection?
    @Published var leaderboard: [GameAPI.LeaderRow] = []
    @Published var finds: [GameAPI.Find] = []
    @Published var lostPets: [GameAPI.LostPet] = []
    @Published var toast: String?
    @Published var busy = false

    func refreshNearby(_ c: CLLocationCoordinate2D) async {
        if let list = try? await GameAPI.nearby(lat: c.latitude, lon: c.longitude) {
            creatures = list
        }
    }
    func loadCollection() async { collection = try? await GameAPI.collection() }
    func loadLeaderboard() async {
        if let b = try? await GameAPI.leaderboard() { leaderboard = b.leaderboard }
    }
    func loadFinds() async {
        if let f = try? await GameAPI.finds() { finds = f.finds }
    }
    func loadLostPets() async {
        if let l = try? await GameAPI.lostPets() { lostPets = l.filter { $0.coord != nil } }
    }

    func capture(_ creature: GameAPI.Creature, at c: CLLocationCoordinate2D) async -> Bool {
        busy = true; defer { busy = false }
        do {
            let r = try await GameAPI.capture(creature.id, lat: c.latitude, lon: c.longitude)
            if r.caught == true {
                creatures.removeAll { $0.id == creature.id }
                await loadCollection()
                flash("🎉 " + t("quest.caught", "Поймал!") + " +\(r.points ?? creature.points)")
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                return true
            } else {
                flash(r.detail ?? t("quest.tooFar", "Подойдите ближе"))
                return false
            }
        } catch {
            flash(t("quest.tooFar", "Подойдите ближе"))
            return false
        }
    }

    func place(title: String, photo: Data, at c: CLLocationCoordinate2D, rarity: String) async -> Bool {
        busy = true; defer { busy = false }
        do {
            _ = try await GameAPI.place(title: title, photo: photo, lat: c.latitude, lon: c.longitude, rarity: rarity)
            flash("📍 " + t("quest.placed", "Спрятано! Пусть найдут."))
            return true
        } catch {
            flash(t("quest.placeFailed", "Не удалось спрятать. Попробуйте снова."))
            return false
        }
    }

    private func flash(_ s: String) {
        toast = s
        Task { try? await Task.sleep(nanoseconds: 2_400_000_000); if toast == s { toast = nil } }
    }
}

// MARK: - Mini-app shell (own liquid-glass bottom bar)

struct ZooQuestView: View {
    enum Tab { case map, collection, board }
    @Environment(\.dismiss) private var dismiss
    @StateObject private var vm = ZooQuestVM()
    @StateObject private var loc = GameLocation()
    @State private var tab: Tab = .map
    @State private var showGuide = false
    @State private var guideDismissed = false

    var body: some View {
        ZStack(alignment: .bottom) {
            Group {
                switch tab {
                case .map:        QuestMapTab(vm: vm, loc: loc)
                case .collection: QuestCollectionTab(vm: vm)
                case .board:      QuestBoardTab(vm: vm)
                }
            }
            .ignoresSafeArea(edges: .bottom)

            glassBar
            if let toast = vm.toast { toastView(toast) }
        }
        .safeAreaInset(edge: .top) {
            VStack(spacing: 0) {
                header
                if !guideDismissed {
                    guideBanner
                }
            }
        }
        .sheet(isPresented: $showGuide) { QuestGuideSheet() }
        .onAppear { loc.start(); Task { await vm.loadCollection(); await vm.loadFinds(); await vm.loadLostPets() } }
        .onDisappear { loc.stop() }
        .onChange(of: loc.coord?.latitude) { _, _ in
            if let c = loc.coord { Task { await vm.refreshNearby(c) } }
        }
        .onChange(of: tab) { _, newTab in
            if newTab == .board { Task { await vm.loadLeaderboard() } }
            if newTab == .collection { Task { await vm.loadCollection() } }
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "pawprint.circle.fill").font(.title2).foregroundStyle(QuestTint.grad)
            Text("ZooQuest").font(.title3.bold())
            Spacer()
            if let pts = vm.collection?.totalPoints {
                Label("\(pts)", systemImage: "star.fill")
                    .font(.subheadline.bold()).foregroundStyle(.orange)
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(.regularMaterial, in: Capsule())
            }
            Button { dismiss() } label: {
                Image(systemName: "xmark.circle.fill").font(.title2).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(.bar)
    }

    /// Entry banner: offers the "how to report a lost pet / mark an animal"
    /// guide every time the game opens (dismissible for the session).
    private var guideBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "questionmark.bubble.fill")
                .font(.title3).foregroundStyle(QuestTint.grad)
            VStack(alignment: .leading, spacing: 1) {
                Text(t("quest.guideTitle", "Пропал питомец? Нашли животное?"))
                    .font(.footnote.weight(.bold))
                Text(t("quest.guideSub", "Узнайте, как правильно сообщить — это займёт минуту"))
                    .font(.caption2).foregroundStyle(.secondary)
            }
            Spacer(minLength: 6)
            Button { showGuide = true } label: {
                Text(t("quest.guideShow", "Гайд"))
                    .font(.caption.weight(.black)).foregroundStyle(.white)
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(QuestTint.grad, in: Capsule())
            }
            Button { withAnimation(.easeOut(duration: 0.2)) { guideDismissed = true } } label: {
                Image(systemName: "xmark").font(.caption.weight(.bold)).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(.bar)
        .overlay(alignment: .bottom) { Divider() }
        .transition(.move(edge: .top).combined(with: .opacity))
    }

    private var glassBar: some View {
        HStack(spacing: 0) {
            barItem(.map, "map.fill", t("quest.tab.map", "Карта"))
            barItem(.collection, "square.grid.2x2.fill", t("quest.tab.collection", "Коллекция"))
            barItem(.board, "trophy.fill", t("quest.tab.board", "Рейтинг"))
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().stroke(.white.opacity(0.12)))
        .shadow(color: .black.opacity(0.18), radius: 14, y: 6)
        .padding(.horizontal, 40).padding(.bottom, 10)
    }

    private func barItem(_ t: Tab, _ icon: String, _ label: String) -> some View {
        Button { withAnimation(.snappy) { tab = t } } label: {
            VStack(spacing: 3) {
                Image(systemName: icon).font(.system(size: 18, weight: .semibold))
                Text(label).font(.system(size: 10, weight: .medium))
            }
            .foregroundStyle(tab == t ? AnyShapeStyle(QuestTint.grad) : AnyShapeStyle(Color.secondary))
            .frame(maxWidth: .infinity)
            .scaleEffect(tab == t ? 1.08 : 1)
        }
        .buttonStyle(.plain)
    }

    private func toastView(_ s: String) -> some View {
        Text(s).font(.subheadline.bold()).foregroundStyle(.white)
            .padding(.horizontal, 16).padding(.vertical, 10)
            .background(Color.black.opacity(0.82), in: Capsule())
            .padding(.bottom, 96)
            .transition(.move(edge: .bottom).combined(with: .opacity))
    }
}

// MARK: - Map tab

private struct QuestMapTab: View {
    @ObservedObject var vm: ZooQuestVM
    @ObservedObject var loc: GameLocation
    @State private var camera: MapCameraPosition = .userLocation(fallback: .automatic)
    @State private var selected: GameAPI.Creature?
    @State private var showPlace = false
    @State private var showFinds = false
    /// The find whose spot is highlighted on the map after a ticker/list tap.
    @State private var focusedFind: GameAPI.Find?
    /// Active hunt target — «Начать поиск» guides the player to it.
    @State private var hunt: GameAPI.Creature?
    @State private var selectedLost: GameAPI.LostPet?
    /// In-app walking route (real MKDirections geometry) + who it leads to.
    @State private var routePoints: [CLLocationCoordinate2D] = []
    @State private var routeLost: GameAPI.LostPet?
    @State private var followMe = false
    /// Navigation state: turn-by-turn steps, destination, live ETA, re-routing.
    @State private var navSteps: [QuestNavStep] = []
    @State private var routeDest: CLLocationCoordinate2D?
    @State private var routeMetersLeft: Int?
    @State private var offRouteTicks = 0
    @State private var rerouting = false
    /// Final-approach aids: metal-detector haptics + warmer/colder read.
    @StateObject private var pinger = QuestHapticPinger()
    @State private var lastApproachDist: Int?
    @State private var warmer: Bool?

    struct QuestNavStep: Equatable {
        let text: String
        let endLat: Double
        let endLon: Double
        var icon: String = "arrow.up"   // maneuver glyph, computed from geometry
        var end: CLLocationCoordinate2D { .init(latitude: endLat, longitude: endLon) }
    }
    /// One-shot guards + the found-report celebration/chat flow.
    @State private var autoCaught = false
    @State private var reportingFound = false
    @State private var foundChat: FoundChatRef?
    /// The full-screen Zoojoy navigator target (creature or lost pet).
    @State private var navTarget: NavTarget?

    struct FoundChatRef: Identifiable { let id: Int; let paws: Int }

    private var sortedNearby: [GameAPI.Creature] {
        vm.creatures.sorted { ($0.distanceM ?? .max) < ($1.distanceM ?? .max) }
    }

    // MARK: Navigator (beacon / radar) helpers

    /// Whoever the player is currently navigating to (creature or lost pet).
    private var activeTarget: CLLocationCoordinate2D? { hunt?.coord ?? routeLost?.coord }
    /// Distance at which "you're there" — a creature's real catch radius, or 80 m for a lost pet.
    private var activeCatchRadius: Int { hunt?.catchRadiusM ?? 80 }
    /// A stable key so we can react when navigation is cancelled/advanced.
    private var activeTargetKey: String? {
        if let h = hunt { return "c\(h.id)" }
        if let p = routeLost { return "l\(p.id)" }
        return nil
    }
    /// Arrow rotation: real-world bearing to the target minus the compass heading,
    /// so it points where to actually walk (falls back to map-north without a compass).
    private func beaconAngle(_ target: CLLocationCoordinate2D) -> Double {
        guard let me = loc.coord else { return 0 }
        return questBearing(from: me, to: target) - (loc.heading ?? 0)
    }

    /// Compass puck pointing at the target while it's still a walk away.
    @ViewBuilder private var directionBeacon: some View {
        if let target = activeTarget, let me = loc.coord, !autoCaught,
           questDistanceM(me, target) > 140 {
            QuestDirectionBeacon(relativeAngle: beaconAngle(target),
                                 distanceM: questDistanceM(me, target))
                .padding(.leading, 18).padding(.bottom, 156)
                .transition(.scale.combined(with: .opacity))
        }
    }

    /// Pulsing finder for the final ~140 m, where street routing can't help.
    @ViewBuilder private var proximityRadar: some View {
        if let target = activeTarget, let me = loc.coord, !autoCaught,
           questDistanceM(me, target) <= 140 {
            let d = questDistanceM(me, target)
            QuestProximityRadar(relativeAngle: beaconAngle(target),
                                distanceM: d,
                                warmer: warmer,
                                inRange: d <= activeCatchRadius)
                .offset(y: -24)
                .allowsHitTesting(false)
                .transition(.scale.combined(with: .opacity))
        }
    }

    /// Drive the warmer/colder read + haptic pinger from each location fix.
    /// Silent while the full-screen navigator is up — it owns the haptics then.
    private func updateApproach(at me: CLLocationCoordinate2D) {
        guard navTarget == nil, let target = activeTarget else {
            pinger.stop(); lastApproachDist = nil; warmer = nil; return
        }
        let d = questDistanceM(me, target)
        if let prev = lastApproachDist, abs(prev - d) >= 2 {
            withAnimation(.easeInOut(duration: 0.3)) { warmer = d < prev }
        }
        lastApproachDist = d
        pinger.update(distanceM: d, active: !autoCaught && d > activeCatchRadius)
    }

    /// Build the full-screen navigator target for a creature — arrive = catch.
    private func creatureNav(_ c: GameAPI.Creature) -> NavTarget {
        NavTarget(id: "c\(c.id)", coord: c.coord, title: c.title, photoUrl: c.photoUrl,
                  tint: QuestTint.rarity(c.rarity), catchRadiusM: c.catchRadiusM,
                  arriveLabel: t("quest.catch", "Поймать")) { me in
            await vm.capture(c, at: me)
        }
    }

    /// …and for a lost pet — arrive = report found + open the owner chat.
    private func lostNav(_ p: GameAPI.LostPet) -> NavTarget? {
        guard let coord = p.coord else { return nil }
        return NavTarget(id: "l\(p.id)", coord: coord, title: p.animal.title,
                         photoUrl: p.photoUrl ?? p.animal.primaryImageUrl,
                         tint: .red, catchRadiusM: 80,
                         arriveLabel: t("quest.foundIt", "Я нашёл его!")) { me in
            guard let r = try? await GameAPI.reportFound(p.id, lat: me.latitude, lon: me.longitude),
                  r.ok == true else {
                await MainActor.run { vm.toast = t("quest.foundFailed", "Не удалось отправить — попробуйте ещё раз") }
                return false
            }
            await MainActor.run {
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                vm.toast = "🎉 +\(r.pawsAwarded ?? 100) 🐾 " + t("quest.ownerNotified", "Владелец уведомлён!")
                routeLost = nil
                if let chatId = r.conversationId { foundChat = FoundChatRef(id: chatId, paws: r.pawsAwarded ?? 100) }
            }
            return true
        }
    }

    var body: some View {
        Map(position: $camera) {
            UserAnnotation()
            ForEach(vm.creatures) { c in
                // Catch-radius ring so players see exactly how close they must get.
                MapCircle(center: c.coord, radius: CLLocationDistance(c.catchRadiusM))
                    .foregroundStyle(QuestTint.rarity(c.rarity).opacity(0.10))
                    .stroke(QuestTint.rarity(c.rarity).opacity(0.35), lineWidth: 1)
                Annotation(c.title, coordinate: c.coord) { CreaturePin(creature: c) { focus(c) } }
            }
            ForEach(vm.lostPets) { p in
                if let coord = p.coord {
                    Annotation("", coordinate: coord) { LostPetPin(pet: p) { selectedLost = p } }
                }
            }
            if let f = focusedFind {
                Annotation("", coordinate: .init(latitude: f.lat, longitude: f.lon)) {
                    FoundSpotMarker(find: f) { focusedFind = nil }
                }
            }
            if !routePoints.isEmpty {
                MapPolyline(coordinates: routePoints)
                    .stroke(.white.opacity(0.9),
                            style: StrokeStyle(lineWidth: 9, lineCap: .round, lineJoin: .round))
                MapPolyline(coordinates: routePoints)
                    .stroke(QuestTint.violet,
                            style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
                ForEach(Array(navSteps.enumerated()), id: \.offset) { _, step in
                    Annotation("", coordinate: step.end) {
                        Circle().fill(.white)
                            .frame(width: 10, height: 10)
                            .overlay(Circle().stroke(QuestTint.violet, lineWidth: 2.5))
                    }
                }
            } else if let target = hunt, let me = loc.coord {
                MapPolyline(coordinates: [me, target.coord])
                    .stroke(QuestTint.violet.opacity(0.75),
                            style: StrokeStyle(lineWidth: 3, dash: [7, 6]))
            }
        }
        .mapStyle(.standard(pointsOfInterest: .excludingAll))
        .overlay(alignment: .top) {
            VStack(spacing: 8) {
                FindsTicker(finds: vm.finds) { jump(to: $0) }
                if let target = hunt { huntHUD(target) }
                if let pet = routeLost { lostRouteHUD(pet) }
            }
        }
        .overlay(alignment: .bottom) {
            VStack(spacing: 10) {
                if hunt == nil, routeLost == nil, !sortedNearby.isEmpty { startHuntButton }
                nearbyCarousel
            }
        }
        .overlay(alignment: .bottomTrailing) {
            VStack(spacing: 12) {
                if hunt != nil || routeLost != nil { recenterButton }
                placeButton
            }
        }
        .overlay(alignment: .bottomLeading) { directionBeacon }
        .overlay { proximityRadar }
        .animation(.spring(response: 0.4, dampingFraction: 0.8), value: activeTargetKey)
        .sheet(item: $selected) { c in
            CaptureSheet(creature: c, vm: vm, coord: loc.coord) { target in
                selected = nil
                hunt = target
                navTarget = creatureNav(target)
            }
        }
        .sheet(isPresented: $showPlace) { PlaceSheet(vm: vm, coord: loc.coord) }
        .sheet(item: $selectedLost) { p in
            LostPetSheet(pet: p) { pet in
                selectedLost = nil
                routeLost = pet
                autoCaught = false
                if let nt = lostNav(pet) { navTarget = nt }
            }
        }
        .sheet(isPresented: $showFinds) {
            FindsSheet(finds: vm.finds) { f in
                showFinds = false
                jump(to: f)
            }
        }
        .sheet(item: $foundChat) { chat in
            NavigationStack {
                ConversationView(conversationId: chat.id)
            }
        }
        .fullScreenCover(item: $navTarget) { target in
            ZoojoyNavigatorView(loc: loc, target: target)
        }
        .onChange(of: vm.creatures) { _, list in
            // The hunted creature disappears from the list once caught (or
            // deactivated) — advance to the next nearest target.
            if let h = hunt, !list.contains(where: { $0.id == h.id }) {
                routePoints = []
                navSteps = []
                routeDest = nil
                autoCaught = false
                hunt = list.min { ($0.distanceM ?? .max) < ($1.distanceM ?? .max) }
                if let next = hunt {
                    focusCamera(next.coord)
                }
            }
        }
        .onChange(of: loc.coord?.latitude) { _, _ in
            guard let me = loc.coord else { return }
            updateNavigation(at: me)
            updateApproach(at: me)
            // ARRIVAL — creature: the system notices and catches automatically.
            if let target = hunt, !autoCaught,
               questDistanceM(me, target.coord) <= target.catchRadiusM {
                autoCaught = true
                pinger.stop()
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                Task { _ = await vm.capture(target, at: me) }
            }
        }
        .onChange(of: activeTargetKey) { _, key in
            if key == nil { pinger.stop(); warmer = nil; lastApproachDist = nil }
        }
        .onDisappear { pinger.stop() }
    }

    /// Real walking navigation via MKDirections: asks for alternates and takes
    /// the FASTEST, keeps the turn-by-turn steps, falls back to a straight line.
    private func buildRoute(to dest: CLLocationCoordinate2D) async {
        followMe = true
        routeDest = dest
        guard let me = loc.coord else { return }
        let req = MKDirections.Request()
        req.source = MKMapItem(placemark: MKPlacemark(coordinate: me))
        req.destination = MKMapItem(placemark: MKPlacemark(coordinate: dest))
        req.transportType = .walking
        req.requestsAlternateRoutes = true
        let routes = (try? await MKDirections(request: req).calculate().routes) ?? []
        if let route = routes.min(by: { $0.expectedTravelTime < $1.expectedTravelTime }) {
            let poly = route.polyline
            var coords = [CLLocationCoordinate2D](repeating: .init(), count: poly.pointCount)
            poly.getCoordinates(&coords, range: NSRange(location: 0, length: poly.pointCount))
            routePoints = coords
            routeMetersLeft = Int(route.distance)
            navSteps = route.steps.compactMap { step in
                guard !step.instructions.isEmpty, step.polyline.pointCount > 0 else { return nil }
                var end = [CLLocationCoordinate2D](repeating: .init(), count: step.polyline.pointCount)
                step.polyline.getCoordinates(&end, range: NSRange(location: 0, length: step.polyline.pointCount))
                return QuestNavStep(text: step.instructions,
                                    endLat: end.last!.latitude, endLon: end.last!.longitude)
            }
            // Maneuver glyphs from geometry: the turn made at each step's end is
            // the bearing change from the segment leading in vs the one leading
            // out. Last step = arrival. Language-independent (no text parsing).
            let pts = [me] + navSteps.map(\.end)
            for i in navSteps.indices {
                if i >= navSteps.count - 1 {
                    navSteps[i].icon = "mappin.and.ellipse"
                } else {
                    let incoming = questBearing(from: pts[i], to: pts[i + 1])
                    let outgoing = questBearing(from: pts[i + 1], to: pts[i + 2])
                    navSteps[i].icon = questManeuverIcon(turn: outgoing - incoming)
                }
            }
        } else {
            routePoints = [me, dest]
            routeMetersLeft = questDistanceM(me, dest)
            navSteps = []
        }
        offRouteTicks = 0
        // Yandex/Google-style follow: heading-up camera that rotates with the
        // walker; MapKit keeps tracking until the user pans away.
        withAnimation(.easeInOut(duration: 0.6)) {
            camera = .userLocation(followsHeading: true, fallback: .automatic)
        }
    }

    /// Live navigation upkeep on every location fix: trim the walked part of
    /// the line, advance past finished turns, refresh the remaining distance,
    /// and RE-ROUTE automatically when the walker strays from the path.
    private func updateNavigation(at me: CLLocationCoordinate2D) {
        guard let dest = routeDest else { return }
        routeMetersLeft = questDistanceM(me, dest)
        while let s = navSteps.first, questDistanceM(me, s.end) < 15 {
            navSteps.removeFirst()
        }
        guard routePoints.count > 1 else { return }
        var nearest = Int.max
        var nearestIdx = 0
        for (i, p) in routePoints.enumerated() {
            let d = questDistanceM(me, p)
            if d < nearest { nearest = d; nearestIdx = i }
        }
        if nearestIdx > 0, nearest < 35 {
            routePoints.removeFirst(nearestIdx)
        }
        if nearest > 45 {
            offRouteTicks += 1
            if offRouteTicks >= 2, !rerouting {
                rerouting = true
                Task {
                    await buildRoute(to: dest)
                    rerouting = false
                }
            }
        } else {
            offRouteTicks = 0
        }
    }

    /// Turn-by-turn banner shown inside both route HUDs while steps remain:
    /// maneuver glyph, distance to the turn, the instruction, remaining + ETA.
    @ViewBuilder private var navRow: some View {
        if let me = loc.coord, let step = navSteps.first {
            QuestManeuverBanner(
                icon: step.icon,
                distanceToTurnM: questDistanceM(me, step.end),
                instruction: step.text,
                remainingM: routeMetersLeft,
                rerouting: rerouting)
        }
    }

    private var recenterButton: some View {
        Button {
            followMe = true
            withAnimation(.easeInOut(duration: 0.4)) {
                camera = .userLocation(followsHeading: true, fallback: .automatic)
            }
        } label: {
            Image(systemName: "location.fill").font(.title3.bold())
                .foregroundStyle(followMe ? QuestTint.violet : Color.secondary)
                .frame(width: 48, height: 48).background(.regularMaterial, in: Circle())
                .overlay(Circle().stroke(.white.opacity(0.15)))
                .shadow(color: .black.opacity(0.2), radius: 8, y: 4)
        }
    }

    /// Route panel for a LOST pet: live distance, and on arrival the big
    /// «Я нашёл его!» — messages the owner + opens the chat to arrange
    /// the handover, with paws as a thank-you.
    private func lostRouteHUD(_ pet: GameAPI.LostPet) -> some View {
        let dist = (loc.coord != nil && pet.coord != nil) ? questDistanceM(loc.coord!, pet.coord!) : nil
        let arrived = (dist ?? .max) <= 80
        return VStack(spacing: 10) {
            navRow
            HStack(spacing: 12) {
                ZStack {
                    Circle().stroke(Color.red, lineWidth: 2.5).frame(width: 44, height: 44)
                    if let u = pet.photoUrl ?? pet.animal.primaryImageUrl, let url = URL(string: u) {
                        AsyncImage(url: url) { $0.resizable().scaledToFill() } placeholder: { Color(.secondarySystemFill) }
                            .frame(width: 38, height: 38).clipShape(Circle())
                    }
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(pet.animal.title).font(.subheadline.weight(.bold)).lineLimit(1)
                    if let dist {
                        Label(arrived ? t("quest.lostArrived", "Вы на месте — осмотритесь!") : questDistanceText(dist),
                              systemImage: arrived ? "eye.fill" : "figure.walk")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(arrived ? .green : .secondary)
                            .contentTransition(.numericText())
                    }
                }
                Spacer(minLength: 6)
                Button { routeLost = nil; routePoints = []; followMe = false; navSteps = []; routeDest = nil } label: {
                    Image(systemName: "xmark.circle.fill").font(.title3).foregroundStyle(.secondary)
                }
            }
            if arrived {
                Button {
                    guard !reportingFound else { return }
                    reportingFound = true
                    Task {
                        defer { reportingFound = false }
                        if let r = try? await GameAPI.reportFound(pet.id, lat: loc.coord?.latitude, lon: loc.coord?.longitude),
                           r.ok == true, let chatId = r.conversationId {
                            UINotificationFeedbackGenerator().notificationOccurred(.success)
                            vm.toast = "🎉 +\(r.pawsAwarded ?? 100) 🐾 " + t("quest.ownerNotified", "Владелец уведомлён!")
                            routeLost = nil; routePoints = []; followMe = false; navSteps = []; routeDest = nil
                            foundChat = FoundChatRef(id: chatId, paws: r.pawsAwarded ?? 100)
                        } else {
                            vm.toast = t("quest.foundFailed", "Не удалось отправить — попробуйте ещё раз")
                        }
                    }
                } label: {
                    Label(t("quest.iFoundIt", "Я нашёл его! Сообщить владельцу"),
                          systemImage: "hands.sparkles.fill")
                        .font(.subheadline.weight(.black)).foregroundStyle(.white)
                        .frame(maxWidth: .infinity).padding(.vertical, 12)
                        .background(Color.green.gradient, in: RoundedRectangle(cornerRadius: 14))
                }
                .disabled(reportingFound)
            }
        }
        .padding(12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
            .stroke(arrived ? Color.green.opacity(0.6) : Color.red.opacity(0.35), lineWidth: 1.5))
        .shadow(color: .black.opacity(0.2), radius: 12, y: 5)
        .padding(.horizontal, 16)
        .transition(.move(edge: .top).combined(with: .opacity))
    }

    // MARK: Hunt mode

    /// Big CTA: pick the nearest uncaught creature and guide the player to it.
    private var startHuntButton: some View {
        Button {
            guard let target = sortedNearby.first else { return }
            hunt = target
            autoCaught = false
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            navTarget = creatureNav(target)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "location.north.circle.fill").font(.title3)
                Text(t("quest.startHunt", "Начать поиск")).font(.subheadline.weight(.black))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 22).padding(.vertical, 12)
            .background(QuestTint.grad, in: Capsule())
            .shadow(color: QuestTint.violet.opacity(0.45), radius: 12, y: 5)
        }
        .buttonStyle(.plain)
    }

    /// Live hunt panel: target, live distance, catch when in range, cancel.
    private func huntHUD(_ target: GameAPI.Creature) -> some View {
        let dist = loc.coord.map { questDistanceM($0, target.coord) }
        let inRange = (dist ?? .max) <= target.catchRadiusM
        return VStack(spacing: 8) {
            navRow
            huntHUDBody(target, dist: dist, inRange: inRange)
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
            .stroke(inRange ? Color.green.opacity(0.6) : .white.opacity(0.14), lineWidth: 1.5))
        .shadow(color: .black.opacity(0.2), radius: 12, y: 5)
        .padding(.horizontal, 16)
        .transition(.move(edge: .top).combined(with: .opacity))
    }

    private func huntHUDBody(_ target: GameAPI.Creature, dist: Int?, inRange: Bool) -> some View {
        HStack(spacing: 12) {
            ZStack {
                Circle().stroke(QuestTint.rarity(target.rarity), lineWidth: 2.5).frame(width: 46, height: 46)
                if let u = target.photoUrl, let url = URL(string: u) {
                    AsyncImage(url: url) { $0.resizable().scaledToFill() } placeholder: { Color(.secondarySystemFill) }
                        .frame(width: 40, height: 40).clipShape(Circle())
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(target.title).font(.subheadline.weight(.bold)).lineLimit(1)
                if let dist {
                    Label(inRange ? t("quest.inRange", "Вы на месте — ловите!") : questDistanceText(dist),
                          systemImage: inRange ? "checkmark.circle.fill" : "figure.walk")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(inRange ? .green : .secondary)
                        .contentTransition(.numericText())
                }
            }
            Spacer(minLength: 6)
            if inRange {
                Button {
                    guard let c = loc.coord else { return }
                    Task { _ = await vm.capture(target, at: c) }
                } label: {
                    Text(t("quest.catch", "Поймать"))
                        .font(.caption.weight(.black)).foregroundStyle(.white)
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(Color.green.gradient, in: Capsule())
                }
                .disabled(vm.busy)
            } else {
                Button {
                    navTarget = creatureNav(target)
                } label: {
                    Image(systemName: "arrow.triangle.turn.up.right.circle.fill")
                        .font(.title2).foregroundStyle(QuestTint.violet)
                }
            }
            Button { hunt = nil; routePoints = []; followMe = false; navSteps = []; routeDest = nil } label: {
                Image(systemName: "xmark.circle.fill").font(.title3).foregroundStyle(.secondary)
            }
        }
    }

    private func focusCamera(_ coord: CLLocationCoordinate2D) {
        withAnimation(.easeInOut(duration: 0.6)) {
            camera = .region(MKCoordinateRegion(center: coord,
                span: MKCoordinateSpan(latitudeDelta: 0.008, longitudeDelta: 0.008)))
        }
    }

    private func focus(_ c: GameAPI.Creature) {
        withAnimation(.easeInOut) {
            camera = .region(MKCoordinateRegion(center: c.coord,
                span: MKCoordinateSpan(latitudeDelta: 0.006, longitudeDelta: 0.006)))
        }
        selected = c
    }

    /// Fly to the exact spot a find happened and highlight it.
    private func jump(to f: GameAPI.Find) {
        focusedFind = f
        withAnimation(.easeInOut(duration: 0.6)) {
            camera = .region(MKCoordinateRegion(center: .init(latitude: f.lat, longitude: f.lon),
                span: MKCoordinateSpan(latitudeDelta: 0.008, longitudeDelta: 0.008)))
        }
    }

    private var placeButton: some View {
        VStack(spacing: 12) {
            Button { showFinds = true } label: {
                Image(systemName: "sparkle.magnifyingglass").font(.title3.bold()).foregroundStyle(QuestTint.violet)
                    .frame(width: 48, height: 48).background(.regularMaterial, in: Circle())
                    .overlay(Circle().stroke(.white.opacity(0.15)))
                    .shadow(color: .black.opacity(0.2), radius: 8, y: 4)
            }
            Button { showPlace = true } label: {
                Image(systemName: "plus").font(.title2.bold()).foregroundStyle(.white)
                    .frame(width: 56, height: 56).background(QuestTint.grad, in: Circle())
                    .shadow(color: QuestTint.violet.opacity(0.4), radius: 12, y: 5)
            }
        }
        .padding(.trailing, 18).padding(.bottom, 156)
    }

    @ViewBuilder private var nearbyCarousel: some View {
        if !sortedNearby.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(sortedNearby.prefix(12)) { c in
                        Button { focus(c) } label: { NearbyCard(creature: c) }.buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
            }
            .padding(.bottom, 76)
        }
    }
}

/// "N минут назад" for the finds feed.
func questAgo(_ s: Int) -> String {
    if s < 90 { return t("quest.justNow", "только что") }
    let m = s / 60
    if m < 60 { return "\(m) " + t("quest.minAgo", "мин назад") }
    let h = m / 60
    if h < 24 { return "\(h) " + t("quest.hourAgo", "ч назад") }
    return "\(h / 24) " + t("quest.dayAgo", "дн назад")
}

/// Auto-cycling social banner over the map: "🎉 Азиза нашла «Барсика» · 12 мин
/// назад". Tapping flies the map to the exact spot the animal was found.
private struct FindsTicker: View {
    let finds: [GameAPI.Find]
    let onTap: (GameAPI.Find) -> Void
    @State private var index = 0
    private let timer = Timer.publish(every: 4, on: .main, in: .common).autoconnect()

    var body: some View {
        if !finds.isEmpty {
            let f = finds[index % finds.count]
            Button { onTap(f) } label: {
                HStack(spacing: 10) {
                    ZStack {
                        Circle().fill(QuestTint.rarity(f.rarity).opacity(0.22)).frame(width: 34, height: 34)
                        if let u = f.creaturePhoto, let url = URL(string: u) {
                            AsyncImage(url: url) { $0.resizable().scaledToFill() } placeholder: { Color.clear }
                                .frame(width: 30, height: 30).clipShape(Circle())
                        } else {
                            Image(systemName: "pawprint.fill").font(.caption).foregroundStyle(QuestTint.rarity(f.rarity))
                        }
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text("\(f.hunterName) " + t("quest.found", "нашёл(а)") + " «\(f.creatureTitle)»")
                            .font(.footnote.weight(.bold)).lineLimit(1)
                        HStack(spacing: 5) {
                            Circle().fill(QuestTint.rarity(f.rarity)).frame(width: 6, height: 6)
                            Text(questAgo(f.agoSeconds) + " · " + t("quest.tapToSee", "показать место"))
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "location.fill").font(.caption).foregroundStyle(QuestTint.violet)
                }
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().stroke(.white.opacity(0.14)))
                .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 16).padding(.top, 10)
            .id(index % finds.count)
            .transition(.asymmetric(insertion: .move(edge: .top).combined(with: .opacity),
                                    removal: .opacity))
            .onReceive(timer) { _ in
                withAnimation(.spring(response: 0.45, dampingFraction: 0.85)) { index += 1 }
            }
        }
    }
}

/// Marker dropped at the exact spot a find happened — pulsing halo + the
/// hunter's name, so "где нашли" is unmistakable. Tap to dismiss.
private struct FoundSpotMarker: View {
    let find: GameAPI.Find
    let onDismiss: () -> Void
    @State private var pulse = false

    var body: some View {
        Button(action: onDismiss) {
            VStack(spacing: 4) {
                ZStack {
                    Circle().stroke(QuestTint.rarity(find.rarity), lineWidth: 2)
                        .frame(width: 46, height: 46)
                        .scaleEffect(pulse ? 1.5 : 1).opacity(pulse ? 0 : 0.7)
                        .animation(.easeOut(duration: 1.3).repeatForever(autoreverses: false), value: pulse)
                    Circle().fill(.white).frame(width: 40, height: 40)
                        .overlay(Circle().stroke(QuestTint.rarity(find.rarity), lineWidth: 2.5))
                        .shadow(radius: 4)
                    Image(systemName: "checkmark.circle.fill")
                        .font(.title3).foregroundStyle(.green)
                }
                Text("\(find.hunterName) · " + questAgo(find.agoSeconds))
                    .font(.caption2.weight(.bold)).foregroundStyle(.white)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Color.black.opacity(0.75), in: Capsule())
            }
        }
        .buttonStyle(.plain)
        .onAppear { pulse = true }
    }
}

/// Alert-style pin at the spot a REAL pet was last seen — red pulsing ring,
/// the pet's photo and a «ПРОПАЛ» ribbon. Finding these actually helps someone.
private struct LostPetPin: View {
    let pet: GameAPI.LostPet
    let tap: () -> Void
    @State private var pulse = false

    private var photo: String? { pet.photoUrl ?? pet.animal.primaryImageUrl }

    var body: some View {
        Button(action: tap) {
            VStack(spacing: 2) {
                ZStack {
                    Circle().stroke(Color.red, lineWidth: 2)
                        .frame(width: 52, height: 52)
                        .scaleEffect(pulse ? 1.45 : 1).opacity(pulse ? 0 : 0.8)
                        .animation(.easeOut(duration: 1.4).repeatForever(autoreverses: false), value: pulse)
                    Circle().fill(.white).frame(width: 48, height: 48)
                        .overlay(Circle().stroke(Color.red, lineWidth: 3))
                        .shadow(color: .red.opacity(0.4), radius: 6)
                    if let u = photo, let url = URL(string: u) {
                        AsyncImage(url: url) { $0.resizable().scaledToFill() } placeholder: { Color(.secondarySystemFill) }
                            .frame(width: 40, height: 40).clipShape(Circle())
                    } else {
                        Image(systemName: "pawprint.fill").foregroundStyle(.red)
                    }
                }
                Text(t("quest.lostRibbon", "ПРОПАЛ"))
                    .font(.system(size: 9, weight: .black)).tracking(0.5)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background(Color.red, in: Capsule())
            }
        }
        .buttonStyle(.plain)
        .onAppear { pulse = true }
    }
}

/// Details for a lost pet on the map: where it was last seen, reward, contact.
private struct LostPetSheet: View {
    let pet: GameAPI.LostPet
    var onRoute: (GameAPI.LostPet) -> Void = { _ in }
    @Environment(\.dismiss) private var dismiss

    private var photo: String? { pet.photoUrl ?? pet.animal.primaryImageUrl }

    var body: some View {
        VStack(spacing: 14) {
            if let u = photo, let url = URL(string: u) {
                AsyncImage(url: url) { $0.resizable().scaledToFill() } placeholder: { Color(.secondarySystemFill) }
                    .frame(height: 190).frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 18))
            }
            HStack(spacing: 8) {
                Text(pet.animal.title).font(.title3.bold()).lineLimit(1)
                Text(t("quest.lostRibbon", "ПРОПАЛ"))
                    .font(.caption2.weight(.black)).foregroundStyle(.white)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Color.red, in: Capsule())
            }
            if let label = pet.lastSeenLabel, !label.isEmpty {
                Label(label, systemImage: "mappin.and.ellipse")
                    .font(.subheadline).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            if let notes = pet.notes, !notes.isEmpty {
                Text(notes).font(.footnote).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center).lineLimit(3)
            }
            if let reward = pet.rewardSum, reward > 0 {
                Label("\(reward) " + t("common.currencySum", "сум") + " " + t("quest.rewardFor", "за находку"),
                      systemImage: "gift.fill")
                    .font(.subheadline.weight(.bold)).foregroundStyle(.orange)
            }
            if let contact = pet.contact, !contact.isEmpty {
                Button {
                    UIPasteboard.general.string = contact
                } label: {
                    HStack {
                        Label(contact, systemImage: "person.crop.circle.badge.exclamationmark")
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                        Image(systemName: "doc.on.doc").font(.caption)
                    }
                    .padding(.horizontal, 14).padding(.vertical, 11)
                    .background(Color(.secondarySystemGroupedBackground),
                                in: RoundedRectangle(cornerRadius: 14))
                }
                .buttonStyle(.plain)
            }
            if pet.coord != nil {
                Button {
                    onRoute(pet)
                } label: {
                    Label(t("quest.routeFollow", "Проложить маршрут — иду искать"), systemImage: "figure.walk")
                        .font(.headline).foregroundStyle(.white)
                        .frame(maxWidth: .infinity).padding(.vertical, 13)
                        .background(Color.red.gradient, in: RoundedRectangle(cornerRadius: 16))
                }
                .buttonStyle(.plain)
            }
            Text(t("quest.lostHint", "Дойдите до места по маршруту — если найдёте питомца, нажмите «Я нашёл его», и владелец сразу получит сообщение."))
                .font(.caption2).foregroundStyle(.tertiary).multilineTextAlignment(.center)
        }
        .padding(20)
        .presentationDetents([.medium, .large])
    }
}

/// The entry guide: how to report a lost pet, and what to do with a street
/// animal you found — short numbered steps people actually follow.
struct QuestGuideSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    guideCard(
                        icon: "exclamationmark.triangle.fill", tint: .red,
                        title: t("quest.guide1Title", "Пропал ваш питомец?"),
                        steps: [
                            t("quest.guide1s1", "Создайте карточку питомца, если её ещё нет: Главная → «+ Объявление»."),
                            t("quest.guide1s2", "Откройте карточку питомца → «Питомец пропал»."),
                            t("quest.guide1s3", "Отметьте на карте место, где его видели в последний раз — точность помогает искать."),
                            t("quest.guide1s4", "Добавьте фото, приметы, контакт и вознаграждение (по желанию)."),
                            t("quest.guide1s5", "Готово: объявление попадёт в «Потеряшки», а место появится на карте ZooQuest — его увидят игроки рядом."),
                        ])
                    guideCard(
                        icon: "pawprint.circle.fill", tint: .green,
                        title: t("quest.guide2Title", "Нашли животное на улице?"),
                        steps: [
                            t("quest.guide2s1", "Проверьте карту: красные метки «ПРОПАЛ» — питомцы, которых ищут хозяева. Похож? Свяжитесь с владельцем из карточки."),
                            t("quest.guide2s2", "Если это просто уличный житель — нажмите «+» на карте и отметьте место, где вы его видели."),
                            t("quest.guide2s3", "Добавьте фото и короткое описание — другие игроки придут его искать и получат очки."),
                            t("quest.guide2s4", "Хотите пристроить животное? Создайте объявление: Главная → «+ Объявление»."),
                        ])
                }
                .padding(18)
            }
            .navigationTitle(t("quest.guideNavTitle", "Как это работает"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(t("common.done", "Понятно")) { dismiss() }
                }
            }
        }
        .presentationDetents([.large])
    }

    private func guideCard(icon: String, tint: Color, title: String, steps: [String]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: icon).font(.title2).foregroundStyle(tint)
                Text(title).font(.headline)
            }
            ForEach(Array(steps.enumerated()), id: \.offset) { i, step in
                HStack(alignment: .top, spacing: 10) {
                    Text("\(i + 1)")
                        .font(.caption.weight(.black)).foregroundStyle(.white)
                        .frame(width: 22, height: 22)
                        .background(tint.gradient, in: Circle())
                    Text(step).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.07), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

/// The full finds feed — who found what, with a jump-to-map action per row.
private struct FindsSheet: View {
    let finds: [GameAPI.Find]
    let onShow: (GameAPI.Find) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(finds) { f in
                Button { onShow(f) } label: {
                    HStack(spacing: 12) {
                        ZStack {
                            Circle().stroke(QuestTint.rarity(f.rarity), lineWidth: 2).frame(width: 48, height: 48)
                            if let u = f.creaturePhoto, let url = URL(string: u) {
                                AsyncImage(url: url) { $0.resizable().scaledToFill() } placeholder: { Color(.secondarySystemFill) }
                                    .frame(width: 42, height: 42).clipShape(Circle())
                            } else {
                                Image(systemName: "pawprint.fill").foregroundStyle(QuestTint.rarity(f.rarity))
                            }
                        }
                        VStack(alignment: .leading, spacing: 3) {
                            Text("\(f.hunterName) " + t("quest.found", "нашёл(а)") + " «\(f.creatureTitle)»")
                                .font(.subheadline.weight(.semibold)).lineLimit(2)
                            HStack(spacing: 6) {
                                Text(QuestTint.rarityLabel(f.rarity)).font(.caption2.bold())
                                    .padding(.horizontal, 7).padding(.vertical, 2)
                                    .background(QuestTint.rarity(f.rarity).opacity(0.18), in: Capsule())
                                Text("+\(f.points) ★").font(.caption2.bold()).foregroundStyle(.orange)
                                Text(questAgo(f.agoSeconds)).font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        Image(systemName: "location.circle.fill")
                            .font(.title2).foregroundStyle(QuestTint.violet)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .listStyle(.plain)
            .navigationTitle(t("quest.finds", "Находки"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(t("common.done", "Готово")) { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

private struct CreaturePin: View {
    let creature: GameAPI.Creature
    let tap: () -> Void
    @State private var bob = false

    var body: some View {
        Button(action: tap) {
            VStack(spacing: 0) {
                ZStack {
                    Circle().fill(.white).frame(width: 50, height: 50)
                        .overlay(Circle().stroke(QuestTint.rarity(creature.rarity), lineWidth: 3))
                        .shadow(color: creature.inRange ? .green.opacity(0.65) : .black.opacity(0.25),
                                radius: creature.inRange ? 9 : 3)
                    photo
                }
                Triangle().fill(QuestTint.rarity(creature.rarity)).frame(width: 12, height: 8)
            }
            .scaleEffect(bob ? 1.05 : 0.97)
        }
        .buttonStyle(.plain)
        .onAppear { withAnimation(.easeInOut(duration: 1.2).repeatForever(autoreverses: true)) { bob = true } }
    }

    private var photo: some View {
        Group {
            if let u = creature.photoUrl, let url = URL(string: u) {
                AsyncImage(url: url) { $0.resizable().scaledToFill() } placeholder: { Color(.secondarySystemFill) }
            } else {
                Image(systemName: "pawprint.fill").foregroundStyle(QuestTint.rarity(creature.rarity))
            }
        }
        .frame(width: 42, height: 42).clipShape(Circle())
    }
}

private struct Triangle: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.midX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
        p.closeSubpath()
        return p
    }
}

private struct NearbyCard: View {
    let creature: GameAPI.Creature
    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                Circle().stroke(QuestTint.rarity(creature.rarity), lineWidth: 2).frame(width: 46, height: 46)
                if let u = creature.photoUrl, let url = URL(string: u) {
                    AsyncImage(url: url) { $0.resizable().scaledToFill() } placeholder: { Color(.secondarySystemFill) }
                        .frame(width: 40, height: 40).clipShape(Circle())
                } else {
                    Image(systemName: "pawprint.fill").foregroundStyle(QuestTint.rarity(creature.rarity))
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(creature.title).font(.subheadline.bold()).lineLimit(1)
                if let d = creature.distanceM {
                    Label(distanceText(d), systemImage: creature.inRange ? "checkmark.circle.fill" : "location.fill")
                        .font(.caption).foregroundStyle(creature.inRange ? .green : .secondary)
                } else {
                    Text(QuestTint.rarityLabel(creature.rarity)).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .padding(10).frame(width: 200, alignment: .leading)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14)
            .stroke(creature.inRange ? Color.green.opacity(0.55) : .clear, lineWidth: 1.5))
    }
    private func distanceText(_ m: Int) -> String {
        m < 1000 ? "\(m) " + t("quest.m", "м") : String(format: "%.1f " + t("quest.km", "км"), Double(m) / 1000)
    }
}

private struct CaptureSheet: View {
    let creature: GameAPI.Creature
    @ObservedObject var vm: ZooQuestVM
    let coord: CLLocationCoordinate2D?
    var onRoute: (GameAPI.Creature) -> Void = { _ in }
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 16) {
            if let u = creature.photoUrl, let url = URL(string: u) {
                AsyncImage(url: url) { $0.resizable().scaledToFill() } placeholder: { Color(.secondarySystemFill) }
                    .frame(height: 200).frame(maxWidth: .infinity).clipShape(RoundedRectangle(cornerRadius: 18))
            }
            Text(creature.title).font(.title2.bold())
            HStack(spacing: 10) {
                Text(QuestTint.rarityLabel(creature.rarity)).font(.caption.bold())
                    .padding(.horizontal, 10).padding(.vertical, 4)
                    .background(QuestTint.rarity(creature.rarity).opacity(0.2), in: Capsule())
                Text("+\(creature.points) ★").font(.caption.bold())
                if let d = creature.distanceM { Text("· \(d) " + t("quest.m", "м")).font(.caption).foregroundStyle(.secondary) }
            }
            Button {
                onRoute(creature)
            } label: {
                Label(t("quest.route", "Проложить маршрут"), systemImage: "figure.walk")
                    .font(.subheadline.bold()).foregroundStyle(QuestTint.violet)
                    .frame(maxWidth: .infinity).padding(.vertical, 10)
                    .background(QuestTint.violet.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
            }
            Button {
                guard let c = coord else { return }
                Task { if await vm.capture(creature, at: c) { dismiss() } }
            } label: {
                Text(creature.inRange ? t("quest.catch", "Поймать") : t("quest.getCloser", "Подойдите ближе"))
                    .font(.headline).foregroundStyle(.white).frame(maxWidth: .infinity).padding()
                    .background(creature.inRange ? AnyShapeStyle(QuestTint.grad) : AnyShapeStyle(Color.secondary.opacity(0.4)), in: RoundedRectangle(cornerRadius: 16))
            }
            .disabled(!creature.inRange || vm.busy || coord == nil)
        }
        .padding(20)
        .presentationDetents([.medium])
    }
}

private struct PlaceSheet: View {
    @ObservedObject var vm: ZooQuestVM
    let coord: CLLocationCoordinate2D?
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var rarity = "common"
    @State private var item: PhotosPickerItem?
    @State private var image: UIImage?
    @State private var camera: MapCameraPosition = .region(
        MKCoordinateRegion(center: .init(latitude: 41.3111, longitude: 69.2797),
                           span: MKCoordinateSpan(latitudeDelta: 0.04, longitudeDelta: 0.04)))
    @State private var pin = CLLocationCoordinate2D(latitude: 41.3111, longitude: 69.2797)

    private var canSave: Bool { image != nil && !title.trimmingCharacters(in: .whitespaces).isEmpty && !vm.busy }

    var body: some View {
        NavigationStack {
            Form {
                Section(t("quest.photo", "Фото животного")) {
                    PhotosPicker(selection: $item, matching: .images) {
                        if let image {
                            Image(uiImage: image).resizable().scaledToFill()
                                .frame(height: 160).frame(maxWidth: .infinity).clipShape(RoundedRectangle(cornerRadius: 12))
                        } else {
                            Label(t("quest.pickPhoto", "Выбрать фото"), systemImage: "photo.badge.plus")
                        }
                    }
                }
                Section(t("quest.title", "Что за животное")) {
                    TextField(t("quest.titlePlaceholder", "Напр. рыжий кот у подъезда"), text: $title)
                }
                Section(t("quest.rarity", "Редкость")) {
                    Picker("", selection: $rarity) {
                        Text(t("quest.common", "Обычный")).tag("common")
                        Text(t("quest.rare", "Редкий")).tag("rare")
                        Text(t("quest.epic", "Эпический")).tag("epic")
                    }.pickerStyle(.segmented)
                }
                Section(t("quest.where", "Где вы его видели?")) {
                    ZStack {
                        Map(position: $camera)
                            .frame(height: 220)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .onMapCameraChange { ctx in pin = ctx.region.center }
                        Image(systemName: "mappin.and.ellipse")
                            .font(.title).foregroundStyle(QuestTint.coral)
                            .shadow(radius: 2).allowsHitTesting(false)
                    }
                    .listRowInsets(EdgeInsets())
                    Text(t("quest.whereHint", "Двигайте карту, чтобы метка встала на место, где вы видели животное — другие придут сюда его найти.")).font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle(t("quest.hide", "Отметить животное"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button(t("common.cancel", "Отмена")) { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(t("quest.hideHere", "Отметить")) {
                        guard let img = image, let data = img.jpegData(compressionQuality: 0.8) else { return }
                        let where0 = pin
                        Task {
                            if await vm.place(title: title, photo: data, at: where0, rarity: rarity) {
                                await vm.refreshNearby(where0); dismiss()
                            }
                        }
                    }.disabled(!canSave)
                }
            }
            .onChange(of: item) { _, newItem in
                guard let newItem else { return }
                Task { if let d = try? await newItem.loadTransferable(type: Data.self), let ui = UIImage(data: d) { image = ui } }
            }
            .onAppear {
                if let c = coord {
                    pin = c
                    camera = .region(MKCoordinateRegion(center: c, span: MKCoordinateSpan(latitudeDelta: 0.01, longitudeDelta: 0.01)))
                }
            }
        }
    }
}

// MARK: - Collection tab

private struct QuestCollectionTab: View {
    @ObservedObject var vm: ZooQuestVM
    private let cols = [GridItem(.adaptive(minimum: 104), spacing: 12)]

    var body: some View {
        ScrollView {
            if let col = vm.collection, !col.items.isEmpty {
                LazyVGrid(columns: cols, spacing: 12) {
                    ForEach(col.items) { c in
                        VStack(spacing: 6) {
                            if let u = c.photoUrl, let url = URL(string: u) {
                                AsyncImage(url: url) { $0.resizable().scaledToFill() } placeholder: { Color(.secondarySystemFill) }
                                    .frame(width: 100, height: 100).clipShape(RoundedRectangle(cornerRadius: 14))
                                    .overlay(alignment: .topTrailing) {
                                        Circle().fill(QuestTint.rarity(c.rarity)).frame(width: 12, height: 12).padding(6)
                                    }
                            }
                            Text(c.title).font(.caption).lineLimit(1)
                        }
                    }
                }
                .padding(.horizontal, 16).padding(.top, 60).padding(.bottom, 100)
            } else {
                ContentUnavailableView(t("quest.emptyTitle", "Пока пусто"),
                                       systemImage: "pawprint",
                                       description: Text(t("quest.emptyBody", "Найдите питомцев на карте и поймайте их!")))
                    .padding(.top, 120)
            }
        }
    }
}

// MARK: - Leaderboard tab

private struct QuestBoardTab: View {
    @ObservedObject var vm: ZooQuestVM

    private func medal(_ rank: Int) -> some View {
        Group {
            switch rank {
            case 1: Image(systemName: "medal.fill").foregroundStyle(Color(red: 1.0, green: 0.78, blue: 0.16))
            case 2: Image(systemName: "medal.fill").foregroundStyle(Color(white: 0.72))
            case 3: Image(systemName: "medal.fill").foregroundStyle(Color(red: 0.80, green: 0.52, blue: 0.28))
            default: Text("\(rank)").font(.subheadline.bold()).foregroundStyle(.secondary)
            }
        }
        .font(.title3)
        .frame(width: 34)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                ForEach(vm.leaderboard) { r in
                    HStack(spacing: 12) {
                        medal(r.rank)
                        Circle()
                            .fill(QuestTint.grad.opacity(r.rank <= 3 ? 1 : 0.35))
                            .frame(width: 36, height: 36)
                            .overlay(Text(String(r.name.prefix(1)).uppercased())
                                .font(.subheadline.bold()).foregroundStyle(.white))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(r.name).font(.subheadline).fontWeight(r.isMe ? .heavy : .semibold).lineLimit(1)
                            Text("\(r.catches) " + t("quest.catches", "находок"))
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text("\(r.points) ★").font(.subheadline.bold())
                            .foregroundStyle(r.rank <= 3 ? .orange : .primary)
                    }
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(r.isMe ? QuestTint.violet.opacity(0.14) : Color(.secondarySystemGroupedBackground),
                                in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(r.isMe ? QuestTint.violet.opacity(0.5) : .clear, lineWidth: 1))
                }
            }
            .padding(.horizontal, 16).padding(.top, 60).padding(.bottom, 100)
        }
    }
}
