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
}
