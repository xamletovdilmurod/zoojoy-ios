import SwiftUI
import AVKit
import AVFoundation

// MARK: - Circle playback bubble

/// Round video-message bubble, Telegram-style. Mirrors
/// `components/chat/CircleVideoBubble.tsx`:
///   • Not downloaded — first frame is dark; a `DownloadRing` fills as
///     the clip downloads (manual tap to start; circles don't auto-grab).
///   • Idle (downloaded) — soft dim + central play dot, duration pill
///     (and an "unwatched" dot for incoming).
///   • Inline play — tap plays once in place; a circular ring traces the
///     frame and the round springs slightly larger.
///   • Tap (downloaded, not playing) — blooms open into the full-screen
///     `ExpandedCircleVideoPlayer`, mirroring Telegram's tap-to-expand.
/// Audio plays (the clip carries its merged mic track).
struct CircleVideoBubble: View {
    let url: URL?
    let duration: Int
    var mine: Bool = false
    var localURL: URL? = nil
    var senderName: String? = nil
    var sentAt: Date? = nil
    /// My own circle is uploading — overlay the send-side filling ring on
    /// the captured first frame so it shows instantly while bytes fly.
    var uploading: Bool = false
    var uploadProgress: Double = 0

    @StateObject private var download = MediaDownloadModel(kind: .circle, autoDownload: false)
    @State private var player: AVPlayer?
    @State private var playing = false
    @State private var progress: Double = 0
    @State private var expanded = false
    @State private var timeObserver: Any?
    @State private var endObserver: NSObjectProtocol?

    private let size: CGFloat = 200
    private let ring: CGFloat = 3

    private var ready: Bool { download.phase == .ready }
    private var playableURL: URL? { download.localURL ?? localURL }

    var body: some View {
        ZStack {
            videoLayer
            if uploading {
                // My own send: the local first frame shows under a filling
                // upload ring (no idle play dot / download arc while bytes fly).
                UploadRing(progress: uploadProgress, size: 52)
            } else if ready {
                if !playing { idleOverlay }
                if playing { progressRing }
                durationPill
            } else {
                DownloadRing(phase: download.phase, progress: download.progress, size: 52)
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(Circle().stroke(Color.white.opacity(0.18), lineWidth: 1))
        .shadow(color: .black.opacity(0.25), radius: 10, y: 6)
        .scaleEffect(playing ? 1.06 : 1)
        .animation(.spring(response: 0.4, dampingFraction: 0.8), value: playing)
        .padding(6)
        .contentShape(Circle())
        .onTapGesture { handleTap() }
        .onAppear { download.bind(localURL: localURL, remoteURL: url) }
        .onChange(of: url) { _, new in download.bind(localURL: localURL, remoteURL: new) }
        // Build the inline preview player from the LOCAL downloaded file
        // the moment it's ready, so the round shows the real first frame
        // (Telegram-style) instead of a black dot — and so an inline tap
        // can play it in place. Never points at the remote URL.
        .task(id: download.localURL) { preparePreview(download.localURL ?? localURL) }
        .onDisappear { teardown() }
        .fullScreenCover(isPresented: $expanded) {
            if let playableURL {
                ExpandedCircleVideoPlayer(url: playableURL,
                                          senderName: senderName,
                                          sentAt: sentAt,
                                          mine: mine) { expanded = false }
            }
        }
    }

    // MARK: Layers

    @ViewBuilder
    private var videoLayer: some View {
        if let player {
            // A bare AVPlayerLayer (no AVPlayerViewController chrome) so the
            // system never paints its "unplayable" play.slash placeholder —
            // that bogus crossed-out icon was the old VideoPlayer's failure
            // chrome, not a real "can't play" state.
            CirclePlayerLayerView(player: player)
                .frame(width: size, height: size)
                .clipShape(Circle())
        } else {
            Circle().fill(Color.black.opacity(0.9))
        }
    }

    private var idleOverlay: some View {
        ZStack {
            Circle().fill(Color.black.opacity(player == nil ? 0.0 : 0.18))
            Image(systemName: "play.fill")
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 52, height: 52)
                .background(.black.opacity(0.5), in: Circle())
        }
    }

    private var progressRing: some View {
        Circle()
            .trim(from: 0, to: progress)
            .stroke(Color.white, style: StrokeStyle(lineWidth: ring, lineCap: .round))
            .rotationEffect(.degrees(-90))
            .padding(ring / 2)
            .animation(.linear(duration: 0.1), value: progress)
    }

    private var durationPill: some View {
        VStack {
            Spacer()
            HStack(spacing: 5) {
                Text(VoiceMessageView.fmt(playing ? Int((Double(duration) * progress).rounded()) : duration))
                    .font(.caption2.monospacedDigit().weight(.bold))
                    .foregroundStyle(.white)
                if !mine && !playing && progress == 0 {
                    Circle().fill(.white).frame(width: 4, height: 4)
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(.black.opacity(0.6), in: Capsule())
            .padding(.bottom, 12)
        }
    }

    // MARK: Interaction

    /// Not downloaded → start/cancel the download. Downloaded + idle →
    /// bloom open the full-screen player. Downloaded + playing inline →
    /// pause back to idle.
    private func handleTap() {
        if uploading { return }
        guard ready else { download.onTap(); return }
        if playing {
            player?.pause()
            playing = false
            return
        }
        expanded = true
    }

    /// Build a muted, paused inline preview player from the on-disk file so
    /// the round shows its real first frame. Constructed from an
    /// `AVURLAsset` (not `AVPlayer(url:)`) so the container type is inferred
    /// from the bytes — a cache file whose extension drifted from the real
    /// codec still loads instead of failing to a play.slash. The inline
    /// preview never plays (tap expands to the full-screen player), so it
    /// needs no time/end observers — it's a paused first-frame view.
    private func preparePreview(_ url: URL?) {
        teardown()
        player = nil
        guard let url, url.isFileURL || download.phase == .ready else { return }
        let asset = AVURLAsset(url: url)
        let item = AVPlayerItem(asset: asset)
        let p = AVPlayer(playerItem: item)
        p.isMuted = true
        player = p
    }

    private func teardown() {
        if let timeObserver { player?.removeTimeObserver(timeObserver) }
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        timeObserver = nil
        endObserver = nil
        player?.pause()
        playing = false
    }
}

// MARK: - Bare AVPlayerLayer view

/// A thin `AVPlayerLayer` wrapper. Unlike SwiftUI's `VideoPlayer` (which is
/// backed by `AVPlayerViewController` and paints a system "unplayable"
/// `play.slash` placeholder while an item is loading or when it can't infer
/// playability), this renders only the video frames — no chrome, no bogus
/// can't-play icon — so a freshly-downloaded circle always shows its frames.
struct CirclePlayerLayerView: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> PlayerLayerView {
        let v = PlayerLayerView()
        v.playerLayer.player = player
        v.playerLayer.videoGravity = .resizeAspectFill
        v.backgroundColor = .black
        return v
    }

    func updateUIView(_ uiView: PlayerLayerView, context: Context) {
        if uiView.playerLayer.player !== player {
            uiView.playerLayer.player = player
        }
    }

    final class PlayerLayerView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }
}

// MARK: - Expanded full-screen circle player

/// Telegram's tap-to-expand circle player: the round video blooms from a
/// small scale to ~80% screen width over a soft dim, with a progress arc
/// tracing the circumference, a speed toggle, and swipe-down / tap-out to
/// dismiss (shrinking back). Mirrors `ExpandedCircleVideoPlayer.tsx`.
struct ExpandedCircleVideoPlayer: View {
    let url: URL
    var senderName: String?
    var sentAt: Date?
    var mine: Bool = false
    let onClose: () -> Void

    @State private var player: AVPlayer?
    @State private var playing = true
    @State private var progress: Double = 0
    @State private var duration: Double = 0
    @State private var current: Double = 0
    @State private var speedIdx = 0
    @State private var bloom = false
    @State private var dragY: CGFloat = 0
    @State private var timeObserver: Any?
    @State private var endObserver: NSObjectProtocol?

    private let speeds: [Float] = [1, 1.5, 2]
    private let ring: CGFloat = 4

    var body: some View {
        GeometryReader { geo in
            let dim = min(geo.size.width * 0.8, 360)
            ZStack {
                Color.black.opacity(max(0.35, 0.85 - dragY / 500) * (bloom ? 1 : 0))
                    .ignoresSafeArea()
                    .onTapGesture { animateClose() }

                VStack(spacing: 16) {
                    circle(dim)
                    timeRow(dim)
                }
                .scaleEffect(0.3 + 0.7 * (bloom ? 1 : 0))
                .opacity(bloom ? 1 : 0)
                .offset(y: dragY)
                .gesture(
                    DragGesture()
                        .onChanged { v in if v.translation.height > 0 { dragY = v.translation.height } }
                        .onEnded { v in
                            if v.translation.height > 120 || v.velocity.height > 800 {
                                animateClose()
                            } else {
                                withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { dragY = 0 }
                            }
                        }
                )

                topBar
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(BackdropClearColor())
        .onAppear {
            setup()
            withAnimation(.spring(response: 0.42, dampingFraction: 0.82)) { bloom = true }
        }
        .onDisappear { teardown() }
    }

    private func circle(_ dim: CGFloat) -> some View {
        ZStack {
            if let player {
                CirclePlayerLayerView(player: player)
                    .frame(width: dim, height: dim)
                    .clipShape(Circle())
            } else {
                Circle().fill(.black).frame(width: dim, height: dim)
            }
            if !playing {
                Circle().fill(Color.black.opacity(0.22)).frame(width: dim, height: dim)
            }
            Circle()
                .stroke(Color.white.opacity(0.18), lineWidth: ring)
                .frame(width: dim - ring, height: dim - ring)
            Circle()
                .trim(from: 0, to: progress)
                .stroke(Color.white, style: StrokeStyle(lineWidth: ring, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .frame(width: dim - ring, height: dim - ring)
                .animation(.linear(duration: 0.1), value: progress)
        }
        .frame(width: dim, height: dim)
        .contentShape(Circle())
        .onTapGesture { toggle() }
    }

    private func timeRow(_ dim: CGFloat) -> some View {
        HStack {
            Text(VoiceMessageView.fmt(Int(current)))
                .font(.system(size: 13, weight: .bold).monospacedDigit())
                .foregroundStyle(.white)
                .padding(.horizontal, 10).padding(.vertical, 4)
                .background(.black.opacity(0.55), in: Capsule())
            Spacer()
            HStack(spacing: 4) {
                Text(MessageBubble.timeString(sentAt))
                    .font(.system(size: 13, weight: .bold).monospacedDigit())
                    .foregroundStyle(.white)
                if mine { Image(systemName: "checkmark").font(.caption2).foregroundStyle(.white.opacity(0.85)) }
            }
            .padding(.horizontal, 10).padding(.vertical, 4)
            .background(.black.opacity(0.55), in: Capsule())
        }
        .frame(width: dim)
    }

    private var topBar: some View {
        VStack {
            HStack(spacing: 8) {
                Button { toggle() } label: {
                    Image(systemName: playing ? "pause.fill" : "play.fill")
                        .font(.system(size: 16)).foregroundStyle(.white)
                        .frame(width: 32, height: 32)
                }
                VStack(spacing: 1) {
                    Text(senderName ?? "Видеосообщение")
                        .font(.subheadline.weight(.bold)).foregroundStyle(.white).lineLimit(1)
                    Text("Видеосообщение")
                        .font(.caption2).foregroundStyle(.white.opacity(0.55))
                }
                .frame(maxWidth: .infinity)
                Button { cycleSpeed() } label: {
                    Text(VoiceMessageView.rateLabel(speeds[speedIdx]))
                        .font(.caption.weight(.bold).monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                }
                Button { animateClose() } label: {
                    Image(systemName: "xmark").font(.system(size: 16)).foregroundStyle(.white)
                        .frame(width: 32, height: 32)
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
            .background(Color(red: 0.11, green: 0.13, blue: 0.15).opacity(0.92),
                        in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(.white.opacity(0.1), lineWidth: 0.5))
            .padding(.horizontal, 8)
            .padding(.top, 56)
            .opacity(bloom ? 1 : 0)
            Spacer()
        }
    }

    // MARK: Playback

    private func setup() {
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        try? AVAudioSession.sharedInstance().setActive(true)
        // Build from an AVURLAsset so AVFoundation infers the container from
        // the file's bytes — a downloaded cache file whose extension drifted
        // from the real codec (the old play.slash trigger) still plays.
        let asset = AVURLAsset(url: url)
        let item = AVPlayerItem(asset: asset)
        let p = AVPlayer(playerItem: item)
        p.isMuted = false
        let interval = CMTime(seconds: 0.06, preferredTimescale: 600)
        timeObserver = p.addPeriodicTimeObserver(forInterval: interval, queue: .main) { time in
            let total = p.currentItem?.duration.seconds ?? 0
            current = time.seconds
            if total.isFinite, total > 0 {
                duration = total
                progress = min(1, time.seconds / total)
            }
        }
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime, object: p.currentItem, queue: .main) { _ in
            playing = false
        }
        player = p
        p.play()
    }

    private func toggle() {
        guard let player else { return }
        if playing {
            player.pause(); playing = false
        } else {
            if progress >= 0.999 { player.seek(to: .zero); progress = 0; current = 0 }
            player.rate = speeds[speedIdx]
            playing = true
        }
    }

    private func cycleSpeed() {
        speedIdx = (speedIdx + 1) % speeds.count
        if playing { player?.rate = speeds[speedIdx] }
    }

    private func animateClose() {
        withAnimation(.easeIn(duration: 0.18)) { bloom = false }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { onClose() }
    }

    private func teardown() {
        if let timeObserver { player?.removeTimeObserver(timeObserver) }
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        timeObserver = nil; endObserver = nil
        player?.pause(); player = nil
    }
}

/// Makes the `.fullScreenCover` host transparent so the chat shows through
/// behind the soft dim while the circle blooms — Telegram keeps the
/// conversation visible behind an expanded circle.
private struct BackdropClearColor: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView {
        let v = UIView()
        v.backgroundColor = .clear
        DispatchQueue.main.async { v.superview?.superview?.backgroundColor = .clear }
        return v
    }
    func updateUIView(_ uiView: UIView, context: Context) {}
}

// MARK: - Circle recorder

/// Front-camera round video recorder, Telegram-style. Records ≤60s, with
/// mid-record camera flips splitting the take into ordered SEGMENTS; the
/// Send tap hands the segments to the VM, which streams them in CHUNKS
/// (`circleSegmentUpload` per segment → `circleFinalize` to concat + mux
/// server-side). Audio is captured in the same session (a native
/// AVCaptureMovieFileOutput doesn't hit the vision-camera iOS-26 Fig-queue
/// abort, so mic + video stay in each segment file).
///
/// Layout (mirrors `components/chat/CircleRecorderUI.tsx`):
///   round preview with a pulsing halo while recording + a timer pill
///   inside the top of the circle, and a three-button bottom row:
///   Cancel (✕) · Record/Send (●→↑) · Flip (⟳).
struct CircleRecorderView: View {
    let conversationId: Int
    /// Hands the just-recorded segment(s) back to the caller (the VM) which
    /// does the OPTIMISTIC insert + finalize. By send time the segments are
    /// already uploaded (streamed as each lens closed — see `streamSegment`),
    /// so the VM only has to await any still-in-flight upload and call
    /// `circleFinalize` — the round shows instantly and finalizes near-
    /// instantly. `token` is the per-recording group token every segment was
    /// uploaded under; `segments` is the ordered per-lens clip list (one for a
    /// single take, more across flips); `previewURL` is the first segment
    /// shown in the optimistic bubble. Empty segments means the user
    /// cancelled / recording failed (nothing to send).
    let onRecordedSegments: (_ token: String, _ segments: [URL], _ previewURL: URL?, _ duration: Int) -> Void

    @Environment(\.dismiss) private var dismiss
    @StateObject private var camera = CircleCameraController()
    @State private var uploading = false
    @State private var elapsed = 0
    @State private var timer: Timer?
    @State private var recordedURL: URL?
    @State private var halo = false
    /// Accumulated per-lens segments — one entry per camera-flip during a
    /// single recording. Each is STREAMED to the server the instant it closes
    /// (Telegram-exact upload-during-record), so tapping send finalizes
    /// near-instantly. A single take has exactly one segment.
    @State private var segments: [URL] = []
    /// The group token every segment of THIS recording uploads under. Minted
    /// at record start; the same token is handed to the VM so `circleFinalize`
    /// stitches exactly these segments.
    @State private var groupToken = UUID().uuidString
    /// In-flight per-segment upload tasks, so `send` can await any that are
    /// still on the wire before handing off to finalize.
    @State private var uploadTasks: [Task<Void, Never>] = []

    private static let sendBlue = Color(red: 0x22 / 255, green: 0x9E / 255, blue: 0xD9 / 255)

    private var hasClip: Bool { recordedURL != nil }

    var body: some View {
        ZStack {
            // Liquid transparent backdrop (Telegram-style): a dark blur
            // material lets the chat show faintly through instead of an
            // opaque black sheet. `.presentationBackground(.clear)` below
            // makes the sheet container itself see-through, so this material
            // is the only thing painted behind the camera circle.
            Rectangle()
                .fill(.ultraThinMaterial)
                .environment(\.colorScheme, .dark)
                .overlay(Color.black.opacity(0.35))
                .ignoresSafeArea()

            VStack(spacing: 0) {
                Spacer()
                cameraCircle
                if camera.isRecording {
                    Text(VoiceMessageView.fmt(elapsed))
                        .font(.title3.monospacedDigit().weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.top, 16)
                }
                Spacer()
                controls.padding(.bottom, 30)
                if uploading { ProgressView().tint(.white).padding(.bottom, 8) }
            }

            // Front-camera "torch": a near-white full-screen sheet that
            // reflects light onto the user's face (the front lens has no LED).
            // Sits above everything so the brightness reaches the camera —
            // the same screen-flash trick the RN recorder + iOS Camera use.
            if camera.torchOn && camera.torchIsScreenFlash {
                Color(red: 1.0, green: 0.98, blue: 0.92)
                    .opacity(0.92)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
            }
        }
        .task { await camera.configure() }
        .onDisappear { camera.teardown(); timer?.invalidate() }
        .presentationBackground(.clear)
    }

    // MARK: Preview

    private var cameraCircle: some View {
        ZStack {
            if camera.available {
                CircleCameraPreview(controller: camera)
                    .frame(width: 300, height: 300)
                    .clipShape(Circle())
            } else {
                VStack(spacing: 12) {
                    Image(systemName: "video.slash").font(.system(size: 44)).foregroundStyle(.white)
                    Text("Камера недоступна").foregroundStyle(.white)
                }
                .frame(width: 300, height: 300)
                .background(Color(white: 0.1), in: Circle())
            }

            if camera.isRecording {
                VStack {
                    HStack(spacing: 6) {
                        Circle().fill(.red).frame(width: 7, height: 7)
                        Text(VoiceMessageView.fmt(elapsed))
                            .font(.caption.monospacedDigit().weight(.bold))
                            .foregroundStyle(.white)
                    }
                    .padding(.horizontal, 10).padding(.vertical, 4)
                    .background(.black.opacity(0.55), in: Capsule())
                    .padding(.top, 16)
                    Spacer()
                }
                .frame(width: 300, height: 300)
            }
        }
        .overlay(
            Circle().stroke(camera.isRecording ? Color.red : Color.white.opacity(0.55),
                            lineWidth: camera.isRecording ? 4 : 2)
        )
        .scaleEffect(halo ? 1.03 : 1)
        .animation(camera.isRecording ? .easeInOut(duration: 0.9).repeatForever(autoreverses: true) : .default,
                   value: halo)
        .onChange(of: camera.isRecording) { _, rec in halo = rec }
    }

    // MARK: Controls

    private var controls: some View {
        HStack(spacing: 26) {
            controlButton(systemName: "xmark", bg: Color(white: 0.16)) { dismiss() }

            Button { primaryAction() } label: {
                ZStack {
                    Circle()
                        .fill(hasClip ? Self.sendBlue : (camera.isRecording ? Color.white : Color.red))
                        .frame(width: 76, height: 76)
                        .shadow(color: (hasClip ? Self.sendBlue : .red).opacity(0.5), radius: 14, y: 6)
                    if hasClip {
                        Image(systemName: "arrow.up").font(.system(size: 30, weight: .bold)).foregroundStyle(.white)
                    } else if camera.isRecording {
                        RoundedRectangle(cornerRadius: 6).fill(.red).frame(width: 28, height: 28)
                    }
                }
            }
            .buttonStyle(.plain)
            .disabled(uploading || (!camera.available && !hasClip))

            // Right cluster — Torch + Flip side-by-side (mirrors the RN
            // recorder: both camera controls land under one thumb).
            HStack(spacing: 14) {
                torchButton
                controlButton(systemName: "arrow.triangle.2.circlepath", bg: Color(white: 0.16)) {
                    flipAction()
                }
                // Flip stays live WHILE recording (Telegram-exact) — only the
                // post-record review state (a clip captured, awaiting send) and
                // an upload-in-flight disable it.
                .disabled(hasClip || uploading || !camera.available)
                .opacity(hasClip || uploading ? 0.4 : 1)
            }
        }
    }

    /// Torch toggle. Back lens lights the real LED; front lens flips on the
    /// near-white screen-flash overlay. Tinted gold when armed.
    private var torchButton: some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            camera.toggleTorch()
        } label: {
            Image(systemName: camera.torchOn ? "bolt.fill" : "bolt.slash.fill")
                .font(.title3)
                .foregroundStyle(camera.torchOn ? Color(red: 1, green: 0.84, blue: 0) : .white)
                .frame(width: 56, height: 56)
                .background(camera.torchOn ? Color(red: 1, green: 0.84, blue: 0).opacity(0.18)
                                           : Color(white: 0.16),
                            in: Circle())
                .overlay(Circle().stroke(camera.torchOn ? Color(red: 1, green: 0.84, blue: 0).opacity(0.55)
                                                         : .white.opacity(0.12),
                                         lineWidth: 0.5))
        }
        .buttonStyle(.plain)
        .disabled(!camera.available)
    }

    private func controlButton(systemName: String, bg: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.title2)
                .foregroundStyle(.white)
                .frame(width: 56, height: 56)
                .background(bg, in: Circle())
                .overlay(Circle().stroke(.white.opacity(0.12), lineWidth: 0.5))
        }
        .buttonStyle(.plain)
    }

    // MARK: Actions

    /// Centre button: if a clip is recorded → upload + send; else
    /// start/stop recording.
    private func primaryAction() {
        if hasClip { send(); return }
        if camera.isRecording { stopRecording() } else { startRecording() }
    }

    private func startRecording() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        elapsed = 0
        recordedURL = nil
        segments = []
        // Fresh token + clean upload-task list per recording session so a
        // re-take never finalizes against a previous take's segments.
        groupToken = UUID().uuidString
        uploadTasks.forEach { $0.cancel() }
        uploadTasks = []
        camera.startRecording()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
            elapsed += 1
            if elapsed >= 60 { stopRecording() }
        }
    }

    /// Flip during a recording closes the current segment file and starts a
    /// fresh one on the new lens — WITHOUT tearing the capture session down
    /// (the iOS-26 Fig-queue abort rule). The closed segment is appended AND
    /// immediately streamed to the server (upload-during-record) so by send
    /// time only the final segment may still be on the wire. Flip while idle
    /// just swaps the lens.
    private func flipAction() {
        guard camera.isRecording else { camera.flip(); return }
        // Close the current segment, then flip + reopen a new segment.
        camera.stopRecording { url in
            if let url {
                let index = segments.count
                segments.append(url)
                streamSegment(url, index: index)
            }
            camera.flip()
            // Reopen on the next runloop tick so the session has committed
            // the input swap before the new file output starts.
            DispatchQueue.main.async {
                if camera.isRecording == false { camera.startRecording() }
            }
        }
    }

    private func stopRecording() {
        timer?.invalidate(); timer = nil
        camera.stopRecording { url in
            if let url {
                let index = segments.count
                segments.append(url)
                streamSegment(url, index: index)
            }
            // The preview round shows the FIRST segment's footage. If the
            // whole capture failed (no segments), bail out.
            recordedURL = segments.first
            if segments.isEmpty { dismiss() }
        }
    }

    /// Upload one closed segment to `/circle-segments/` under the session's
    /// group token, the instant it's written — Telegram-exact streaming. The
    /// task is tracked so `send` can await any still in flight before
    /// finalizing. Failures are swallowed here; the VM's `circleFinalize`
    /// reports a hard failure (and the optimistic round flips to retry).
    private func streamSegment(_ url: URL, index: Int) {
        let token = groupToken
        let convoId = conversationId
        let task = Task.detached(priority: .userInitiated) {
            guard let data = try? Data(contentsOf: url) else { return }
            _ = try? await ChatAPI.circleSegmentUpload(
                convoId, segmentData: data, groupToken: token, index: index)
        }
        uploadTasks.append(task)
    }

    /// Send tap: hand the token + recorded segments + duration to the caller
    /// (the VM) and close immediately. The VM inserts the optimistic round
    /// (first segment's local file as the preview), awaits the streamed
    /// segment uploads, and calls `circleFinalize` to stitch them — so the
    /// user sees their circle in the thread the instant they tap, and the send
    /// completes near-instantly because the bytes already travelled the wire.
    private func send() {
        // Crisp haptic the instant the send arrow is tapped, in lockstep with
        // the optimistic round springing into the thread (Telegram-fast feel).
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        let segs = segments
        let preview = recordedURL ?? segs.first
        onRecordedSegments(groupToken, segs, preview, elapsed)
        dismiss()
    }
}

// MARK: - Camera plumbing

@MainActor
final class CircleCameraController: NSObject, ObservableObject, AVCaptureFileOutputRecordingDelegate {
    @Published var available = false
    @Published var isRecording = false
    @Published private(set) var position: AVCaptureDevice.Position = .front
    /// Torch UI state. For the BACK lens this drives the real LED via
    /// `AVCaptureDevice.torchMode`; for the FRONT lens (no LED) the view
    /// shows a near-white full-screen overlay (screen-flash) instead —
    /// `torchIsScreenFlash` tells the view which mode is active.
    @Published private(set) var torchOn = false

    let session = AVCaptureSession()
    private let output = AVCaptureMovieFileOutput()
    private var videoInput: AVCaptureDeviceInput?
    private var finishHandler: ((URL?) -> Void)?

    /// The front camera has no LED — its "torch" is a bright screen overlay.
    var torchIsScreenFlash: Bool { position == .front }

    func configure() async {
        let videoOK = await AVCaptureDevice.requestAccess(for: .video)
        _ = await AVCaptureDevice.requestAccess(for: .audio)
        guard videoOK else { available = false; return }

        session.beginConfiguration()
        session.sessionPreset = .high
        if let input = Self.cameraInput(position: .front), session.canAddInput(input) {
            session.addInput(input)
            videoInput = input
        } else {
            session.commitConfiguration(); available = false; return
        }
        if let mic = AVCaptureDevice.default(for: .audio),
           let micInput = try? AVCaptureDeviceInput(device: mic), session.canAddInput(micInput) {
            session.addInput(micInput)
        }
        if session.canAddOutput(output) { session.addOutput(output) }
        // Mirror the front lens so the written file matches the preview.
        if let connection = output.connection(with: .video),
           connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = (position == .front)
        }
        session.commitConfiguration()

        let s = session
        await Task.detached { s.startRunning() }.value
        available = true
    }

    /// Flip lenses by reconfiguring the SAME running session — never tear it
    /// down (matches the RN "flip via device prop only" rule + the iOS-26
    /// Fig-queue abort note). This works mid-recording too: an
    /// `AVCaptureMovieFileOutput` keeps writing the in-flight file across an
    /// input swap inside a begin/commit block, so the user can flip
    /// front↔back WITHOUT stopping the recording (Telegram-exact).
    func flip() {
        guard available else { return }
        let next: AVCaptureDevice.Position = position == .front ? .back : .front
        guard let newInput = Self.cameraInput(position: next) else { return }
        session.beginConfiguration()
        if let old = videoInput { session.removeInput(old) }
        if session.canAddInput(newInput) {
            session.addInput(newInput)
            videoInput = newInput
            position = next
        } else if let old = videoInput, session.canAddInput(old) {
            // New lens rejected — restore the previous input so the running
            // session (and any in-flight recording) keeps a video source.
            session.addInput(old)
        }
        // Keep the front camera mirrored / orientation upright after the
        // swap so the recorded file matches the preview.
        if let connection = output.connection(with: .video) {
            if connection.isVideoMirroringSupported {
                connection.automaticallyAdjustsVideoMirroring = false
                connection.isVideoMirrored = (position == .front)
            }
        }
        session.commitConfiguration()
        // Re-sync the torch to the new lens: the back LED follows `torchOn`;
        // the front lens has no LED so the view's screen-flash overlay takes
        // over (it keys off `torchOn` + `torchIsScreenFlash`).
        applyTorch()
    }

    private static func cameraInput(position: AVCaptureDevice.Position) -> AVCaptureDeviceInput? {
        guard let cam = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position),
              let input = try? AVCaptureDeviceInput(device: cam) else { return nil }
        return input
    }

    /// Toggle the torch. BACK lens → drive the real LED; FRONT lens → the
    /// view paints a near-white screen-flash overlay (copying Telegram's /
    /// iOS Camera's selfie-flash trick — the front sensor has no LED).
    func toggleTorch() {
        torchOn.toggle()
        applyTorch()
    }

    /// Push the current `torchOn` state to the LED hardware when the BACK
    /// lens is active. A no-op for the front lens (handled by the overlay)
    /// and on devices without a torch. Re-run after a flip so the LED state
    /// follows the lens.
    private func applyTorch() {
        guard let device = videoInput?.device, device.hasTorch else { return }
        // Only the back lens has a usable LED. On the front lens the desired
        // hardware state is always OFF (the screen-flash overlay covers it).
        let want: AVCaptureDevice.TorchMode =
            (position == .back && torchOn && device.isTorchAvailable) ? .on : .off
        guard device.torchMode != want else { return }
        guard (try? device.lockForConfiguration()) != nil else { return }
        device.torchMode = want
        device.unlockForConfiguration()
    }

    func startRecording() {
        guard available, !output.isRecording else { return }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString + ".mov")
        output.startRecording(to: url, recordingDelegate: self)
        isRecording = true
    }

    func stopRecording(_ completion: @escaping (URL?) -> Void) {
        guard output.isRecording else { completion(nil); return }
        finishHandler = completion
        output.stopRecording()
        isRecording = false
    }

    func teardown() {
        // Drop the LED before tearing down so the torch never stays lit after
        // the recorder closes.
        torchOn = false
        applyTorch()
        if session.isRunning { session.stopRunning() }
    }

    nonisolated func fileOutput(_ output: AVCaptureFileOutput,
                                didFinishRecordingTo outputFileURL: URL,
                                from connections: [AVCaptureConnection],
                                error: Error?) {
        Task { @MainActor in
            let handler = self.finishHandler
            self.finishHandler = nil
            handler?(error == nil ? outputFileURL : nil)
        }
    }
}

/// UIKit preview layer bridged into SwiftUI.
struct CircleCameraPreview: UIViewRepresentable {
    let controller: CircleCameraController

    func makeUIView(context: Context) -> PreviewView {
        let v = PreviewView()
        v.videoPreviewLayer.session = controller.session
        v.videoPreviewLayer.videoGravity = .resizeAspectFill
        return v
    }
    func updateUIView(_ uiView: PreviewView, context: Context) {}

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var videoPreviewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }
}
