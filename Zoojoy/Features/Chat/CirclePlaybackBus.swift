import SwiftUI
import AVFoundation

/// Coordinates round-video playback-WITH-SOUND across the thread, Telegram-style:
/// tapping a round plays it with sound IN PLACE (no separate page), only ONE
/// round sounds at a time, and — crucially — the AVPlayer lives HERE, not in the
/// message bubble, so playback survives the bubble scrolling off-screen and can
/// move into a floating mini-player. A now-playing bar reads sender/progress.
@MainActor
final class CirclePlaybackBus: ObservableObject {
    /// One shared instance for the whole app, so the floating mini-player keeps
    /// playing + follows you when you leave the chat (it's hosted at the root).
    static let shared = CirclePlaybackBus()

    /// Set by the open chat so the mini's tap can scroll back to the source
    /// message; cleared when the chat closes (then the tap is a no-op).
    var onReturnToSource: (() -> Void)?

    /// Stable key of the round currently playing WITH SOUND (nil = none).
    @Published var playingKey: String?
    @Published var paused = false
    @Published var senderName = ""
    @Published var duration = 0
    @Published var speedIdx = 0
    @Published var progress: Double = 0
    /// Whether the sounding round's own bubble is currently on-screen. When
    /// false the floating mini-player takes over the video; audio never stops.
    @Published var sourceVisible = true

    /// The shared player for the sounding round (video + audio). Rendered by the
    /// in-feed bubble while visible, or by the floating mini when scrolled off.
    @Published private(set) var player: AVPlayer?
    /// Source message id, so tapping the mini scrolls back to it.
    private(set) var sourceMessageID: Int?

    let speeds: [Float] = [1, 1.5, 2]
    var rate: Float { speeds[speedIdx] }
    var isActive: Bool { playingKey != nil }

    private var url: URL?
    private var timeObs: Any?
    private var endObs: NSObjectProtocol?

    /// Tap a round: start it (with sound, from the top), or toggle pause if it's
    /// already the sounding one.
    func play(key: String, url: URL, name: String, duration: Int, messageID: Int?) {
        if playingKey == key {
            togglePause()
            return
        }
        teardownPlayer()
        playingKey = key
        self.url = url
        senderName = name
        self.duration = duration
        sourceMessageID = messageID
        paused = false
        speedIdx = 0
        progress = 0
        sourceVisible = true
        buildPlayer(url)
    }

    func togglePause() {
        guard isActive else { return }
        paused.toggle()
        if paused { player?.pause() } else { player?.play(); player?.rate = rate }
    }

    func cycleSpeed() {
        speedIdx = (speedIdx + 1) % speeds.count
        if !paused { player?.rate = rate }
    }

    func stop() {
        teardownPlayer()
        playingKey = nil; url = nil; sourceMessageID = nil
        paused = false; progress = 0; sourceVisible = true
    }

    private func buildPlayer(_ url: URL) {
        let item = AVPlayerItem(asset: AVURLAsset(url: url))
        let p = AVPlayer(playerItem: item)
        p.isMuted = false
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        try? AVAudioSession.sharedInstance().setActive(true)
        timeObs = p.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.1, preferredTimescale: 600), queue: .main
        ) { [weak self] t in
            Task { @MainActor in
                guard let self, let d = self.player?.currentItem?.duration.seconds,
                      d > 0, d.isFinite else { return }
                self.progress = min(1, t.seconds / d)
            }
        }
        endObs = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.player?.seek(to: .zero)
                if !self.paused { self.player?.play() }   // loop
            }
        }
        player = p
        p.play()
    }

    private func teardownPlayer() {
        if let timeObs { player?.removeTimeObserver(timeObs) }
        if let endObs { NotificationCenter.default.removeObserver(endObs) }
        timeObs = nil; endObs = nil
        player?.pause()
        player = nil
    }
}

/// Telegram's now-playing bar for a round video: pinned at the top of the chat
/// while a round plays with sound (the chat stays visible behind it). Pause/play
/// · sender + "Видеосообщение" · speed · close X · a 2pt progress scrubber.
struct CircleNowPlayingBar: View {
    @ObservedObject var bus: CirclePlaybackBus

    var body: some View {
        VStack(spacing: 0) {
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
            .padding(.horizontal, 10).padding(.top, 8).padding(.bottom, 6)
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.15)).frame(height: 2)
                    Capsule().fill(.pink).frame(width: g.size.width * CGFloat(bus.progress), height: 2)
                }
            }
            .frame(height: 2).padding(.horizontal, 12).padding(.bottom, 6)
        }
        .background(Color(red: 0.11, green: 0.13, blue: 0.15).opacity(0.96),
                    in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(.white.opacity(0.1), lineWidth: 0.5))
        .padding(.horizontal, 8)
    }
}

/// Floating mini round-player (Telegram): when the sounding round scrolls off,
/// a 124pt circle keeps playing in a corner — draggable, snapping to the nearest
/// of the 4 corners; tap returns to the source message. Audio never stops (the
/// player is bus-owned), only its video layer reparents from the bubble to here.
struct CircleMiniPlayer: View {
    @ObservedObject var bus: CirclePlaybackBus
    var onTap: () -> Void

    private let d: CGFloat = 124
    @State private var corner: UnitPoint = .topTrailing
    @State private var drag: CGSize = .zero

    var body: some View {
        GeometryReader { geo in
            let inset: CGFloat = 12
            let pos = anchor(in: geo.size, inset: inset)
            ZStack {
                if let p = bus.player {
                    CirclePlayerLayerView(player: p)
                        .frame(width: d, height: d)
                        .clipShape(Circle())
                } else {
                    Circle().fill(.black).frame(width: d, height: d)
                }
                Circle()
                    .trim(from: 0, to: bus.progress)
                    .stroke(Color.white.opacity(0.85), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .frame(width: d - 3, height: d - 3)
                Button { bus.stop() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
                        .frame(width: 24, height: 24).background(.black.opacity(0.5), in: Circle())
                }
                .buttonStyle(.plain)
                .offset(x: d / 2 - 14, y: -d / 2 + 14)
            }
            .frame(width: d, height: d)
            .shadow(color: .black.opacity(0.35), radius: 12, y: 6)
            .position(x: pos.x + drag.width, y: pos.y + drag.height)
            .gesture(
                DragGesture()
                    .onChanged { drag = $0.translation }
                    .onEnded { v in
                        let p = CGPoint(x: pos.x + v.translation.width, y: pos.y + v.translation.height)
                        drag = .zero
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                            corner = nearestCorner(p, in: geo.size)
                        }
                    }
            )
            .onTapGesture { onTap() }
            .transition(.scale.combined(with: .opacity))
        }
        .ignoresSafeArea()
    }

    private func anchor(in size: CGSize, inset: CGFloat) -> CGPoint {
        let half = d / 2
        let x = corner.x < 0.5 ? inset + half : size.width - inset - half
        // Top corners clear the nav bar + avatar header + the now-playing bar so
        // the mini doesn't sit on top of them.
        let y = corner.y < 0.5 ? inset + half + 130 : size.height - inset - half - 90
        return CGPoint(x: x, y: y)
    }
    private func nearestCorner(_ p: CGPoint, in size: CGSize) -> UnitPoint {
        let left = p.x < size.width / 2
        let top = p.y < size.height / 2
        return UnitPoint(x: left ? 0 : 1, y: top ? 0 : 1)
    }
}
