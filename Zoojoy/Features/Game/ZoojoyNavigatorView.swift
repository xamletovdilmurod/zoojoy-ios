import SwiftUI
import MapKit
import CoreLocation

// ════════════════════════════════════════════════════════════════════
// Zoojoy Navigator — a full-screen, branded turn-by-turn experience (not
// a HUD on the map tab). Tilted heading-up following camera, a big
// maneuver header, a custom route, an ETA/steps nav bar, and the arrival
// finder. Routing is MKDirections (walking, easiest/fastest); everything
// the player sees is ours.
// ════════════════════════════════════════════════════════════════════

/// What the navigator guides to + what "arrive" does there.
struct NavTarget: Identifiable {
    let id: String
    let coord: CLLocationCoordinate2D
    let title: String
    let photoUrl: String?
    let tint: Color
    let catchRadiusM: Int
    let arriveLabel: String                     // "Поймать" / "Я нашёл его!"
    let onArrive: (CLLocationCoordinate2D) async -> Bool   // returns true → close the navigator
}

struct ZoojoyNavigatorView: View {
    @ObservedObject var loc: GameLocation
    let target: NavTarget
    @Environment(\.dismiss) private var dismiss

    struct Step: Equatable {
        let text: String
        let end: CLLocationCoordinate2D
        var icon: String
        static func == (a: Step, b: Step) -> Bool {
            a.text == b.text && a.end.latitude == b.end.latitude && a.end.longitude == b.end.longitude
        }
    }

    @State private var routeVersion = 0
    @State private var routePoints: [CLLocationCoordinate2D] = []
    @State private var steps: [Step] = []
    @State private var remainingM: Int?
    @State private var rerouting = false
    @State private var offRouteTicks = 0
    @State private var following = true
    @State private var showSteps = false
    @State private var busy = false

    @StateObject private var pinger = QuestHapticPinger()
    @State private var lastDist: Int?
    @State private var warmer: Bool?

    private var meDist: Int? { loc.coord.map { questDistanceM($0, target.coord) } }
    private var inRange: Bool { (meDist ?? .max) <= target.catchRadiusM }
    private var closeApproach: Bool { (meDist ?? .max) <= 140 }

    var body: some View {
        ZStack {
            mapLayer.ignoresSafeArea()

            VStack(spacing: 0) {
                maneuverHeader
                Spacer(minLength: 0)
                if closeApproach && !inRange {
                    QuestProximityRadar(relativeAngle: beacon,
                                        distanceM: meDist ?? 0,
                                        warmer: warmer, inRange: false)
                        .allowsHitTesting(false)
                        .padding(.bottom, 8)
                        .transition(.scale.combined(with: .opacity))
                }
                Spacer(minLength: 0)
                bottomBar
            }
            .padding(.horizontal, 14)
            .padding(.top, 6)

            controlsColumn
            if inRange { arrivalCTA }
        }
        .task { await buildRoute() }
        .onChange(of: loc.coord?.latitude) { _, _ in onFix() }
        .onDisappear { pinger.stop() }
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: closeApproach)
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: inRange)
        .sheet(isPresented: $showSteps) { stepsSheet }
    }

    // MARK: Map

    private var mapLayer: some View {
        ZStack(alignment: .bottomLeading) {
            ZoojoyMapView(user: loc.coord,
                          heading: loc.heading ?? 0,
                          route: routePoints,
                          routeVersion: routeVersion,
                          destination: target.coord,
                          destinationTint: target.tint,
                          following: following,
                          onUserPan: { if following { following = false } })
            Text("© OpenStreetMap  © CARTO")
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(.ultraThinMaterial, in: Capsule())
                .padding(.leading, 10).padding(.bottom, 96)
        }
    }

    // MARK: Maneuver header (top)

    private var maneuverHeader: some View {
        let step = steps.first
        let toTurn = (loc.coord != nil && step != nil) ? questDistanceM(loc.coord!, step!.end) : nil
        return HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(LinearGradient(colors: [QuestTint.violet, target.tint],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 62, height: 62)
                Image(systemName: step?.icon ?? "location.north.fill")
                    .font(.system(size: 30, weight: .black)).foregroundStyle(.white)
                    .contentTransition(.symbolEffect(.replace))
            }
            VStack(alignment: .leading, spacing: 2) {
                if let toTurn {
                    Text(questDistanceText(toTurn))
                        .font(.system(size: 26, weight: .black)).contentTransition(.numericText())
                }
                Text(step?.text ?? t("quest.navHeadingTo", "Идём к цели"))
                    .font(.subheadline.weight(.semibold)).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: 0)
            if rerouting { ProgressView().tint(.white) }
        }
        .padding(14)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(.white.opacity(0.15), lineWidth: 1))
        .shadow(color: .black.opacity(0.25), radius: 16, y: 6)
    }

    // MARK: Bottom nav bar

    private var bottomBar: some View {
        VStack(spacing: 10) {
            Capsule().fill(.white.opacity(0.4)).frame(width: 38, height: 5)
                .onTapGesture { showSteps = true }
            HStack(spacing: 0) {
                metric(big: etaMins.map { "\($0)" } ?? "—",
                       small: t("quest.navMin", "мин"), sub: arrivalClock)
                Divider().frame(height: 34).overlay(.white.opacity(0.15))
                metric(big: remainingM.map { questDistanceText($0) } ?? "—",
                       small: t("quest.navLeftShort", "осталось"), sub: nil)
                Divider().frame(height: 34).overlay(.white.opacity(0.15))
                Button { end() } label: {
                    VStack(spacing: 3) {
                        Image(systemName: "xmark.circle.fill").font(.title2)
                        Text(t("quest.navEnd", "Завершить")).font(.caption2.weight(.bold))
                    }
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .padding(.vertical, 12).padding(.horizontal, 8)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).stroke(.white.opacity(0.15), lineWidth: 1))
        .shadow(color: .black.opacity(0.25), radius: 16, y: 6)
        .padding(.bottom, 4)
    }

    private func metric(big: String, small: String, sub: String?) -> some View {
        VStack(spacing: 1) {
            Text(big).font(.title3.weight(.heavy)).contentTransition(.numericText())
            Text(small).font(.caption2).foregroundStyle(.secondary)
            if let sub { Text(sub).font(.caption2.weight(.semibold)).foregroundStyle(QuestTint.violet) }
        }
        .frame(maxWidth: .infinity)
    }

    private var etaMins: Int? { remainingM.map { max(1, $0 / 75) } }
    private var arrivalClock: String? {
        guard let m = etaMins else { return nil }
        let f = DateFormatter(); f.dateFormat = "HH:mm"
        return f.string(from: Date().addingTimeInterval(Double(m) * 60))
    }

    // MARK: Floating controls

    private var controlsColumn: some View {
        VStack {
            HStack {
                Spacer()
                Button { following.toggle() } label: {
                    Image(systemName: following ? "location.north.line.fill" : "map.fill")
                        .font(.title3.bold()).foregroundStyle(following ? QuestTint.violet : .primary)
                        .frame(width: 46, height: 46).background(.ultraThinMaterial, in: Circle())
                        .overlay(Circle().stroke(.white.opacity(0.15)))
                        .shadow(color: .black.opacity(0.2), radius: 8, y: 3)
                }
            }
            Spacer()
        }
        .padding(.horizontal, 16).padding(.top, 96)
    }

    // MARK: Arrival CTA

    private var arrivalCTA: some View {
        VStack {
            Spacer()
            Button {
                guard !busy, let me = loc.coord else { return }
                busy = true
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                Task {
                    let ok = await target.onArrive(me)
                    busy = false
                    if ok { dismiss() }
                }
            } label: {
                HStack(spacing: 10) {
                    if busy { ProgressView().tint(.white) }
                    else { Image(systemName: "checkmark.circle.fill").font(.title3) }
                    Text(target.arriveLabel).font(.headline.weight(.black))
                }
                .foregroundStyle(.white).frame(maxWidth: .infinity).padding(.vertical, 16)
                .background(Color.green.gradient, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .shadow(color: .green.opacity(0.4), radius: 14, y: 6)
            }
            .disabled(busy)
            .padding(.horizontal, 24).padding(.bottom, 120)
        }
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    // MARK: Full steps sheet

    private var stepsSheet: some View {
        NavigationStack {
            List {
                ForEach(Array(steps.enumerated()), id: \.offset) { i, s in
                    HStack(spacing: 14) {
                        Image(systemName: s.icon).font(.headline).foregroundStyle(QuestTint.violet)
                            .frame(width: 30)
                        Text(s.text).font(.subheadline)
                        Spacer()
                        if let me = loc.coord {
                            Text(questDistanceText(questDistanceM(me, s.end)))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .listRowBackground(i == 0 ? QuestTint.violet.opacity(0.08) : Color.clear)
                }
            }
            .listStyle(.plain)
            .navigationTitle(t("quest.navAllSteps", "Весь маршрут"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) {
                Button(t("common.done", "Готово")) { showSteps = false }
            } }
        }
        .presentationDetents([.medium, .large])
    }

    // MARK: Routing + live nav

    private var beacon: Double {
        guard let me = loc.coord else { return 0 }
        return questBearing(from: me, to: target.coord) - (loc.heading ?? 0)
    }

    private func buildRoute() async {
        guard let me = loc.coord else { return }
        if let r = await OSMRouter.walk(from: me, to: target.coord), r.coords.count > 1 {
            routePoints = r.coords
            remainingM = r.distanceM
            steps = r.steps.map { Step(text: $0.text, end: $0.end, icon: $0.icon) }
        } else {
            // OSM router unreachable → straight line so the beacon still guides.
            routePoints = [me, target.coord]
            remainingM = questDistanceM(me, target.coord)
            steps = []
        }
        routeVersion += 1
        offRouteTicks = 0
        following = true
    }

    private func onFix() {
        guard let me = loc.coord else { return }
        remainingM = questDistanceM(me, target.coord)
        while let s = steps.first, questDistanceM(me, s.end) < 15 { steps.removeFirst() }
        // off-route → reroute (the custom map follows via the props, no camera math here)
        if routePoints.count > 1 {
            let nearest = routePoints.map { questDistanceM(me, $0) }.min() ?? 0
            if nearest > 45 {
                offRouteTicks += 1
                if offRouteTicks >= 2, !rerouting {
                    rerouting = true
                    Task { await buildRoute(); rerouting = false }
                }
            } else { offRouteTicks = 0 }
        }
        // warmer/colder + finder haptics
        let d = questDistanceM(me, target.coord)
        if let prev = lastDist, abs(prev - d) >= 2 {
            withAnimation(.easeInOut(duration: 0.3)) { warmer = d < prev }
        }
        lastDist = d
        pinger.update(distanceM: d, active: !inRange)
    }

    private func end() { pinger.stop(); dismiss() }
}
