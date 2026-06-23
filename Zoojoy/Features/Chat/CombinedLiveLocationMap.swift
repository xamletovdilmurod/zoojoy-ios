import SwiftUI
import MapKit
import CoreLocation

/// One person currently broadcasting their live location in this chat.
struct LiveParticipant: Identifiable, Equatable {
    let id: Int                       // the live-location message id
    let name: String
    let avatarURL: URL?
    let coordinate: CLLocationCoordinate2D
    let mine: Bool
    let until: Date

    var coordKey: String { String(format: "%.5f,%.5f", coordinate.latitude, coordinate.longitude) }
    var initials: String {
        let parts = name.split(separator: " ").prefix(2).compactMap { $0.first }
        return parts.isEmpty ? "•" : String(parts).uppercased()
    }
    static func == (a: LiveParticipant, b: LiveParticipant) -> Bool {
        a.id == b.id && a.coordKey == b.coordKey && a.until == b.until
    }
}

/// Telegram's combined live-location map: everyone in the chat who is sharing
/// live appears on ONE map as a pulsing avatar pin that moves as their position
/// updates (the underlying messages re-key over the websocket). Auto-frames to
/// fit all participants and lists them below.
struct CombinedLiveLocationMap: View {
    @ObservedObject var model: ConversationViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var camera: MapCameraPosition = .automatic
    @State private var pulse = false
    @State private var didFrame = false

    private var participants: [LiveParticipant] {
        let now = Date()
        return model.messages.compactMap { m -> LiveParticipant? in
            guard m.kind == .location,
                  let until = m.locationLiveUntil, until > now,
                  let lat = m.locationLat?.value, let lon = m.locationLon?.value else { return nil }
            return LiveParticipant(
                id: m.id,
                name: m.sender?.name ?? t("chatDetail.composerUserFallback", "Пользователь"),
                avatarURL: m.sender?.avatarURL,
                coordinate: CLLocationCoordinate2D(latitude: lat, longitude: lon),
                mine: m.sender?.id == model.meId,
                until: until)
        }
    }

    var body: some View {
        ZStack(alignment: .top) {
            Map(position: $camera) {
                ForEach(participants) { p in
                    Annotation(p.name, coordinate: p.coordinate) { marker(p) }
                }
            }
            .mapStyle(.standard(elevation: .flat))
            .ignoresSafeArea()

            header
            VStack { Spacer(); participantsCard }
        }
        .statusBarHidden()
        .onAppear {
            withAnimation(.easeInOut(duration: 1.1).repeatForever(autoreverses: false)) { pulse = true }
            fit(participants, animated: false)
            didFrame = true
        }
        .onChange(of: participants.map(\.coordKey)) { _, _ in
            // Re-frame as people move (debounced by SwiftUI's diffing).
            if didFrame { fit(participants, animated: true) }
        }
        .onChange(of: participants.isEmpty) { _, empty in
            if empty { dismiss() }   // everyone stopped sharing
        }
    }

    // MARK: Map marker

    private func marker(_ p: LiveParticipant) -> some View {
        ZStack {
            Circle()
                .fill(Color.green.opacity(0.35))
                .frame(width: 58, height: 58)
                .scaleEffect(pulse ? 1.25 : 0.75)
                .opacity(pulse ? 0 : 0.7)
            ZStack {
                Circle().fill(p.mine ? Color.blue : Color(red: 1, green: 0.42, blue: 0.42))
                Text(p.initials).font(.system(size: 15, weight: .bold)).foregroundStyle(.white)
                if let url = p.avatarURL {
                    AnimatedImage(url: url, contentMode: .fill, animated: false)
                }
            }
            .frame(width: 42, height: 42)
            .clipShape(Circle())
            .overlay(Circle().stroke(.white, lineWidth: 3))
            .shadow(radius: 3)
        }
    }

    // MARK: Chrome

    private var header: some View {
        HStack {
            Label(t("chat.liveLocationBroadcast", "Трансляция геопозиции"), systemImage: "dot.radiowaves.left.and.right")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(.green.opacity(0.85), in: Capsule())
            Spacer()
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.primary)
                    .padding(10)
                    .background(.ultraThinMaterial, in: Circle())
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 8)
    }

    private var participantsCard: some View {
        VStack(spacing: 0) {
            ForEach(participants) { p in
                HStack(spacing: 12) {
                    ZStack {
                        Circle().fill(p.mine ? Color.blue : Color(red: 1, green: 0.42, blue: 0.42))
                        Text(p.initials).font(.system(size: 13, weight: .bold)).foregroundStyle(.white)
                        if let url = p.avatarURL { AnimatedImage(url: url, contentMode: .fill, animated: false) }
                    }
                    .frame(width: 36, height: 36).clipShape(Circle())

                    VStack(alignment: .leading, spacing: 1) {
                        Text(p.mine ? t("stories.youLabel", "Вы") : p.name)
                            .font(.subheadline.weight(.semibold)).lineLimit(1)
                        Text(timeLeft(p.until))
                            .font(.caption2).foregroundStyle(.green)
                    }
                    Spacer()
                    Button { focus(p) } label: {
                        Image(systemName: "scope").font(.headline).foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 14).padding(.vertical, 8)
                if p.id != participants.last?.id { Divider().padding(.leading, 62) }
            }
        }
        .padding(.vertical, 4)
        .background(.bar, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(Color(.separator).opacity(0.4), lineWidth: 0.5))
        .padding(.horizontal, 12)
        .padding(.bottom, 12)
    }

    // MARK: Helpers

    private func timeLeft(_ until: Date) -> String {
        let secs = max(0, Int(until.timeIntervalSinceNow))
        if secs >= 3600 { return t("chat.liveLeftHours", "ещё {{n}} ч").replacingOccurrences(of: "{{n}}", with: "\(secs / 3600)") }
        if secs >= 60 { return t("chat.liveLeftMin", "ещё {{n}} мин").replacingOccurrences(of: "{{n}}", with: "\(secs / 60)") }
        return t("chat.liveLeftSec", "почти завершено")
    }

    private func focus(_ p: LiveParticipant) {
        withAnimation(.easeInOut(duration: 0.5)) {
            camera = .region(MKCoordinateRegion(center: p.coordinate,
                span: MKCoordinateSpan(latitudeDelta: 0.004, longitudeDelta: 0.004)))
        }
    }

    private func fit(_ ps: [LiveParticipant], animated: Bool) {
        guard !ps.isEmpty else { return }
        let lats = ps.map(\.coordinate.latitude)
        let lons = ps.map(\.coordinate.longitude)
        guard let minLat = lats.min(), let maxLat = lats.max(),
              let minLon = lons.min(), let maxLon = lons.max() else { return }
        let center = CLLocationCoordinate2D(latitude: (minLat + maxLat) / 2,
                                            longitude: (minLon + maxLon) / 2)
        let span = MKCoordinateSpan(latitudeDelta: max(0.005, (maxLat - minLat) * 1.6),
                                    longitudeDelta: max(0.005, (maxLon - minLon) * 1.6))
        let region = MKCoordinateRegion(center: center, span: span)
        if animated {
            withAnimation(.easeInOut(duration: 0.6)) { camera = .region(region) }
        } else {
            camera = .region(region)
        }
    }
}
