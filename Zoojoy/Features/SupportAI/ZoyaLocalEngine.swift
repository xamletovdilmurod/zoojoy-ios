import Foundation

/// On-device Zoya brain: owns the model download + the llama engine, formats
/// ChatML prompts, and streams answers off the main thread. When the device is
/// too small to run a local model (`isSupported == false`) or the model isn't
/// loaded yet, the caller uses server Zoya instead.
@MainActor
final class ZoyaLocalEngine: ObservableObject {
    static let shared = ZoyaLocalEngine()

    let store = LocalModelStore()
    @Published private(set) var ready = false
    private var engine: LlamaEngine?
    private var preparing = false

    var isSupported: Bool { store.spec != nil }

    /// Load the model if it's already downloaded. Does NOT download — the user
    /// triggers the download explicitly via `download()`.
    func prepare() async {
        guard isSupported, engine == nil, store.isReady else { return }
        await loadEngine()
    }

    /// Download the model (with progress) then load it. Bound to the "Скачать ИИ" button.
    func download() async {
        guard isSupported, engine == nil, !preparing else { return }
        await store.ensureDownloaded()
        await loadEngine()
    }

    private func loadEngine() async {
        guard engine == nil, !preparing, store.isReady, let path = store.modelURL?.path else { return }
        preparing = true
        defer { preparing = false }
        let loaded = await Task.detached(priority: .userInitiated) { LlamaEngine(modelPath: path) }.value
        engine = loaded
        ready = (loaded != nil)
    }

    /// True once a query should be handled on-device. Anything about the user's
    /// own data, images, or human escalation is left to server Zoya.
    func canAnswerLocally(_ text: String) -> Bool {
        guard ready else { return false }
        let low = text.lowercased()
        let serverOnly = ["мои", "моё", "мои объявления", "заявк", "аккаунт", "удали", "жалоб",
                          "фото", "картинк", "изображени", "оператор", "человек", "поддержк живого",
                          "баг", "ошибк прилож", "hisobim", "mening"]
        return !serverOnly.contains { low.contains($0) }
    }

    /// Stream an answer. `onDelta` runs on the main actor per chunk. Returns the
    /// full text, or nil if there is no usable local model.
    func answer(_ userText: String,
                history: [(role: String, text: String)],
                maxTokens: Int = 400,
                onDelta: @escaping @MainActor (String) -> Void) async -> String? {
        guard let engine else { return nil }
        let prompt = Self.chatML(system: ZoyaPrompt.system, history: history, user: userText)
        return await Task.detached(priority: .userInitiated) { [engine] in
            var full = ""
            engine.generate(prompt: prompt, maxTokens: maxTokens) { chunk in
                full += chunk
                Task { @MainActor in onDelta(chunk) }
            }
            return full
        }.value
    }

    #if DEBUG
    /// Launch-time validation: with env ZOYA_SELFTEST=1, load the model and
    /// generate one answer, printing it so the wrapper can be verified from the
    /// console without driving the UI.
    func selfTestIfRequested() async {
        guard ProcessInfo.processInfo.environment["ZOYA_SELFTEST"] == "1" else { return }
        print("ZOYA_SELFTEST: supported=\(isSupported) downloaded=\(store.isReady) — preparing…")
        await prepare()
        guard ready else { print("ZOYA_SELFTEST: NOT READY state=\(store.state)"); return }
        print("ZOYA_SELFTEST: generating…")
        let out = await answer("Привет! В двух словах: как добавить питомца?", history: [], maxTokens: 40) { chunk in
            print("ZOYA_TOK|\(chunk)")
        }
        print("ZOYA_SELFTEST_OUT_START>>>\(out ?? "nil")<<<ZOYA_SELFTEST_OUT_END")
    }
    #endif

    private static func chatML(system: String,
                               history: [(role: String, text: String)],
                               user: String) -> String {
        var s = "<|im_start|>system\n\(system)<|im_end|>\n"
        for turn in history.suffix(6) {
            s += "<|im_start|>\(turn.role)\n\(turn.text)<|im_end|>\n"
        }
        s += "<|im_start|>user\n\(user)<|im_end|>\n<|im_start|>assistant\n"
        return s
    }
}
