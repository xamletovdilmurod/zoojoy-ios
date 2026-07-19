import SwiftUI
import Speech
import AVFoundation

/// Hands-free voice conversation with Zoya — like ChatGPT/Gemini voice mode.
/// Tap ONCE to start; she then listens continuously, auto-detects when you
/// stop talking (endpointing), thinks, and reads the reply aloud — then listens
/// again automatically. You can interrupt her while she's speaking (or thinking)
/// just by talking (barge-in). Acoustic echo cancellation keeps her own voice
/// from triggering that. Turns join the shared chat transcript.
@MainActor
final class ZoyaVoiceEngine: NSObject, ObservableObject {
    enum Phase: Equatable { case idle, listening, thinking, speaking, denied }
    @Published var phase: Phase = .idle
    @Published var transcript = ""
    @Published var lastReply = ""
    @Published var level: CGFloat = 0        // rough mic level for the orb
    @Published var sessionActive = false

    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "ru-RU"))
    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private let synth = AVSpeechSynthesizer()
    private var sendTask: Task<Void, Never>?
    weak var model: ZoyaChatModel?

    // Tuning
    private let endpointSilence: TimeInterval = 1.1   // pause that ends your turn
    private let bargeThreshold: CGFloat = 0.16        // mic level that counts as "you started talking"
    private let bargeStreakNeeded = 6                 // consecutive loud buffers → barge-in (debounce)

    private var endpoint: DispatchWorkItem?
    private var heardSpeech = false
    private var loudStreak = 0
    /// Streaming speech bookkeeping: utterances still queued/being spoken and
    /// whether the reply stream has finished producing sentences.
    private var pendingUtterances = 0
    private var streamDone = false

    func requestAuth() {
        SFSpeechRecognizer.requestAuthorization { status in
            AVAudioApplication.requestRecordPermission { mic in
                Task { @MainActor in
                    if status != .authorized || !mic { self.phase = .denied }
                }
            }
        }
    }

    /// Single entry point for the one button: start or end the whole conversation.
    func toggleSession() {
        if sessionActive { endSession() } else { startSession() }
    }

    private func startSession() {
        guard phase != .denied else { return }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .voiceChat,
                                    options: [.defaultToSpeaker, .allowBluetooth, .duckOthers])
            try session.setActive(true, options: .notifyOthersOnDeactivation)

            let input = engine.inputNode
            // Acoustic echo cancellation: cancels Zoya's own TTS from the mic so
            // her voice never trips barge-in while she's speaking.
            try? input.setVoiceProcessingEnabled(true)
            let format = input.outputFormat(forBus: 0)
            input.removeTap(onBus: 0)
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
                guard let self else { return }
                self.request?.append(buffer)
                let lvl = Self.rms(buffer)
                Task { @MainActor in self.ingestLevel(lvl) }
            }
            engine.prepare()
            try engine.start()
            sessionActive = true
            beginListening()
        } catch {
            endSession()
        }
    }

    /// Open the mic for one turn. Recognition runs until you pause (endpoint) or
    /// send a final result; the audio engine itself keeps running across turns.
    private func beginListening() {
        guard sessionActive else { return }
        stopRecognition()
        transcript = ""
        heardSpeech = false
        loudStreak = 0
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        if #available(iOS 16.0, *) { req.addsPunctuation = true }
        request = req
        phase = .listening
        task = recognizer?.recognitionTask(with: req) { [weak self] result, error in
            guard let self else { return }
            if let result {
                let text = result.bestTranscription.formattedString
                Task { @MainActor in self.onPartial(text, isFinal: result.isFinal) }
            }
            if error != nil {
                Task { @MainActor in if self.phase == .listening { self.beginListening() } }
            }
        }
    }

    private func onPartial(_ text: String, isFinal: Bool) {
        guard phase == .listening else { return }
        transcript = text
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.count >= 2 { heardSpeech = true }
        if isFinal {
            finalizeTurn()
        } else if heardSpeech {
            // Reset the silence countdown; when partials stop arriving for
            // `endpointSilence`, the turn ends and we send.
            armEndpoint()
        }
    }

    private func armEndpoint() {
        endpoint?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.finalizeTurn() }
        endpoint = work
        DispatchQueue.main.asyncAfter(deadline: .now() + endpointSilence, execute: work)
    }

    /// End of the user's turn → stream the reply, SPEAKING each finished
    /// sentence immediately (first audio in seconds instead of waiting the
    /// whole answer).
    private func finalizeTurn() {
        guard phase == .listening, sessionActive else { return }
        endpoint?.cancel(); endpoint = nil
        let text = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        stopRecognition()
        guard heardSpeech, text.count >= 2 else { beginListening(); return }
        phase = .thinking
        pendingUtterances = 0
        streamDone = false
        sendTask?.cancel()
        sendTask = Task { [weak self] in
            let reply = await self?.model?.streamVoice(text) { chunk in
                Task { @MainActor in self?.enqueueSpeech(chunk) }
            }
            await MainActor.run {
                guard let self, self.sessionActive else { return }
                self.streamDone = true
                self.lastReply = reply ?? ""
                // Nothing was ever spoken (empty/failed reply) → just listen again.
                if self.pendingUtterances == 0, self.phase != .speaking || reply?.isEmpty != false {
                    self.beginListening()
                }
            }
        }
    }

    /// Queue one sentence on the synthesizer (it plays them back to back).
    private func enqueueSpeech(_ text: String) {
        guard sessionActive, !text.isEmpty else { return }
        phase = .speaking
        loudStreak = 0
        pendingUtterances += 1
        let utter = AVSpeechUtterance(string: text)
        utter.voice = AVSpeechSynthesisVoice(language: "ru-RU")
        utter.rate = AVSpeechUtteranceDefaultSpeechRate
        synth.delegate = self
        synth.speak(utter)
    }

    /// The user started talking over Zoya (or over the "thinking" wait): stop
    /// her, drop the in-flight reply, and listen fresh.
    private func bargeIn() {
        guard phase == .speaking || phase == .thinking else { return }
        sendTask?.cancel(); sendTask = nil
        pendingUtterances = 0
        streamDone = true
        synth.stopSpeaking(at: .immediate)
        beginListening()
    }

    @MainActor private func ingestLevel(_ lvl: CGFloat) {
        level = lvl
        if phase == .speaking || phase == .thinking {
            loudStreak = lvl > bargeThreshold ? loudStreak + 1 : 0
            if loudStreak >= bargeStreakNeeded { loudStreak = 0; bargeIn() }
        } else {
            loudStreak = 0
        }
    }

    private static func rms(_ buffer: AVAudioPCMBuffer) -> CGFloat {
        guard let ch = buffer.floatChannelData?[0] else { return 0 }
        let n = Int(buffer.frameLength)
        guard n > 0 else { return 0 }
        var sum: Float = 0
        for i in 0..<n { sum += ch[i] * ch[i] }
        return CGFloat(min(1, max(0, sqrt(sum / Float(n)) * 12)))
    }

    private func stopRecognition() {
        endpoint?.cancel(); endpoint = nil
        request?.endAudio(); request = nil
        task?.cancel(); task = nil
    }

    func endSession() {
        sessionActive = false
        sendTask?.cancel(); sendTask = nil
        stopRecognition()
        synth.stopSpeaking(at: .immediate)
        engine.inputNode.removeTap(onBus: 0)
        if engine.isRunning { engine.stop() }
        try? engine.inputNode.setVoiceProcessingEnabled(false)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        level = 0
        transcript = ""
        if phase != .denied { phase = .idle }
    }
}

extension ZoyaVoiceEngine: AVSpeechSynthesizerDelegate {
    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) {
        Task { @MainActor in
            // Sentences queue up while the reply streams; only when the LAST
            // one finishes (and the stream has ended) does the mic reopen.
            self.pendingUtterances = max(0, self.pendingUtterances - 1)
            if self.pendingUtterances == 0, self.streamDone,
               self.sessionActive, self.phase == .speaking {
                self.beginListening()
            }
        }
    }
}

struct ZoyaTalkView: View {
    @ObservedObject var model: ZoyaChatModel
    @Environment(\.dismiss) private var dismiss
    @StateObject private var voice = ZoyaVoiceEngine()

    var body: some View {
        VStack(spacing: 26) {
            HStack {
                Text(t("zoya.talkTitle", "Разговор с") + " " + model.assistantName)
                    .font(.title3.bold())
                Spacer()
                Button { voice.endSession(); dismiss() } label: {
                    Image(systemName: "xmark.circle.fill").font(.title2).foregroundStyle(.secondary)
                }
            }
            Spacer()

            TalkOrb(level: voice.level,
                    active: voice.phase == .listening || voice.phase == .speaking,
                    icon: talkIcon)

            VStack(spacing: 6) {
                Text(statusText).font(.headline).foregroundStyle(.secondary)
                if voice.phase == .speaking || voice.phase == .thinking {
                    Text(t("zoya.talkInterruptHint", "Говорите, чтобы перебить"))
                        .font(.caption).foregroundStyle(.tertiary)
                }
            }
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
                Button(action: voice.toggleSession) {
                    Image(systemName: voice.sessionActive ? "xmark" : "mic.fill")
                        .font(.system(size: 30, weight: .bold)).foregroundStyle(.white)
                        .frame(width: 78, height: 78)
                        .background(voice.sessionActive ? AnyShapeStyle(Color.red) : AnyShapeStyle(ZoyaTint.grad), in: Circle())
                        .shadow(color: ZoyaTint.violet.opacity(0.4), radius: 16, y: 6)
                }
                .accessibilityLabel(voice.sessionActive ? t("zoya.endTalk", "Завершить разговор")
                                                        : t("zoya.startTalk", "Начать разговор"))
            }
        }
        .padding(24)
        .background(Color(.systemBackground).ignoresSafeArea())
        .animation(.easeInOut(duration: 0.2), value: voice.phase)
        .onAppear { voice.model = model; voice.requestAuth() }
        .task { await ZoyaLocalEngine.shared.prepare() }
        .onDisappear { voice.endSession() }
    }

    private var statusText: String {
        switch voice.phase {
        case .idle:      return t("zoya.tapToStart", "Нажмите, чтобы начать разговор")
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
