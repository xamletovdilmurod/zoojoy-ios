import SwiftUI

/// Coordinates round-video playback-WITH-SOUND across the thread, the way
/// Telegram does it: tapping a round plays it with sound IN PLACE (no separate
/// page) and only ONE round sounds at a time, with a now-playing bar pinned at
/// the top of the chat. Round bubbles observe `playingKey` to unmute their own
/// inline player; the now-playing bar reads the sender/duration/speed.
@MainActor
final class CirclePlaybackBus: ObservableObject {
    /// Stable key of the round currently playing WITH SOUND (nil = none).
    @Published var playingKey: String?
    @Published var paused = false
    @Published var senderName = ""
    @Published var duration = 0
    @Published var speedIdx = 0

    let speeds: [Float] = [1, 1.5, 2]
    var rate: Float { speeds[speedIdx] }
    var isActive: Bool { playingKey != nil }

    /// Tap a round: start it (with sound, from the top), or toggle pause if it's
    /// already the sounding one. Switching rounds restarts speed at 1×.
    func play(key: String, name: String, duration: Int) {
        if playingKey == key {
            paused.toggle()
            return
        }
        playingKey = key
        senderName = name
        self.duration = duration
        paused = false
        speedIdx = 0
    }

    func togglePause() { if isActive { paused.toggle() } }
    func cycleSpeed() { speedIdx = (speedIdx + 1) % speeds.count }
    func stop() { playingKey = nil; paused = false }
}

/// Telegram's now-playing bar for a round video: pinned at the top of the chat
/// while a round plays with sound (the chat stays visible behind it — there's
/// no separate page). Pause/play · sender + "Видеосообщение" · speed · close.
struct CircleNowPlayingBar: View {
    @ObservedObject var bus: CirclePlaybackBus

    var body: some View {
        HStack(spacing: 8) {
            Button { bus.togglePause() } label: {
                Image(systemName: bus.paused ? "play.fill" : "pause.fill")
                    .font(.system(size: 16)).foregroundStyle(.white).frame(width: 32, height: 32)
            }
            VStack(spacing: 1) {
                Text(bus.senderName.isEmpty ? t("circle.videoMessage", "Видеосообщение") : bus.senderName)
                    .font(.subheadline.weight(.bold)).foregroundStyle(.white).lineLimit(1)
                Text(t("circle.videoMessage", "Видеосообщение"))
                    .font(.caption2).foregroundStyle(.white.opacity(0.55))
            }
            .frame(maxWidth: .infinity)
            Button { bus.cycleSpeed() } label: {
                Text(VoiceMessageView.rateLabel(bus.rate))
                    .font(.caption.weight(.bold).monospacedDigit()).foregroundStyle(.white)
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
            }
            Button { bus.stop() } label: {
                Image(systemName: "xmark").font(.system(size: 16)).foregroundStyle(.white).frame(width: 32, height: 32)
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(Color(red: 0.11, green: 0.13, blue: 0.15).opacity(0.96),
                    in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(.white.opacity(0.1), lineWidth: 0.5))
        .padding(.horizontal, 8)
    }
}
