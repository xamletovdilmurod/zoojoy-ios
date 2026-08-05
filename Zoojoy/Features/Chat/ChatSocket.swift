import Foundation

/// Real-time chat socket. Mirrors `lib/useChatSocket.ts`:
///
///   wss://www.zoojoy.uz/ws/chat/<conversationId>/?token=<access>
///
/// Server frames (see `chat/consumers.py`):
///   { "event": "message.new",     "data": <Message JSON> }
///   { "event": "message.updated", "data": <partial Message JSON> }
///   { "event": "message.deleted", "data": { "id": <Int> } }
///
/// Reconnect uses the same exponential backoff as the RN client
/// (1s, 2s, 4s, 8s, capped 15s). Events surface through an `AsyncStream`
/// the conversation view-model consumes; polling stays the fallback when
/// the socket is down.
final class ChatSocket {

    enum Event {
        case new(Message)
        case updated(MessagePatch)
        case deleted(Int)
    }

    /// A partial message frame. `message.updated` may carry only
    /// `{id, reactions}` (a reaction change) — so everything but `id`
    /// is optional and the view-model MERGES it onto the existing row,
    /// matching the RN "merge, don't replace" rule that prevented the
    /// "Invalid Date" ghost bubble.
    struct MessagePatch: Decodable {
        let id: Int
        var text: String?
        var reactions: [Reaction]?
        var editedAt: Date?
        var isRead: Bool?
        var readAt: Date?
        var isDeleted: Bool?
        var locationLat: FlexibleDouble?
        var locationLon: FlexibleDouble?
        var locationUpdatedAt: Date?
        var locationLiveUntil: Date?
    }

    private let conversationId: Int
    private let tokens = TokenStore.shared
    private let session: URLSession

    private var task: URLSessionWebSocketTask?
    private var attempts = 0
    private var stopped = false
    private var reconnectWork: DispatchWorkItem?
    private var pingWork: DispatchWorkItem?

    private var continuation: AsyncStream<Event>.Continuation?
    /// The event stream — iterate it with `for await event in socket.events`.
    let events: AsyncStream<Event>

    init(conversationId: Int, session: URLSession = .shared) {
        self.conversationId = conversationId
        self.session = session
        var cont: AsyncStream<Event>.Continuation!
        self.events = AsyncStream { cont = $0 }
        self.continuation = cont
    }

    /// The exact WS URL this socket connects to (token appended).
    private func makeURL() -> URL? {
        guard let access = tokens.access, !access.isEmpty else { return nil }
        // WS lives on the Cloudflare host (the only vhost proxying /ws/ to
        // Daphne) even though the HTTP API now uses the direct origin.
        let host = APIClient.wsHost
        let escaped = access.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? access
        return URL(string: "wss://\(host)/ws/chat/\(conversationId)/?token=\(escaped)")
    }

    func connect() {
        stopped = false
        openSocket()
    }

    private func openSocket() {
        guard !stopped, let url = makeURL() else { return }
        let task = session.webSocketTask(with: url)
        self.task = task
        task.resume()
        receiveNext()
        schedulePing()
    }

    /// Keepalive: an idle WS can be dropped by the OS / a proxy without a
    /// `receive` failure ever surfacing, leaving a connected-but-dead socket
    /// and a frozen "real-time" chat. A periodic ping keeps the connection
    /// warm and, on failure, triggers the same reconnect path immediately —
    /// so the chat self-heals instead of silently going stale.
    private func schedulePing() {
        pingWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.stopped, let task = self.task else { return }
            task.sendPing { [weak self] error in
                guard let self, !self.stopped else { return }
                if error != nil {
                    self.scheduleReconnect()
                } else {
                    self.schedulePing()
                }
            }
        }
        pingWork = work
        DispatchQueue.global().asyncAfter(deadline: .now() + 20, execute: work)
    }

    private func receiveNext() {
        task?.receive { [weak self] result in
            guard let self else { return }
            switch result {
            case let .success(message):
                self.attempts = 0
                self.handle(message)
                self.receiveNext()
            case .failure:
                // Drop + schedule reconnect. URLSession surfaces a close
                // as a receive failure; we treat both the same.
                self.scheduleReconnect()
            }
        }
    }

    private func handle(_ message: URLSessionWebSocketTask.Message) {
        let data: Data
        switch message {
        case let .string(text): data = Data(text.utf8)
        case let .data(d): data = d
        @unknown default: return
        }
        guard let envelope = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let event = envelope["event"] as? String else { return }
        let decoder = APIClient.decoder

        switch event {
        case "message.new":
            guard let payload = envelope["data"] as? [String: Any],
                  payload["created_at"] != nil,  // skip half-baked frames (RN does the same)
                  let blob = try? JSONSerialization.data(withJSONObject: payload),
                  let msg = try? decoder.decode(Message.self, from: blob) else { return }
            // A multi-file send arrives as ONE frame carrying every part
            // (each with its own id + signed media), so it's expanded into a
            // `.new` per file — otherwise only the album's head shows up.
            for part in msg.albumFlattened { continuation?.yield(.new(part)) }

        case "message.updated":
            guard let payload = envelope["data"] as? [String: Any],
                  let blob = try? JSONSerialization.data(withJSONObject: payload),
                  let patch = try? decoder.decode(MessagePatch.self, from: blob) else { return }
            continuation?.yield(.updated(patch))

        case "message.deleted":
            guard let payload = envelope["data"] as? [String: Any],
                  let id = payload["id"] as? Int else { return }
            continuation?.yield(.deleted(id))

        default:
            break
        }
    }

    private func scheduleReconnect() {
        pingWork?.cancel()
        pingWork = nil
        // A ping failure and a receive failure can both land — collapse them
        // into a single pending reconnect so we don't open two sockets.
        task?.cancel(with: .goingAway, reason: nil)
        task = nil
        guard !stopped, reconnectWork == nil else { return }
        attempts = min(attempts + 1, 4)
        let delay = min(pow(2.0, Double(attempts - 1)), 15) // 1,2,4,8,15s
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.reconnectWork = nil
            self.openSocket()
        }
        reconnectWork = work
        DispatchQueue.global().asyncAfter(deadline: .now() + delay, execute: work)
    }

    func disconnect() {
        stopped = true
        reconnectWork?.cancel()
        reconnectWork = nil
        pingWork?.cancel()
        pingWork = nil
        task?.cancel(with: .goingAway, reason: nil)
        task = nil
        continuation?.finish()
        continuation = nil
    }

    deinit { task?.cancel(with: .goingAway, reason: nil) }
}
