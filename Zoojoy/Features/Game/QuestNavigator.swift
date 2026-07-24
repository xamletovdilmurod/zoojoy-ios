import SwiftUI
import CoreLocation
import UIKit

// ════════════════════════════════════════════════════════════════════
// ZooQuest in-app navigator — a purpose-built "find the animal" layer on
// top of the MKDirections route: a turn-by-turn maneuver banner, a
// compass-aware direction beacon that always points at the target, and a
// proximity radar with accelerating "metal-detector" haptics for the last
// stretch where street routing runs out and you have to look around.
// ════════════════════════════════════════════════════════════════════

// MARK: - Geometry

/// Initial bearing (0 = north, clockwise, degrees) from `a` to `b`.
func questBearing(from a: CLLocationCoordinate2D, to b: CLLocationCoordinate2D) -> Double {
    let lat1 = a.latitude * .pi / 180, lat2 = b.latitude * .pi / 180
    let dLon = (b.longitude - a.longitude) * .pi / 180
    let y = sin(dLon) * cos(lat2)
    let x = cos(lat1) * sin(lat2) - sin(lat1) * cos(lat2) * cos(dLon)
    let deg = atan2(y, x) * 180 / .pi
    return (deg + 360).truncatingRemainder(dividingBy: 360)
}

/// SF Symbol for a maneuver, from the signed turn (outgoing − incoming bearing).
func questManeuverIcon(turn: Double) -> String {
    let d = ((turn + 540).truncatingRemainder(dividingBy: 360)) - 180   // normalise to [-180, 180]
    switch d {
    case ..<(-135): return "arrow.uturn.left"
    case ..<(-52):  return "arrow.turn.up.left"
    case ..<(-16):  return "arrow.up.left"
    case ..<(16):   return "arrow.up"
    case ..<(52):   return "arrow.up.right"
    case ..<(135):  return "arrow.turn.up.right"
    default:        return "arrow.uturn.right"
    }
}

/// "~7 мин · 16:32" — walking ETA (≈75 m/min) plus the arrival clock time.
func questETAText(_ remainingM: Int) -> String {
    let mins = max(1, remainingM / 75)
    let arrive = Date().addingTimeInterval(Double(mins) * 60)
    let f = DateFormatter(); f.dateFormat = "HH:mm"
    return "~\(mins) " + t("quest.navMin", "мин") + " · " + f.string(from: arrive)
}

// MARK: - Turn-by-turn maneuver banner

/// The big "next turn" card: maneuver glyph, distance to the turn, the street
/// instruction, and the remaining distance + arrival time. Sits inside the hunt
/// HUD card, so it uses a soft violet fill rather than its own material.
struct QuestManeuverBanner: View {
    let icon: String
    let distanceToTurnM: Int
    let instruction: String
    let remainingM: Int?
    let rerouting: Bool

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(QuestTint.violet)
                    .frame(width: 46, height: 46)
                Image(systemName: icon)
                    .font(.title2.weight(.bold))
                    .foregroundStyle(.white)
                    .contentTransition(.symbolEffect(.replace))
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(questDistanceText(distanceToTurnM))
                    .font(.title3.weight(.heavy))
                    .contentTransition(.numericText())
                Text(instruction)
                    .font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: 4)
            if rerouting {
                VStack(spacing: 3) {
                    ProgressView().controlSize(.small)
                    Text(t("quest.rerouting", "ищем путь…")).font(.caption2).foregroundStyle(.secondary)
                }
            } else if let remainingM {
                VStack(alignment: .trailing, spacing: 1) {
                    Text(questDistanceText(remainingM)).font(.subheadline.weight(.bold))
                    Text(questETAText(remainingM)).font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(QuestTint.violet.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

// MARK: - Direction beacon (compass arrow to the target)

/// A compact puck whose arrow always points at the animal in the REAL world
/// (bearing − compass heading), with the live distance below. Shown while the
/// target is still a walk away, so you always know which way to go.
struct QuestDirectionBeacon: View {
    let relativeAngle: Double
    let distanceM: Int

    var body: some View {
        VStack(spacing: 5) {
            ZStack {
                Circle().fill(.ultraThinMaterial).frame(width: 62, height: 62)
                    .overlay(Circle().stroke(.white.opacity(0.18)))
                Image(systemName: "location.north.fill")
                    .font(.title2.weight(.black))
                    .foregroundStyle(QuestTint.violet)
                    .rotationEffect(.degrees(relativeAngle))
                    .animation(.easeOut(duration: 0.25), value: relativeAngle)
            }
            Text(questDistanceText(distanceM))
                .font(.caption2.weight(.bold))
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(.ultraThinMaterial, in: Capsule())
        }
        .shadow(color: .black.opacity(0.2), radius: 8, y: 4)
    }
}

// MARK: - Proximity radar (final approach)

/// Takes over inside ~140 m: pulsing rings, a big heading-aware arrow, the live
/// distance, and a warmer/colder read so the last stretch — where street
/// routing can't help — becomes a hunt you can actually win.
struct QuestProximityRadar: View {
    let relativeAngle: Double
    let distanceM: Int
    let warmer: Bool?
    let inRange: Bool
    @State private var pulse = false

    private var tint: Color {
        inRange ? .green : (distanceM < 40 ? .orange : QuestTint.violet)
    }

    var body: some View {
        VStack(spacing: 12) {
            ZStack {
                ForEach(0..<3, id: \.self) { i in
                    Circle()
                        .stroke(tint.opacity(0.5 - Double(i) * 0.13), lineWidth: 2)
                        .frame(width: 92 + CGFloat(i) * 46, height: 92 + CGFloat(i) * 46)
                        .scaleEffect(pulse ? 1.12 : 0.9)
                        .opacity(pulse ? 0.15 : 0.85)
                        .animation(.easeInOut(duration: 1.1).repeatForever().delay(Double(i) * 0.18), value: pulse)
                }
                Circle().fill(tint.opacity(0.16)).frame(width: 88, height: 88)
                Image(systemName: inRange ? "checkmark" : "location.north.fill")
                    .font(.system(size: 34, weight: .black))
                    .foregroundStyle(tint)
                    .rotationEffect(.degrees(inRange ? 0 : relativeAngle))
                    .animation(.easeOut(duration: 0.25), value: relativeAngle)
            }
            .frame(width: 190, height: 190)

            VStack(spacing: 3) {
                Text(inRange ? t("quest.inRange", "Вы на месте — ловите!") : questDistanceText(distanceM))
                    .font(.headline.weight(.heavy))
                    .foregroundStyle(tint)
                    .contentTransition(.numericText())
                if !inRange, let warmer {
                    Label(warmer ? t("quest.warmer", "Теплее — идёте верно")
                                 : t("quest.colder", "Холоднее — не туда"),
                          systemImage: warmer ? "flame.fill" : "snowflake")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(warmer ? .orange : .blue)
                        .transition(.opacity)
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().stroke(.white.opacity(0.14)))
            .shadow(color: .black.opacity(0.2), radius: 10, y: 4)
        }
        .onAppear { pulse = true }
    }
}

// MARK: - Accelerating haptic pinger

/// Metal-detector haptics for the final approach: ticks speed up and strengthen
/// as the distance to the animal shrinks. Re-schedules only when the cadence
/// meaningfully changes, so it stays smooth.
@MainActor
final class QuestHapticPinger: ObservableObject {
    private var timer: Timer?
    private var lastInterval: Double = 0
    private let gen = UIImpactFeedbackGenerator(style: .medium)

    /// Call on every location fix. `active` should be false when not hunting or
    /// already in catch range (the radar's own success cue takes over there).
    func update(distanceM: Int?, active: Bool) {
        guard active, let d = distanceM, d <= 140 else { stop(); return }
        // 140 m → ~2.3 s between ticks; right on top → ~0.35 s.
        let interval = max(0.35, min(2.3, Double(d) / 65.0 + 0.3))
        guard timer == nil || abs(interval - lastInterval) > 0.15 else { return }
        lastInterval = interval
        timer?.invalidate()
        gen.prepare()
        let strong = d < 40
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.gen.impactOccurred(intensity: strong ? 1.0 : 0.6) }
        }
    }

    func stop() {
        timer?.invalidate(); timer = nil; lastInterval = 0
    }
}
