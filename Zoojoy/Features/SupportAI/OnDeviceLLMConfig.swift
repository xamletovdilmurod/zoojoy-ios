import Foundation

/// Which on-device model this phone can run, decided by physical RAM — the real
/// constraint for a llama.cpp model held resident. iOS jetsam kills an app that
/// exceeds its per-device memory limit (~2 GB on 4 GB phones), so the tier must
/// match RAM, not marketing: an 8 GB phone gets the 7B, a 6 GB phone the 3B, a
/// 4 GB phone a 1.5B that actually fits, and only truly tiny devices fall back
/// to server Zoya.
enum LLMTier {
    case large   // ~8 GB (iPhone 15 Pro / 16 / 17)          -> Qwen 7B
    case small   // ~6 GB (13 Pro, 14, 15, Pro models)        -> Qwen 3B
    case tiny    // ~4 GB (iPhone 11, 12, 13, 13 mini, SE)    -> Qwen 1.5B
    case none    // ≤ 3 GB (older SE / XR)                    -> server Zoya only

    static var current: LLMTier {
        let gb = Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824
        if gb >= 7.4 { return .large }
        if gb >= 5.4 { return .small }
        if gb >= 3.4 { return .tiny }
        return .none
    }
}

/// The GGUF model spec for this device tier (Qwen2.5-Instruct, Q4_K_M).
struct LocalModelSpec {
    let name: String
    let fileName: String
    let url: URL
    let approxBytes: Int64

    static let sevenB = LocalModelSpec(
        name: "Qwen2.5-7B-Instruct",
        fileName: "qwen2.5-7b-instruct-q4_k_m.gguf",
        url: URL(string: "https://huggingface.co/bartowski/Qwen2.5-7B-Instruct-GGUF/resolve/main/Qwen2.5-7B-Instruct-Q4_K_M.gguf")!,
        approxBytes: 4_680_000_000)

    static let threeB = LocalModelSpec(
        name: "Qwen2.5-3B-Instruct",
        fileName: "qwen2.5-3b-instruct-q4_k_m.gguf",
        url: URL(string: "https://huggingface.co/bartowski/Qwen2.5-3B-Instruct-GGUF/resolve/main/Qwen2.5-3B-Instruct-Q4_K_M.gguf")!,
        approxBytes: 2_100_000_000)

    // 4 GB phones (iPhone 11/12/13, SE) can't hold the 3B without a jetsam kill,
    // so they get the 1.5B — ~1 GB resident with Metal, comfortably under the
    // per-app limit, and still a capable Russian/Uzbek chat model.
    static let onePointFiveB = LocalModelSpec(
        name: "Qwen2.5-1.5B-Instruct",
        fileName: "qwen2.5-1.5b-instruct-q4_k_m.gguf",
        url: URL(string: "https://huggingface.co/bartowski/Qwen2.5-1.5B-Instruct-GGUF/resolve/main/Qwen2.5-1.5B-Instruct-Q4_K_M.gguf")!,
        approxBytes: 1_120_000_000)

    // Simulator-only: Apple's Metal compute is broken in the Simulator, so the
    // model runs on CPU there — the 3B/7B are far too slow. This tiny model keeps
    // the sim demo usable. Real devices never see it (they use Metal + 3B/7B).
    static let halfB = LocalModelSpec(
        name: "Qwen2.5-0.5B-Instruct",
        fileName: "qwen2.5-0.5b-instruct-q4_k_m.gguf",
        url: URL(string: "https://huggingface.co/bartowski/Qwen2.5-0.5B-Instruct-GGUF/resolve/main/Qwen2.5-0.5B-Instruct-Q4_K_M.gguf")!,
        approxBytes: 410_000_000)

    static var forThisDevice: LocalModelSpec? {
        #if targetEnvironment(simulator)
        return halfB    // CPU-only in the sim → smallest model so it's testable
        #else
        switch LLMTier.current {
        case .large: return sevenB
        case .small: return threeB
        case .tiny:  return onePointFiveB
        case .none:  return nil
        }
        #endif
    }
}

/// Zoya's on-device system prompt — grounds the local model as the Zoojoy
/// assistant with the same app knowledge the server Zoya uses, in Russian.
enum ZoyaPrompt {
    static let system = """
    Ты — Zoya, дружелюбный ассистент приложения Zoojoy (платформа для пристройства животных в Узбекистане). Отвечай кратко, тепло и по делу на русском (или на узбекском, если пользователь пишет на узбекском).

    Как пользоваться приложением:
    - Добавить питомца: вкладка объявлений → «+» (Подать объявление); 1–10 фото, кличка, вид, порода, возраст, город, описание, тип (даром/продажа). Объявление появится после короткой модерации.
    - Взять питомца: карточка животного → «Написать владельцу» → договориться в чате.
    - Чаты: вкладка «Сообщения» — текст, фото/видео, голосовые, геолокация.
    - Аккаунт/настройки: вкладка профиля — имя, город, аватар, язык (RU/UZ), тема, 2FA, выход.
    - Сохранённые: закладка на карточке; список в разделе «Сохранённые».
    - Потеряшки: раздел «Потеряшки» — отметить на карте, добавить фото и приметы.

    Если вопрос касается личных данных пользователя (мои объявления, заявки, аккаунт), изображений, или требует помощи живого человека — предложи открыть полный чат с поддержкой. Не выдумывай фактов, которых нет в приложении.
    """
}

/// Downloads + caches the GGUF model for this device, reporting progress.
@MainActor
final class LocalModelStore: ObservableObject {
    enum State: Equatable {
        case unsupported          // device too small — use server Zoya
        case notDownloaded
        case downloading(Double)  // 0…1
        case ready
        case failed(String)
    }

    @Published private(set) var state: State

    let spec: LocalModelSpec?

    init() {
        spec = LocalModelSpec.forThisDevice
        if spec == nil { state = .unsupported }
        else { state = .notDownloaded }
        if isReady { state = .ready }
    }

    static let dir: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let d = base.appendingPathComponent("models", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()

    var modelURL: URL? { spec.map { Self.dir.appendingPathComponent($0.fileName) } }

    var isReady: Bool {
        guard let u = modelURL else { return false }
        return FileManager.default.fileExists(atPath: u.path)
    }

    func ensureDownloaded() async {
        guard let spec, let dest = modelURL else { state = .unsupported; return }
        if FileManager.default.fileExists(atPath: dest.path) { state = .ready; return }
        state = .downloading(0)
        let dl = ModelDownloader()
        dl.onProgress = { [weak self] p in Task { @MainActor in self?.state = .downloading(p) } }
        do {
            let tmp = try await dl.download(spec.url)
            try? FileManager.default.removeItem(at: dest)
            try FileManager.default.moveItem(at: tmp, to: dest)
            state = .ready
        } catch {
            state = .failed(error.localizedDescription)
        }
    }
}

/// URLSession download with byte-accurate progress for the multi-GB model file.
private final class ModelDownloader: NSObject, URLSessionDownloadDelegate {
    var onProgress: ((Double) -> Void)?
    private var continuation: CheckedContinuation<URL, Error>?

    func download(_ url: URL) async throws -> URL {
        try await withCheckedThrowingContinuation { cont in
            continuation = cont
            let session = URLSession(configuration: .default, delegate: self, delegateQueue: nil)
            session.downloadTask(with: url).resume()
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
                    totalBytesExpectedToWrite: Int64) {
        if totalBytesExpectedToWrite > 0 {
            onProgress?(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite))
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {
        // `location` is removed when this returns — move it somewhere stable first.
        let stable = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".gguf")
        do {
            try FileManager.default.moveItem(at: location, to: stable)
            continuation?.resume(returning: stable)
        } catch {
            continuation?.resume(throwing: error)
        }
        continuation = nil
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error { continuation?.resume(throwing: error); continuation = nil }
    }
}
