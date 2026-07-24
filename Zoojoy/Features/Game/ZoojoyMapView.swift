import SwiftUI
import MapKit
import CoreLocation
import UIKit

// ════════════════════════════════════════════════════════════════════
// Zoojoy's own map — NO Apple base map. An MKTileOverlay with
// `canReplaceMapContent = true` paints OpenStreetMap-based CARTO tiles
// over Apple's, and every route / puck / pin is drawn by us. Routing is
// OSM pedestrian (Valhalla), so the "easiest roads" come from OSM, not
// Apple. MKMapView is only the canvas + gesture host.
// ════════════════════════════════════════════════════════════════════

// MARK: - OSM pedestrian routing (Valhalla)

enum OSMRouter {
    struct Route {
        let coords: [CLLocationCoordinate2D]
        let steps: [NavLeg]
        let distanceM: Int
    }
    struct NavLeg { let text: String; let icon: String; let end: CLLocationCoordinate2D }

    /// Route hosts, tried in order: our self-hosted Valhalla on prod first,
    /// then the public FOSSGIS server as a fallback. Caller falls back to a
    /// straight line if both fail.
    private static let hosts = [
        "https://upload.zoojoy.uz/osm/route",
        "https://valhalla1.openstreetmap.de/route",
    ]

    /// Walking route over OSM roads (Valhalla pedestrian). Tries each host in
    /// turn; returns nil only if every host fails.
    static func walk(from: CLLocationCoordinate2D, to: CLLocationCoordinate2D) async -> Route? {
        for host in hosts {
            if let r = await request(host, from: from, to: to) { return r }
        }
        return nil
    }

    private static func request(_ host: String, from: CLLocationCoordinate2D, to: CLLocationCoordinate2D) async -> Route? {
        guard let url = URL(string: host) else { return nil }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.timeoutInterval = 12
        let body: [String: Any] = [
            "locations": [["lat": from.latitude, "lon": from.longitude],
                          ["lat": to.latitude, "lon": to.longitude]],
            "costing": "pedestrian",
            "directions_options": ["units": "kilometers", "language": "ru-RU"],
        ]
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let trip = json["trip"] as? [String: Any],
              let legs = trip["legs"] as? [[String: Any]], let leg = legs.first,
              let shape = leg["shape"] as? String
        else { return nil }

        let coords = decodePolyline6(shape)
        guard coords.count > 1 else { return nil }
        let summary = trip["summary"] as? [String: Any]
        let km = (summary?["length"] as? Double) ?? 0
        var steps: [NavLeg] = []
        for m in (leg["maneuvers"] as? [[String: Any]] ?? []) {
            let instr = (m["instruction"] as? String) ?? ""
            guard !instr.isEmpty else { continue }
            let type = (m["type"] as? Int) ?? 0
            let idx = min(max(0, (m["end_shape_index"] as? Int) ?? 0), coords.count - 1)
            steps.append(NavLeg(text: instr, icon: valhallaIcon(type), end: coords[idx]))
        }
        return Route(coords: coords, steps: steps, distanceM: Int(km * 1000))
    }

    /// Valhalla maneuver type → SF Symbol (accurate turn glyphs, no text parsing).
    private static func valhallaIcon(_ type: Int) -> String {
        switch type {
        case 1, 2, 3:        return "location.north.fill"       // start
        case 4, 5, 6:        return "mappin.and.ellipse"        // destination
        case 9:              return "arrow.up.right"            // slight right
        case 10, 11:         return "arrow.turn.up.right"       // right / sharp right
        case 12:             return "arrow.uturn.right"
        case 13:             return "arrow.uturn.left"
        case 14, 15:         return "arrow.turn.up.left"        // sharp left / left
        case 16:             return "arrow.up.left"             // slight left
        case 26, 27:         return "arrow.trianglehead.clockwise" // roundabout
        default:             return "arrow.up"                  // continue / straight
        }
    }
}

/// Google/Valhalla encoded polyline, precision 1e6.
func decodePolyline6(_ str: String) -> [CLLocationCoordinate2D] {
    var out: [CLLocationCoordinate2D] = []
    let chars = Array(str.utf8)
    var i = 0, lat = 0, lon = 0
    func next() -> Int {
        var b = 0, shift = 0, result = 0
        repeat {
            guard i < chars.count else { break }
            b = Int(chars[i]) - 63; i += 1
            result |= (b & 0x1f) << shift; shift += 5
        } while b >= 0x20
        return (result & 1) != 0 ? ~(result >> 1) : (result >> 1)
    }
    while i < chars.count {
        lat += next(); lon += next()
        out.append(.init(latitude: Double(lat) / 1e6, longitude: Double(lon) / 1e6))
    }
    return out
}

// MARK: - The custom map view

struct ZoojoyMapView: UIViewRepresentable {
    var user: CLLocationCoordinate2D?
    var heading: CLLocationDirection
    var route: [CLLocationCoordinate2D]
    var routeVersion: Int
    var destination: CLLocationCoordinate2D
    var destinationTint: Color
    var following: Bool
    var pitch: CGFloat = 58
    var onUserPan: () -> Void = {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView()
        map.delegate = context.coordinator
        map.showsUserLocation = false
        map.showsCompass = false
        map.showsScale = false
        map.pointOfInterestFilter = .excludingAll
        map.isPitchEnabled = true
        map.isRotateEnabled = true

        // Custom OSM tiles REPLACE Apple's base map entirely.
        let tiles = MKTileOverlay(urlTemplate: "https://basemaps.cartocdn.com/rastertiles/voyager/{z}/{x}/{y}@2x.png")
        tiles.canReplaceMapContent = true
        tiles.tileSize = CGSize(width: 512, height: 512)
        map.addOverlay(tiles, level: .aboveLabels)

        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.userGesture))
        let pinch = UIPinchGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.userGesture))
        pan.delegate = context.coordinator; pinch.delegate = context.coordinator
        map.addGestureRecognizer(pan); map.addGestureRecognizer(pinch)

        map.addAnnotation(context.coordinator.destAnno)
        map.addAnnotation(context.coordinator.userAnno)
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.sync(map)
    }

    final class Coordinator: NSObject, MKMapViewDelegate, UIGestureRecognizerDelegate {
        var parent: ZoojoyMapView
        let userAnno = MKPointAnnotation()
        let destAnno = MKPointAnnotation()
        private var casing: MKPolyline?
        private var line: MKPolyline?
        private var drawnVersion = -1

        init(_ p: ZoojoyMapView) {
            parent = p
            destAnno.coordinate = p.destination
            super.init()
        }

        func sync(_ map: MKMapView) {
            destAnno.coordinate = parent.destination

            // Route overlays — only rebuild when the route actually changed.
            if parent.routeVersion != drawnVersion {
                drawnVersion = parent.routeVersion
                if let c = casing { map.removeOverlay(c) }
                if let l = line { map.removeOverlay(l) }
                if parent.route.count > 1 {
                    let c = MKPolyline(coordinates: parent.route, count: parent.route.count)
                    let l = MKPolyline(coordinates: parent.route, count: parent.route.count)
                    casing = c; line = l
                    map.addOverlay(c, level: .aboveLabels)   // white casing (below)
                    map.addOverlay(l, level: .aboveLabels)   // tint line (above)
                }
            }

            // User puck: move + rotate so the arrow shows real-world facing.
            if let u = parent.user {
                userAnno.coordinate = u
                if let v = map.view(for: userAnno) {
                    let rad = (parent.heading - map.camera.heading) * .pi / 180
                    v.transform = CGAffineTransform(rotationAngle: rad)
                }
            }

            // Follow camera (tilted, heading-up) when tracking.
            if parent.following, let u = parent.user {
                let cam = MKMapCamera(lookingAtCenter: u, fromDistance: 260,
                                      pitch: parent.pitch, heading: parent.heading)
                map.setCamera(cam, animated: true)
            }
        }

        // Renderers
        func mapView(_ map: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            if let tile = overlay as? MKTileOverlay {
                return MKTileOverlayRenderer(tileOverlay: tile)
            }
            if let poly = overlay as? MKPolyline {
                let r = MKPolylineRenderer(polyline: poly)
                r.lineCap = .round; r.lineJoin = .round
                if poly === casing {
                    r.strokeColor = UIColor.white.withAlphaComponent(0.95); r.lineWidth = 11
                } else {
                    r.strokeColor = UIColor(parent.destinationTint); r.lineWidth = 6
                }
                return r
            }
            return MKOverlayRenderer(overlay: overlay)
        }

        // Annotation views (drawn by us, no Apple pins)
        func mapView(_ map: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            if annotation === userAnno {
                let id = "puck"
                let v = map.dequeueReusableAnnotationView(withIdentifier: id)
                    ?? MKAnnotationView(annotation: annotation, reuseIdentifier: id)
                v.image = Self.puckImage
                v.centerOffset = .zero
                return v
            }
            if annotation === destAnno {
                let id = "dest"
                let v = map.dequeueReusableAnnotationView(withIdentifier: id)
                    ?? MKAnnotationView(annotation: annotation, reuseIdentifier: id)
                v.image = Self.destImage(UIColor(parent.destinationTint))
                v.centerOffset = CGPoint(x: 0, y: -18)
                return v
            }
            return nil
        }

        // User pan/pinch → drop out of follow mode.
        @objc func userGesture(_ g: UIGestureRecognizer) {
            if g.state == .began { parent.onUserPan() }
        }
        func gestureRecognizer(_ g: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith o: UIGestureRecognizer) -> Bool { true }

        // MARK: drawn marker images (no assets)

        static let puckImage: UIImage = {
            let size = CGSize(width: 40, height: 40)
            return UIGraphicsImageRenderer(size: size).image { ctx in
                let c = ctx.cgContext
                // white ring
                c.setFillColor(UIColor.white.cgColor)
                c.fillEllipse(in: CGRect(x: 2, y: 2, width: 36, height: 36))
                // violet disc
                c.setFillColor(UIColor(red: 0.49, green: 0.36, blue: 0.99, alpha: 1).cgColor)
                c.fillEllipse(in: CGRect(x: 5, y: 5, width: 30, height: 30))
                // white heading triangle
                c.setFillColor(UIColor.white.cgColor)
                c.move(to: CGPoint(x: 20, y: 9))
                c.addLine(to: CGPoint(x: 27, y: 26))
                c.addLine(to: CGPoint(x: 20, y: 22))
                c.addLine(to: CGPoint(x: 13, y: 26))
                c.closePath(); c.fillPath()
            }
        }()

        static func destImage(_ color: UIColor) -> UIImage {
            let size = CGSize(width: 44, height: 52)
            return UIGraphicsImageRenderer(size: size).image { ctx in
                let c = ctx.cgContext
                // teardrop tail
                c.setFillColor(color.cgColor)
                c.move(to: CGPoint(x: 22, y: 50))
                c.addLine(to: CGPoint(x: 10, y: 30))
                c.addLine(to: CGPoint(x: 34, y: 30))
                c.closePath(); c.fillPath()
                // head + white ring
                c.setFillColor(UIColor.white.cgColor)
                c.fillEllipse(in: CGRect(x: 4, y: 2, width: 36, height: 36))
                c.setFillColor(color.cgColor)
                c.fillEllipse(in: CGRect(x: 7, y: 5, width: 30, height: 30))
                // paw glyph
                if let paw = UIImage(systemName: "pawprint.fill")?
                    .withTintColor(.white, renderingMode: .alwaysOriginal) {
                    paw.draw(in: CGRect(x: 13, y: 11, width: 18, height: 18))
                }
            }
        }
    }
}
