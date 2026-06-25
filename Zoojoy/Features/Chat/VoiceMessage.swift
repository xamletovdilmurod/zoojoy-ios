import SwiftUI
import AVFoundation

// MARK: - Playback view

/// Telegram-style voice bubble: play/pause + a deterministic waveform
/// you can scrub by tapping/dragging, an elapsed/remaining time readout,
/// and a 1×/1.5×/2× speed toggle. Mirrors `components/chat/VoiceMessage.tsx`
/// — the waveform is hashed from the URL so the same clip always draws
/// the same bars, and tap-to-seek works whether or not it's playing.
struct VoiceMessageView: View {
    let url: URL?
    let duration: Int
    let mine: Bool
    /// The remote (server) URL, distinct from `url` which may already be a
    /// local optimistic file. Drives the download ring; defaults to `url`.
    var remoteURL: URL? = nil
    /// My own voice clip is uploading — the play button becomes a small
    /// send-side filling ring until the upload lands.
    var uploading: Bool = false
    var uploadProgress: Double = 0
    /// Sender name for the now-playing bar (Telegram shows it while a voice plays).
    var senderName: String? = nil

    /// Shared player (one voice at a time, audio survives scroll) + the round
    /// bus, so starting a voice stops a sounding round and vice versa.
    @ObservedObject private var player = VoicePlayer.shared
    @EnvironmentObject private var media: CirclePlaybackBus
    @StateObject private var download = MediaDownloadModel(kind: .voice, autoDownload: true)
    @State private var dragRatio: CGFloat?
    /// Real decoded waveform (200 peaks), down-sampled to the bars that fit the
    /// bubble width at render time. Nil until decoded — a flat placeholder shows
    /// meanwhile so the row never paints a blank waveform.
    @State private var peaks: [Float]?
    /// Latches true on first play/scrub so the "unheard" accent tint + dot clear
    /// and never reappear when paused back at position 0.
    @State private var hasBeenHeard = false

    /// Stable media key (survives signed-token rotation) for the waveform cache.
    private var waveKey: String {
        (remoteURL ?? url).map { ChatMediaCache.stableKey($0) } ?? "v"
    }

    /// The URL the player actually loads — the downloaded copy if we have
    /// it, else the (possibly local optimistic) `url`.
    private var sourceURL: URL? { download.localURL ?? url }

    /// True only for the bubble whose clip is the one loaded in the shared
    /// player — so other bubbles don't mirror the active clip's play state.
    private var isActiveClip: Bool { player.loadedURL != nil && player.loadedURL == sourceURL }
    private var playingHere: Bool { isActiveClip && player.isPlaying }

    var body: some View {
        HStack(spacing: 10) {
            playButton

            VStack(alignment: .leading, spacing: 4) {
                waveform
                HStack(spacing: 6) {
                    Text(timeLabel)
                        .font(.caption2.monospacedDigit().weight(.semibold))
                        .foregroundStyle(mine ? Color.white.opacity(0.85) : .secondary)
                    if !mine && !hasBeenHeard {
                        Circle()
                            .fill(Color.pink)
                            .frame(width: 6, height: 6)
                    }
                    Spacer(minLength: 0)
                    if isActiveClip && (player.isPlaying || player.position > 0) {
                        speedToggle
                    }
                }
            }
        }
        .padding(.vertical, 2)
        .frame(minWidth: 180)
        .onAppear {
            peaks = VoiceWaveform.cached(key: waveKey)   // instant on re-entry
            download.bind(localURL: url?.isFileURL == true ? url : nil,
                          remoteURL: remoteURL ?? url)
        }
        .onChange(of: remoteURL ?? url) { _, new in
            download.bind(localURL: url?.isFileURL == true ? url : nil, remoteURL: new)
        }
        // Decode the real waveform once the clip is a local file (just-sent
        // optimistic file, or the finished download). Never the remote URL.
        .task(id: sourceURL) {
            guard peaks == nil, let f = sourceURL, f.isFileURL else { return }
            peaks = await VoiceWaveform.decode(fileURL: f, key: waveKey)
        }
        // No onDisappear stop: the shared player keeps the voice playing while you
        // scroll (Telegram), driven from the top now-playing bar.
    }

    // MARK: Play / speed controls

    /// While the clip is still downloading, the play button is the
    /// Telegram filling ring (tap to start / cancel); once ready it's the
    /// play/pause control.
    private var playButton: some View {
        Group {
            if uploading {
                UploadRing(progress: uploadProgress, size: 38, dims: false)
                    .frame(width: 38, height: 38)
            } else if download.phase == .ready {
                Button { toggle() } label: {
                    Image(systemName: playingHere ? "pause.fill" : "play.fill")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(mine ? .white : .pink)
                        .frame(width: 38, height: 38)
                        .background((mine ? Color.white.opacity(0.22) : Color.pink.opacity(0.15)), in: Circle())
                }
                .buttonStyle(.plain)
            } else {
                Button { download.onTap() } label: {
                    DownloadRing(phase: download.phase, progress: download.progress, size: 38, dims: false)
                        .frame(width: 38, height: 38)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var speedToggle: some View {
        Button { player.cycleRate() } label: {
            Text(Self.rateLabel(player.rate))
                .font(.caption2.weight(.heavy).monospacedDigit())
                .foregroundStyle(mine ? .white : .pink)
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background((mine ? Color.white.opacity(0.22) : Color.pink.opacity(0.15)), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    // MARK: Waveform + scrub

    private var waveform: some View {
        GeometryReader { geo in
            // Telegram bar metrics: 2pt bars, 2pt gaps (4pt centre-to-centre);
            // the bar count is whatever fits the width.
            let numBars = max(20, Int(geo.size.width / 4))
            let display = displayBars(count: numBars)
            let filled = filledBars(count: numBars)
            HStack(spacing: 2) {
                ForEach(Array(display.enumerated()), id: \.offset) { idx, h in
                    Capsule()
                        .fill(idx < filled ? brightColor : dimColor)
                        .frame(width: 2, height: max(2.5, CGFloat(h) * 24))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { v in
                        dragRatio = min(1, max(0, v.location.x / max(1, geo.size.width)))
                    }
                    .onEnded { v in
                        let r = min(1, max(0, v.location.x / max(1, geo.size.width)))
                        dragRatio = nil
                        seek(to: r)
                    }
            )
        }
        .frame(height: 24)
    }

    /// Real peaks down-sampled to `count`, or a flat placeholder while decoding.
    private func displayBars(count: Int) -> [Float] {
        if let peaks { return VoiceWaveform.resample(peaks, to: count) }
        return [Float](repeating: 0.4, count: count)
    }

    private func filledBars(count: Int) -> Int {
        if let dragRatio { return Int(dragRatio * CGFloat(count)) }
        guard isActiveClip else { return 0 }       // only the active clip shows progress
        let total = player.duration > 0 ? player.duration : Double(duration)
        guard total > 0 else { return 0 }
        return Int((player.position / total) * Double(count))
    }

    private var brightColor: Color { mine ? Color.white.opacity(0.95) : .pink }
    /// Incoming + UNHEARD: the whole waveform reads in the accent (Telegram).
    /// Heard / outgoing: unplayed bars dim.
    private var dimColor: Color {
        if mine { return Color.white.opacity(0.32) }
        return hasBeenHeard ? Color.pink.opacity(0.3) : .pink
    }

    private var timeLabel: String {
        let secs = isActiveClip && (player.isPlaying || player.position > 0)
            ? Int(player.position.rounded()) : duration
        return Self.fmt(secs)
    }

    private func toggle() {
        guard let url = sourceURL else { return }
        hasBeenHeard = true
        if isActiveClip {
            player.togglePlayPause()
        } else {
            media.stop()   // starting a voice stops any sounding round (one media at a time)
            player.toggle(url: url, name: senderName ?? "", duration: duration)
        }
    }

    private func seek(to ratio: CGFloat) {
        guard let url = sourceURL else { return }
        hasBeenHeard = true
        if !isActiveClip { media.stop() }
        player.seek(ratio: Double(ratio), url: url, fallbackDuration: duration)
    }

    static func fmt(_ s: Int) -> String { String(format: "%d:%02d", s / 60, max(0, s % 60)) }

    static func rateLabel(_ rate: Float) -> String {
        switch rate {
        case 1.5: return "1,5×"
        case 2.0: return "2×"
        default:  return "1×"
        }
    }

}

// MARK: - Player

@MainActor
final class VoicePlayer: NSObject, ObservableObject, AVAudioPlayerDelegate {
    /// One shared player for the whole chat — only ONE voice sounds at a time
    /// (Telegram), and the top now-playing bar reads this single instance. Audio
    /// lives here, not in the bubble view, so it keeps playing while you scroll.
    static let shared = VoicePlayer()

    @Published var isPlaying = false
    @Published var position: Double = 0
    @Published var duration: Double = 0
    @Published var rate: Float = 1.0
    /// Which clip is loaded (the active voice). Bubbles compare to know if THEY
    /// are the active one; the now-playing bar shows while this is non-nil.
    @Published private(set) var loadedURL: URL?
    /// Sender + duration of the active clip, for the now-playing bar.
    @Published var activeName = ""
    @Published var activeDuration = 0

    private var avPlayer: AVAudioPlayer?
    private var timer: Timer?

    var isActive: Bool { loadedURL != nil }

    func toggle(url: URL, name: String = "", duration: Int = 0) {
        if loadedURL == url {
            if isPlaying { pause() } else { resume() }
            return
        }
        activeName = name
        activeDuration = duration
        play(url: url, startAt: 0)
    }

    /// Drive play/pause from the now-playing bar (operates on the loaded clip).
    func togglePlayPause() {
        guard avPlayer != nil else { return }
        if isPlaying { pause() } else { resume() }
    }

    /// Seek to a fraction of the clip; loads + starts the player if it
    /// isn't loaded yet (tap-to-seek before first play, like the RN UI).
    func seek(ratio: Double, url: URL, fallbackDuration: Int) {
        if let p = avPlayer, loadedURL == url {
            let total = p.duration > 0 ? p.duration : Double(fallbackDuration)
            p.currentTime = max(0, min(total, ratio * total))
            position = p.currentTime
        } else {
            play(url: url, startAt: ratio)
        }
    }

    func cycleRate() {
        rate = rate == 1.0 ? 1.5 : (rate == 1.5 ? 2.0 : 1.0)
        avPlayer?.rate = isPlaying ? rate : 0
    }

    private func play(url: URL, startAt ratio: Double) {
        Task {
            let data: Data?
            if url.isFileURL {
                data = try? Data(contentsOf: url)
            } else {
                data = try? await URLSession.shared.data(from: url).0
            }
            guard let data else { return }
            try? AVAudioSession.sharedInstance().setCategory(.playback)
            try? AVAudioSession.sharedInstance().setActive(true)
            avPlayer = try? AVAudioPlayer(data: data)
            avPlayer?.delegate = self
            avPlayer?.enableRate = true
            avPlayer?.rate = rate
            loadedURL = url
            duration = avPlayer?.duration ?? 0
            if ratio > 0, duration > 0 { avPlayer?.currentTime = ratio * duration }
            avPlayer?.play()
            isPlaying = true
            position = avPlayer?.currentTime ?? 0
            startTimer()
        }
    }

    private func resume() {
        avPlayer?.enableRate = true
        avPlayer?.rate = rate
        avPlayer?.play()
        isPlaying = true
        startTimer()
    }
    private func pause() { avPlayer?.pause(); isPlaying = false; timer?.invalidate() }

    func stop() {
        avPlayer?.stop(); avPlayer = nil; loadedURL = nil
        isPlaying = false; position = 0; timer?.invalidate(); timer = nil
        activeName = ""; activeDuration = 0
    }

    private func startTimer() {
        timer?.invalidate()
        // 0.1s: the shared player now drives every voice bubble's observation, so
        // keep the tick modest (still smooth for the waveform fill + bar scrubber).
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, let p = self.avPlayer else { return }
                self.position = p.currentTime
            }
        }
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in self.stop() }
    }
}

// MARK: - Now-playing bar (voice)

/// Top-of-chat now-playing bar for a VOICE message — the same control set
/// Telegram shows (pause/play · sender + "Голосовое сообщение" · speed · close X
/// · a 2pt scrubber), reading the shared `VoicePlayer`. Mirrors the round bar.
struct VoiceNowPlayingBar: View {
    @ObservedObject var player: VoicePlayer

    var body: some View {
        let total = player.duration > 0 ? player.duration : Double(player.activeDuration)
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button { player.togglePlayPause() } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 16)).foregroundStyle(.white).frame(width: 32, height: 32)
                }
                VStack(spacing: 1) {
                    Text(player.activeName.isEmpty ? t("circle.voiceMessage", "Голосовое сообщение") : player.activeName)
                        .font(.subheadline.weight(.bold)).foregroundStyle(.white).lineLimit(1)
                    Text(t("circle.voiceMessage", "Голосовое сообщение"))
                        .font(.caption2).foregroundStyle(.white.opacity(0.55))
                }
                .frame(maxWidth: .infinity)
                Button { player.cycleRate() } label: {
                    Text(VoiceMessageView.rateLabel(player.rate))
                        .font(.caption.weight(.bold).monospacedDigit()).foregroundStyle(.white)
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                }
                Button { player.stop() } label: {
                    Image(systemName: "xmark").font(.system(size: 16)).foregroundStyle(.white).frame(width: 32, height: 32)
                }
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 10).padding(.top, 8).padding(.bottom, 6)
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.15)).frame(height: 2)
                    Capsule().fill(.pink)
                        .frame(width: total > 0 ? g.size.width * CGFloat(min(1, player.position / total)) : 0, height: 2)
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

// MARK: - Recorder

/// AVAudioRecorder wrapper producing an m4a/AAC blob ready for
/// `ChatAPI.sendVoice`. Used by a press-and-hold mic in the composer.
///
/// Exposes a live input level (`level`, 0–1) and a rolling buffer of
/// recent levels (`meterLevels`) so the composer can draw a Telegram-
/// style live waveform while the user holds to record — additive to the
/// existing `isRecording`/`elapsed`/`start`/`finish`/`cancel` API the
/// composer already drives.
@MainActor
final class VoiceRecorder: NSObject, ObservableObject {
    @Published var isRecording = false
    @Published var elapsed: Int = 0
    /// Most recent normalized input level, 0 (silence) … 1 (loud).
    @Published var level: CGFloat = 0
    /// Rolling window of the last N levels for a live waveform.
    @Published var meterLevels: [CGFloat] = []

    private var recorder: AVAudioRecorder?
    private var fileURL: URL?
    private var timer: Timer?
    private var meterTimer: Timer?
    private let meterWindow = 40

    func requestPermission() async -> Bool {
        await withCheckedContinuation { cont in
            AVAudioApplication.requestRecordPermission { granted in cont.resume(returning: granted) }
        }
    }

    func start() {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString + ".m4a")
        fileURL = url
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: 44100,
            AVNumberOfChannelsKey: 1,
            AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue,
        ]
        do {
            try AVAudioSession.sharedInstance().setCategory(.playAndRecord, mode: .default)
            try AVAudioSession.sharedInstance().setActive(true)
            recorder = try AVAudioRecorder(url: url, settings: settings)
            recorder?.isMeteringEnabled = true
            recorder?.record()
            isRecording = true
            elapsed = 0
            level = 0
            meterLevels = []
            timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.elapsed += 1 }
            }
            meterTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.sampleMeter() }
            }
        } catch {
            isRecording = false
        }
    }

    private func sampleMeter() {
        guard let recorder else { return }
        recorder.updateMeters()
        let db = recorder.averagePower(forChannel: 0)        // -160 … 0 dBFS
        let norm = CGFloat(max(0, min(1, (db + 55) / 55)))   // floor at -55 dB
        level = norm
        meterLevels.append(norm)
        if meterLevels.count > meterWindow { meterLevels.removeFirst(meterLevels.count - meterWindow) }
    }

    /// Stops recording and returns `(data, localURL, durationSeconds)`,
    /// or nil if the clip was too short / failed.
    func finish() -> (Data, URL, Int)? {
        let secs = elapsed
        recorder?.stop()
        recorder = nil
        timer?.invalidate(); timer = nil
        meterTimer?.invalidate(); meterTimer = nil
        isRecording = false
        guard let url = fileURL, secs >= 1,
              let data = try? Data(contentsOf: url) else { return nil }
        return (data, url, secs)
    }

    func cancel() {
        recorder?.stop(); recorder = nil
        timer?.invalidate(); timer = nil
        meterTimer?.invalidate(); meterTimer = nil
        isRecording = false
        level = 0
        meterLevels = []
        if let url = fileURL { try? FileManager.default.removeItem(at: url) }
    }
}
