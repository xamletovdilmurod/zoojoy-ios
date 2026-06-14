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

    @StateObject private var player = VoicePlayer()
    @StateObject private var download = MediaDownloadModel(kind: .voice, autoDownload: true)
    @State private var dragRatio: CGFloat?

    private static let barCount = 44
    // Seed the static waveform off the STABLE media key, not the raw URL:
    // a signed voice URL rotates its `:timestamp:signature` each fetch, so
    // seeding on `absoluteString` reshuffled the bars on every chat
    // re-entry. The stable key keeps the same clip's waveform identical.
    private var bars: [CGFloat] {
        Self.waveform(seed: url.map { ChatMediaCache.stableKey($0) } ?? "v", count: Self.barCount)
    }

    /// The URL the player actually loads — the downloaded copy if we have
    /// it, else the (possibly local optimistic) `url`.
    private var sourceURL: URL? { download.localURL ?? url }

    var body: some View {
        HStack(spacing: 10) {
            playButton

            VStack(alignment: .leading, spacing: 4) {
                waveform
                HStack(spacing: 6) {
                    Text(timeLabel)
                        .font(.caption2.monospacedDigit().weight(.semibold))
                        .foregroundStyle(mine ? Color.white.opacity(0.85) : .secondary)
                    if !mine && player.position == 0 && !player.isPlaying {
                        Circle()
                            .fill(Color.pink)
                            .frame(width: 5, height: 5)
                    }
                    Spacer(minLength: 0)
                    if player.isPlaying || player.position > 0 {
                        speedToggle
                    }
                }
            }
        }
        .padding(.vertical, 2)
        .frame(minWidth: 180)
        .onAppear { download.bind(localURL: url?.isFileURL == true ? url : nil,
                                  remoteURL: remoteURL ?? url) }
        .onChange(of: remoteURL ?? url) { _, new in
            download.bind(localURL: url?.isFileURL == true ? url : nil, remoteURL: new)
        }
        .onDisappear { player.stop() }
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
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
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
            HStack(spacing: 1.6) {
                ForEach(Array(bars.enumerated()), id: \.offset) { idx, h in
                    Capsule()
                        .fill(idx < filledBars ? brightColor : dimColor)
                        .frame(width: 2.5, height: max(3, h * 24))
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

    private var filledBars: Int {
        if let dragRatio { return Int(dragRatio * CGFloat(Self.barCount)) }
        let total = player.duration > 0 ? player.duration : Double(duration)
        guard total > 0 else { return 0 }
        return Int((player.position / total) * Double(Self.barCount))
    }
    private var brightColor: Color { mine ? Color.white.opacity(0.95) : .pink }
    private var dimColor: Color { mine ? Color.white.opacity(0.32) : Color.pink.opacity(0.3) }

    private var timeLabel: String {
        let secs = player.isPlaying || player.position > 0 ? Int(player.position.rounded()) : duration
        return Self.fmt(secs)
    }

    private func toggle() {
        guard let url = sourceURL else { return }
        player.toggle(url: url)
    }

    private func seek(to ratio: CGFloat) {
        guard let url = sourceURL else { return }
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

    /// FNV-1a hash → deterministic 0.35–0.9 bar heights.
    static func waveform(seed: String, count: Int) -> [CGFloat] {
        var h: UInt32 = 2166136261
        for b in seed.utf8 { h ^= UInt32(b); h = h &* 16777619 }
        var out: [CGFloat] = []
        for _ in 0..<count {
            h = (h ^ (h >> 13)) &* 1597334677
            let u = CGFloat(h % 1000) / 1000
            out.append(0.35 + 0.55 * u)
        }
        return out
    }
}

// MARK: - Player

@MainActor
final class VoicePlayer: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published var isPlaying = false
    @Published var position: Double = 0
    @Published var duration: Double = 0
    @Published var rate: Float = 1.0

    private var avPlayer: AVAudioPlayer?
    private var timer: Timer?
    private var loadedURL: URL?

    func toggle(url: URL) {
        if isPlaying { pause(); return }
        if avPlayer != nil, loadedURL == url { resume(); return }
        play(url: url, startAt: 0)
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
    }

    private func startTimer() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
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
