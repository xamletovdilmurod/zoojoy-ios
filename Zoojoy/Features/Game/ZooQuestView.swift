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

// MARK: - Location

final class GameLocation: NSObject, ObservableObject, CLLocationManagerDelegate {
    private let mgr = CLLocationManager()
    @Published var coord: CLLocationCoordinate2D?
    @Published var denied = false

    override init() {
        super.init()
        mgr.delegate = self
        mgr.desiredAccuracy = kCLLocationAccuracyBest
    }
    func start() { mgr.requestWhenInUseAuthorization(); mgr.startUpdatingLocation() }
    func stop() { mgr.stopUpdatingLocation() }

    func locationManager(_ m: CLLocationManager, didUpdateLocations locs: [CLLocation]) {
        guard let l = locs.last else { return }
        Task { @MainActor in self.coord = l.coordinate }
    }
    func locationManagerDidChangeAuthorization(_ m: CLLocationManager) {
        switch m.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways: m.startUpdatingLocation()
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
        .safeAreaInset(edge: .top) { header }
        .onAppear { loc.start(); Task { await vm.loadCollection() } }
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

    private var sortedNearby: [GameAPI.Creature] {
        vm.creatures.sorted { ($0.distanceM ?? .max) < ($1.distanceM ?? .max) }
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
        }
        .mapStyle(.standard(pointsOfInterest: .excludingAll))
        .overlay(alignment: .bottom) { nearbyCarousel }
        .overlay(alignment: .bottomTrailing) { placeButton }
        .sheet(item: $selected) { c in CaptureSheet(creature: c, vm: vm, coord: loc.coord) }
        .sheet(isPresented: $showPlace) { PlaceSheet(vm: vm, coord: loc.coord) }
    }

    private func focus(_ c: GameAPI.Creature) {
        withAnimation(.easeInOut) {
            camera = .region(MKCoordinateRegion(center: c.coord,
                span: MKCoordinateSpan(latitudeDelta: 0.006, longitudeDelta: 0.006)))
        }
        selected = c
    }

    private var placeButton: some View {
        Button { showPlace = true } label: {
            Image(systemName: "plus").font(.title2.bold()).foregroundStyle(.white)
                .frame(width: 56, height: 56).background(QuestTint.grad, in: Circle())
                .shadow(color: QuestTint.violet.opacity(0.4), radius: 12, y: 5)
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
                let item = MKMapItem(placemark: MKPlacemark(coordinate: creature.coord))
                item.name = creature.title
                item.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeWalking])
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
    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                ForEach(vm.leaderboard) { r in
                    HStack(spacing: 12) {
                        Text("\(r.rank)").font(.headline).frame(width: 30)
                            .foregroundStyle(r.rank <= 3 ? AnyShapeStyle(QuestTint.grad) : AnyShapeStyle(Color.secondary))
                        Text(r.name).fontWeight(r.isMe ? .bold : .regular)
                        Spacer()
                        Text("\(r.points) ★").font(.subheadline.bold())
                        Text("· \(r.catches)").font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(r.isMe ? QuestTint.violet.opacity(0.12) : Color(.secondarySystemGroupedBackground),
                                in: RoundedRectangle(cornerRadius: 12))
                }
            }
            .padding(.horizontal, 16).padding(.top, 60).padding(.bottom, 100)
        }
    }
}
