import SwiftUI
import MapKit
import CoreLocation
import UIKit

// ════════════════════════════════════════════════════════════════════
// ZooQuest browse map — the same custom OSM (CARTO) canvas as the
// navigator, but for exploring: creature pins + catch-radius rings, lost-pet
// pins, the highlighted find spot, and the player dot. No Apple base map.
// SwiftUI pins are reused inside annotation views; taps come back via the
// delegate. Camera focus is driven by a token so repeated focuses re-fire.
// ════════════════════════════════════════════════════════════════════

struct QuestFocus: Equatable {
    let lat: Double, lon: Double, user: Bool
    static func at(_ c: CLLocationCoordinate2D) -> QuestFocus { .init(lat: c.latitude, lon: c.longitude, user: false) }
    static let me = QuestFocus(lat: 0, lon: 0, user: true)
}

struct ZoojoyBrowseMapView: UIViewRepresentable {
    var creatures: [GameAPI.Creature]
    var lostPets: [GameAPI.LostPet]
    var focusedFind: GameAPI.Find?
    var user: CLLocationCoordinate2D?
    var huntLine: [CLLocationCoordinate2D]
    var focus: QuestFocus?
    var focusToken: Int
    var onSelectCreature: (GameAPI.Creature) -> Void
    var onSelectLost: (GameAPI.LostPet) -> Void
    var onSelectFind: (GameAPI.Find) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView()
        map.delegate = context.coordinator
        map.showsUserLocation = false
        map.showsCompass = false
        map.showsScale = false
        map.pointOfInterestFilter = .excludingAll
        let tiles = MKTileOverlay(urlTemplate: "https://basemaps.cartocdn.com/rastertiles/voyager/{z}/{x}/{y}@2x.png")
        tiles.canReplaceMapContent = true
        tiles.tileSize = CGSize(width: 512, height: 512)
        map.addOverlay(tiles, level: .aboveLabels)
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.sync(map)
    }

    // MARK: Annotations

    final class CreatureAnno: NSObject, MKAnnotation {
        let creature: GameAPI.Creature
        var coordinate: CLLocationCoordinate2D { creature.coord }
        init(_ c: GameAPI.Creature) { creature = c }
    }
    final class LostAnno: NSObject, MKAnnotation {
        let pet: GameAPI.LostPet; let coordinate: CLLocationCoordinate2D
        init?(_ p: GameAPI.LostPet) { guard let c = p.coord else { return nil }; pet = p; coordinate = c }
    }
    final class FindAnno: NSObject, MKAnnotation {
        let find: GameAPI.Find; let coordinate: CLLocationCoordinate2D
        init(_ f: GameAPI.Find) { find = f; coordinate = .init(latitude: f.lat, longitude: f.lon) }
    }
    final class UserAnno: NSObject, MKAnnotation { dynamic var coordinate = CLLocationCoordinate2D() }

    final class Coordinator: NSObject, MKMapViewDelegate {
        var parent: ZoojoyBrowseMapView
        private var creatureKey = "", lostKey = "", findKey = ""
        private var lastFocusToken = -1
        private var centeredOnUser = false
        private var circleColors: [ObjectIdentifier: UIColor] = [:]
        private let userAnno = UserAnno()
        private var addedUser = false
        private var huntLinePoly: MKPolyline?

        init(_ p: ZoojoyBrowseMapView) { parent = p }

        func sync(_ map: MKMapView) {
            rebuildCreatures(map)
            rebuildLost(map)
            rebuildFind(map)
            rebuildHuntLine(map)

            // player dot
            if let u = parent.user {
                userAnno.coordinate = u
                if !addedUser { map.addAnnotation(userAnno); addedUser = true }
                if !centeredOnUser {
                    centeredOnUser = true
                    map.setRegion(MKCoordinateRegion(center: u,
                        span: MKCoordinateSpan(latitudeDelta: 0.012, longitudeDelta: 0.012)), animated: false)
                }
            }

            // camera focus (token-gated so repeated focuses re-fire)
            if parent.focusToken != lastFocusToken {
                lastFocusToken = parent.focusToken
                if let f = parent.focus {
                    let center = f.user ? (parent.user ?? map.centerCoordinate)
                                        : CLLocationCoordinate2D(latitude: f.lat, longitude: f.lon)
                    map.setRegion(MKCoordinateRegion(center: center,
                        span: MKCoordinateSpan(latitudeDelta: 0.006, longitudeDelta: 0.006)), animated: true)
                }
            }
        }

        // ---- diffed rebuilds ----
        private func rebuildCreatures(_ map: MKMapView) {
            let key = parent.creatures.map { "\($0.id):\($0.inRange)" }.joined(separator: ",")
            guard key != creatureKey else { return }
            creatureKey = key
            map.removeAnnotations(map.annotations.compactMap { $0 as? CreatureAnno })
            let circles = map.overlays.compactMap { $0 as? MKCircle }
            map.removeOverlays(circles); circleColors.removeAll(keepingCapacity: true)
            for c in parent.creatures {
                map.addAnnotation(CreatureAnno(c))
                let circle = MKCircle(center: c.coord, radius: CLLocationDistance(c.catchRadiusM))
                circleColors[ObjectIdentifier(circle)] = UIColor(QuestTint.rarity(c.rarity))
                map.addOverlay(circle, level: .aboveLabels)
            }
        }
        private func rebuildLost(_ map: MKMapView) {
            let key = parent.lostPets.map { "\($0.id)" }.joined(separator: ",")
            guard key != lostKey else { return }
            lostKey = key
            map.removeAnnotations(map.annotations.compactMap { $0 as? LostAnno })
            for p in parent.lostPets { if let a = LostAnno(p) { map.addAnnotation(a) } }
        }
        private func rebuildFind(_ map: MKMapView) {
            let key = parent.focusedFind.map { "\($0.id)" } ?? ""
            guard key != findKey else { return }
            findKey = key
            map.removeAnnotations(map.annotations.compactMap { $0 as? FindAnno })
            if let f = parent.focusedFind { map.addAnnotation(FindAnno(f)) }
        }
        private func rebuildHuntLine(_ map: MKMapView) {
            if let old = huntLinePoly { map.removeOverlay(old); huntLinePoly = nil }
            guard parent.huntLine.count > 1 else { return }
            let poly = MKPolyline(coordinates: parent.huntLine, count: parent.huntLine.count)
            huntLinePoly = poly
            map.addOverlay(poly, level: .aboveLabels)
        }

        // ---- renderers ----
        func mapView(_ map: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            if let tile = overlay as? MKTileOverlay { return MKTileOverlayRenderer(tileOverlay: tile) }
            if let circle = overlay as? MKCircle {
                let r = MKCircleRenderer(circle: circle)
                let color = circleColors[ObjectIdentifier(circle)] ?? UIColor(QuestTint.violet)
                r.fillColor = color.withAlphaComponent(0.10)
                r.strokeColor = color.withAlphaComponent(0.35); r.lineWidth = 1
                return r
            }
            if let poly = overlay as? MKPolyline {
                let r = MKPolylineRenderer(polyline: poly)
                r.strokeColor = UIColor(QuestTint.violet).withAlphaComponent(0.75)
                r.lineWidth = 3; r.lineDashPattern = [7, 6]; r.lineCap = .round
                return r
            }
            return MKOverlayRenderer(overlay: overlay)
        }

        // ---- annotation views (reuse the SwiftUI pins) ----
        func mapView(_ map: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            if let c = annotation as? CreatureAnno {
                return HostAnno.make(map, annotation, CreaturePin(creature: c.creature, tap: {}))
            }
            if let l = annotation as? LostAnno {
                return HostAnno.make(map, annotation, LostPetPin(pet: l.pet, tap: {}))
            }
            if let f = annotation as? FindAnno {
                return HostAnno.make(map, annotation, FoundSpotMarker(find: f.find, onDismiss: {}))
            }
            if annotation === userAnno {
                let id = "user"
                let v = map.dequeueReusableAnnotationView(withIdentifier: id)
                    ?? MKAnnotationView(annotation: annotation, reuseIdentifier: id)
                v.image = Self.userDot; v.annotation = annotation
                return v
            }
            return nil
        }

        func mapView(_ map: MKMapView, didSelect view: MKAnnotationView) {
            defer { if let a = view.annotation { map.deselectAnnotation(a, animated: false) } }
            switch view.annotation {
            case let c as CreatureAnno: parent.onSelectCreature(c.creature)
            case let l as LostAnno:     parent.onSelectLost(l.pet)
            case let f as FindAnno:     parent.onSelectFind(f.find)
            default: break
            }
        }

        static let userDot: UIImage = UIGraphicsImageRenderer(size: CGSize(width: 22, height: 22)).image { ctx in
            let c = ctx.cgContext
            c.setFillColor(UIColor.white.cgColor); c.fillEllipse(in: CGRect(x: 1, y: 1, width: 20, height: 20))
            c.setFillColor(UIColor(red: 0.49, green: 0.36, blue: 0.99, alpha: 1).cgColor)
            c.fillEllipse(in: CGRect(x: 4, y: 4, width: 14, height: 14))
        }
    }
}

/// MKAnnotationView that hosts a SwiftUI pin (retains the hosting controller,
/// sizes to fit, and anchors the bottom tip on the coordinate).
final class HostAnno: MKAnnotationView {
    private var host: UIHostingController<AnyView>?

    static func make<Content: View>(_ map: MKMapView, _ annotation: MKAnnotation, _ content: Content) -> HostAnno {
        let id = String(describing: Content.self)
        let v = (map.dequeueReusableAnnotationView(withIdentifier: id) as? HostAnno)
            ?? HostAnno(annotation: annotation, reuseIdentifier: id)
        v.annotation = annotation
        v.embed(AnyView(content))
        return v
    }

    private func embed(_ content: AnyView) {
        if let host {
            host.rootView = content
        } else {
            let h = UIHostingController(rootView: content)
            h.view.backgroundColor = .clear
            addSubview(h.view)
            host = h
        }
        guard let h = host else { return }
        let size = h.sizeThatFits(in: CGSize(width: 220, height: 220))
        h.view.frame = CGRect(origin: .zero, size: size)
        frame = CGRect(origin: .zero, size: size)
        centerOffset = CGPoint(x: 0, y: -size.height / 2)   // coordinate at the pin's bottom tip
    }
}
