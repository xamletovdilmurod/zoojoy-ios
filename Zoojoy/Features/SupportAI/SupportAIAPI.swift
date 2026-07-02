import Foundation

/// Talks to `POST /api/v1/support/ai/message/` — the guarded local-Ollama
/// assistant (Zoya). Rides the shared `APIClient.shared` for JWT auth.
enum SupportAIAPI {
    private static var api: APIClient { .shared }

    struct Turn: Codable, Equatable {
        let role: String        // "user" | "assistant"
        let content: String
    }

    private struct Body: Encodable {
        let message: String
        let history: [Turn]
        let image: String?   // optional base64 (no data: prefix) for vision analysis
    }

    struct Reply: Decodable {
        let reply: String?
        let actions: [String]?
        let assistant: String?
        let detail: String?     // set on error responses (429/503/400)
    }

    /// Send one user turn plus recent history (+ optional base64 image); returns Zoya's reply.
    static func send(_ message: String, history: [Turn], image: String? = nil) async throws -> Reply {
        try await api.request("support/ai/message/",
                              method: .post,
                              body: Body(message: message, history: Array(history.suffix(10)), image: image))
    }

    enum StreamEvent {
        case delta(String)
        case status(String)
        case done
        case failure(String)
    }

    private struct StreamChunk: Decodable {
        let delta: String?
        let status: String?
        let done: Bool?
        let error: String?
    }

    /// Live-typing variant: yields reply tokens as Zoya writes them (SSE).
    static func stream(_ message: String, history: [Turn], image: String? = nil) -> AsyncThrowingStream<StreamEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                var req = URLRequest(url: APIClient.baseURL.appendingPathComponent("support/ai/stream/"))
                req.httpMethod = "POST"
                req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                if let header = TokenStore.shared.bearerHeader() {
                    req.setValue(header, forHTTPHeaderField: "Authorization")
                }
                req.timeoutInterval = 300
                let enc = JSONEncoder(); enc.keyEncodingStrategy = .convertToSnakeCase
                req.httpBody = try? enc.encode(Body(message: message, history: Array(history.suffix(10)), image: image))
                do {
                    let (bytes, resp) = try await URLSession.shared.bytes(for: req)
                    guard (resp as? HTTPURLResponse)?.statusCode == 200 else {
                        throw URLError(.badServerResponse)
                    }
                    let dec = JSONDecoder(); dec.keyDecodingStrategy = .convertFromSnakeCase
                    for try await line in bytes.lines {
                        guard line.hasPrefix("data: "),
                              let data = line.dropFirst(6).data(using: .utf8),
                              let chunk = try? dec.decode(StreamChunk.self, from: data) else { continue }
                        if let d = chunk.delta { continuation.yield(.delta(d)) }
                        if let s = chunk.status { continuation.yield(.status(s)) }
                        if let e = chunk.error { continuation.yield(.failure(e)) }
                        if chunk.done == true { continuation.yield(.done) }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
