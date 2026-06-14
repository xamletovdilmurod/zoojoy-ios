import SwiftUI
import AVFoundation

// MARK: - Playback view

/// Telegram-style voice bubble: play/pause + deterministic waveform +
/// elapsed time. Mirrors `components/chat/VoiceMessage.tsx` — the
/// waveform is hashed from the URL so the same clip always draws the
/// same bars.
struct VoiceMessageView: View {
    let url: URL?
    let duration: Int
    let mine: Bool

    @StateObject private var player = VoicePlayer()

    private static let barCount = 40
    private var bars: [CGFloat] { Self.waveform(seed: url?.absoluteString ?? "v", count: Self.barCount) }

    var body: some View {
        HStack(spacing: 10) {
            Button { toggle() } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(mine ? .white : .pink)
                    .frame(width: 34, height: 34)
                    .background((mine ? Color.white.opacity(0.22) : Color.pink.opacity(0.15)), in: Circle())
            }
            .buttonStyle(.plain)

            HStack(spacing: 2) {
                ForEach(Array(bars.enumerated()), id: \.offset) { idx, h in
                    Capsule()
                        .fill(idx < filledBars ? brightColor : dimColor)
                        .frame(width: 2.5, height: max(3, h * 22))
                }
            }
            .frame(height: 22)

            Text(timeLabel)
                .font(.caption2.monospacedDigit().weight(.semibold))
                .foregroundStyle(mine ? Color.white.opacity(0.85) : .secondary)
        }
        .padding(.vertical, 2)
        .onDisappear { player.stop() }
    }

    private var filledBars: Int {
        let total = player.duration > 0 ? player.duration : Double(duration)
        guard total > 0 else { return 0 }
        return Int((player.position / total) * Double(Self.barCount))
    }
    private var brightColor: Color { mine ? Color.white.opacity(0.95) : .pink }
    private var dimColor: Color { mine ? Color.white.opacity(0.32) : Color.pink.opacity(0.3) }

    private var timeLabel: String {
        let secs = player.isPlaying || player.position > 0 ? Int(player.position) : duration
        return Self.fmt(secs)
    }

    private func toggle() {
        guard let url else { return }
        player.toggle(url: url)
    }

    static func fmt(_ s: Int) -> String { String(format: "%d:%02d", s / 60, max(0, s % 60)) }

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

    private var avPlayer: AVAudioPlayer?
    private var timer: Timer?

    func toggle(url: URL) {
        if isPlaying { pause(); return }
        if avPlayer != nil { resume(); return }
        play(url: url)
    }

    private func play(url: URL) {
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
            duration = avPlayer?.duration ?? 0
            avPlayer?.play()
            isPlaying = true
            startTimer()
        }
    }

    private func resume() { avPlayer?.play(); isPlaying = true; startTimer() }
    private func pause() { avPlayer?.pause(); isPlaying = false; timer?.invalidate() }

    func stop() {
        avPlayer?.stop(); avPlayer = nil
        isPlaying = false; position = 0; timer?.invalidate(); timer = nil
    }

    private func startTimer() {
        timer?.invalidate()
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

// MARK: - Recorder

/// AVAudioRecorder wrapper producing an m4a/AAC blob ready for
/// `ChatAPI.sendVoice`. Used by a press-and-hold mic in the composer.
@MainActor
final class VoiceRecorder: NSObject, ObservableObject {
    @Published var isRecording = false
    @Published var elapsed: Int = 0

    private var recorder: AVAudioRecorder?
    private var fileURL: URL?
    private var timer: Timer?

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
            recorder?.record()
            isRecording = true
            elapsed = 0
            timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.elapsed += 1 }
            }
        } catch {
            isRecording = false
        }
    }

    /// Stops recording and returns `(data, localURL, durationSeconds)`,
    /// or nil if the clip was too short / failed.
    func finish() -> (Data, URL, Int)? {
        let secs = elapsed
        recorder?.stop()
        recorder = nil
        timer?.invalidate(); timer = nil
        isRecording = false
        guard let url = fileURL, secs >= 1,
              let data = try? Data(contentsOf: url) else { return nil }
        return (data, url, secs)
    }

    func cancel() {
        recorder?.stop(); recorder = nil
        timer?.invalidate(); timer = nil
        isRecording = false
        if let url = fileURL { try? FileManager.default.removeItem(at: url) }
    }
}
