import SwiftUI
import Speech
import AVFoundation

/// Voice conversation with Zoya: press to speak, she transcribes (ru-RU),
/// answers via the same guarded backend, and reads the reply aloud. Turns join
/// the shared chat transcript so text and voice stay in one conversation.
@MainActor
final class ZoyaVoiceEngine: NSObject, ObservableObject {
    enum Phase: Equatable { case idle, listening, thinking, speaking, denied }
    @Published var phase: Phase = .idle
    @Published var transcript = ""
    @Published var lastReply = ""
    @Published var level: CGFloat = 0        // rough mic level for the orb

    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "ru-RU"))
    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private let synth = AVSpeechSynthesizer()
    weak var model: ZoyaChatModel?

    func requestAuth() {
        SFSpeechRecognizer.requestAuthorization { status in
            AVAudioApplication.requestRecordPermission { mic in
                Task { @MainActor in
                    self.phase = (status == .authorized && mic) ? .idle : .denied
                }
            }
        }
    }

    func toggle() {
        switch phase {
        case .listening: stopAndSend()
        case .idle:      startListening()
        default:         break
        }
    }

    func startListening() {
        guard phase == .idle || phase == .speaking else { return }
        synth.stopSpeaking(at: .immediate)
        transcript = ""
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .measurement, options: [.duckOthers, .defaultToSpeaker])
            try session.setActive(true, options: .notifyOthersOnDeactivation)

            let req = SFSpeechAudioBufferRecognitionRequest()
            req.shouldReportPartialResults = true
            request = req

            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            input.removeTap(onBus: 0)
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
                self?.request?.append(buffer)
                self?.updateLevel(buffer)
            }
            engine.prepare()
            try engine.start()
            phase = .listening

            task = recognizer?.recognitionTask(with: req) { [weak self] result, error in
                guard let self else { return }
                if let result { Task { @MainActor in self.transcript = result.bestTranscription.formattedString } }
                if error != nil { Task { @MainActor in self.teardownAudio() } }
            }
        } catch {
            phase = .idle
            teardownAudio()
        }
    }

    func stopAndSend() {
        guard phase == .listening else { return }
        teardownAudio()
        let text = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { phase = .idle; return }
        phase = .thinking
        Task {
            let reply = await model?.sendVoice(text)
            await MainActor.run {
                self.lastReply = reply ?? ""
                if let reply, !reply.isEmpty { self.speak(reply) } else { self.phase = .idle }
            }
        }
    }

    private func speak(_ text: String) {
        phase = .speaking
        try? AVAudioSession.sharedInstance().setCategory(.playback, options: [.duckOthers])
        let utter = AVSpeechUtterance(string: text)
        utter.voice = AVSpeechSynthesisVoice(language: "ru-RU")
        utter.rate = AVSpeechUtteranceDefaultSpeechRate
        synth.delegate = self
        synth.speak(utter)
    }

    private func updateLevel(_ buffer: AVAudioPCMBuffer) {
        guard let ch = buffer.floatChannelData?[0] else { return }
        let n = Int(buffer.frameLength)
        var sum: Float = 0
        for i in 0..<n { sum += ch[i] * ch[i] }
        let rms = n > 0 ? sqrt(sum / Float(n)) : 0
        let lvl = CGFloat(min(1, max(0, rms * 12)))
        Task { @MainActor in self.level = lvl }
    }

    private func teardownAudio() {
        engine.inputNode.removeTap(onBus: 0)
        if engine.isRunning { engine.stop() }
        request?.endAudio(); request = nil
        task?.cancel(); task = nil
        level = 0
    }

    func stopEverything() {
        teardownAudio()
        synth.stopSpeaking(at: .immediate)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        phase = .idle
    }
}

extension ZoyaVoiceEngine: AVSpeechSynthesizerDelegate {
    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) {
        Task { @MainActor in
            // Auto-resume listening for a natural back-and-forth.
            self.phase = .idle
            self.startListening()
        }
    }
}

struct ZoyaTalkView: View {
    @ObservedObject var model: ZoyaChatModel
    @Environment(\.dismiss) private var dismiss
    @StateObject private var voice = ZoyaVoiceEngine()

    var body: some View {
        VStack(spacing: 28) {
            HStack {
                Text(t("zoya.talkTitle", "Разговор с") + " " + model.assistantName)
                    .font(.title3.bold())
                Spacer()
                Button { voice.stopEverything(); dismiss() } label: {
                    Image(systemName: "xmark.circle.fill").font(.title2).foregroundStyle(.secondary)
                }
            }
            Spacer()

            TalkOrb(level: voice.level,
                    active: voice.phase == .listening || voice.phase == .speaking,
                    icon: talkIcon)

            Text(statusText).font(.headline).foregroundStyle(.secondary)
            if !voice.transcript.isEmpty {
                Text(voice.transcript).font(.body).multilineTextAlignment(.center)
                    .padding(.horizontal, 24).transition(.opacity)
            }
            Spacer()

            if voice.phase == .denied {
                Text(t("zoya.micDenied", "Разрешите доступ к микрофону и распознаванию речи в Настройках."))
                    .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
            } else {
                Button(action: voice.toggle) {
                    Image(systemName: voice.phase == .listening ? "stop.fill" : "mic.fill")
                        .font(.system(size: 30, weight: .bold)).foregroundStyle(.white)
                        .frame(width: 78, height: 78)
                        .background(voice.phase == .listening ? AnyShapeStyle(Color.red) : AnyShapeStyle(ZoyaTint.grad), in: Circle())
                        .shadow(color: ZoyaTint.violet.opacity(0.4), radius: 16, y: 6)
                }
                .disabled(voice.phase == .thinking || voice.phase == .speaking)
                .opacity(voice.phase == .thinking || voice.phase == .speaking ? 0.5 : 1)
            }
        }
        .padding(24)
        .background(Color(.systemBackground).ignoresSafeArea())
        .onAppear { voice.model = model; voice.requestAuth() }
        .onDisappear { voice.stopEverything() }
    }

    private var statusText: String {
        switch voice.phase {
        case .idle:      return t("zoya.tapToSpeak", "Нажмите и говорите")
        case .listening: return t("zoya.listening", "Слушаю…")
        case .thinking:  return t("zoya.thinking", "Думаю…")
        case .speaking:  return t("zoya.speaking", "Отвечаю…")
        case .denied:    return t("zoya.noAccess", "Нет доступа к микрофону")
        }
    }

    private var talkIcon: String {
        switch voice.phase {
        case .speaking:  return "waveform"
        case .thinking:  return "ellipsis"
        case .listening: return "mic.fill"
        default:         return "mic"
        }
    }
}

/// Reactive voice visualizer — breathing sound-wave rings + an audio-level-driven
/// core. No AI glyph; purely a "she's listening/speaking" indicator.
private struct TalkOrb: View {
    let level: CGFloat
    let active: Bool
    let icon: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var breathe = false

    var body: some View {
        ZStack {
            ForEach(0..<3, id: \.self) { i in
                Circle().stroke(ZoyaTint.violet.opacity(0.22), lineWidth: 2)
                    .frame(width: 150, height: 150)
                    .scaleEffect(breathe ? 1.7 : 0.85)
                    .opacity(breathe ? 0 : 0.5)
                    .animation(reduceMotion ? .default
                               : .easeOut(duration: 2.4).repeatForever(autoreverses: false).delay(Double(i) * 0.8),
                               value: breathe)
            }
            Circle().fill(ZoyaTint.grad.opacity(0.16))
                .frame(width: 200, height: 200)
                .scaleEffect(1 + (active ? level : 0) * 0.55)
            Circle().fill(ZoyaTint.grad)
                .frame(width: 128, height: 128)
                .scaleEffect(active ? 1 + level * 0.22 : 1.0)
                .shadow(color: ZoyaTint.violet.opacity(0.5), radius: 22, y: 8)
            Image(systemName: icon)
                .font(.system(size: 42, weight: .bold)).foregroundStyle(.white)
                .scaleEffect(active ? 1 + level * 0.15 : 1)
        }
        .frame(width: 260, height: 260)
        .animation(.easeOut(duration: 0.12), value: level)
        .onAppear { breathe = true }
    }
}
