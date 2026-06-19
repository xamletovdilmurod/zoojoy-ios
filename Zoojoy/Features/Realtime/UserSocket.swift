import Foundation

/// Per-user realtime socket. Mirrors `ChatSocket` (reconnect backoff + 20s
/// keepalive ping + AsyncStream) but connects to the user-wide stream:
///
///   wss://www.zoojoy.uz/ws/user/?token=<access>
///
/// Server frames (see chat/consumers.py UserConsumer):
///   { "event": "notification", "data": { "unread": <Int> } }
///   { "event": "conversation", "data": { "id": <Int> } }
///   { "event": "counts",       "data": { } }
final class UserSocket {

    enum Event {
        case notification(Int)   // total unread
        case conversation(Int)   // conversation id that updated
        case counts              // listings/requests changed
    }

    private let tokens = TokenStore.shared
    private let session: URLSession

    private var task: URLSessionWebSocketTask?
    private var attempts = 0
    private var stopped = false
    private var reconnectWork: DispatchWorkItem?
    private var pingWork: DispatchWorkItem?

    private var continuation: AsyncStream<Event>.Continuation?
    let events: AsyncStream<Event>

    init(session: URLSession = .shared) {
        self.session = session
        var cont: AsyncStream<Event>.Continuation!
        self.events = AsyncStream { cont = $0 }
        self.continuation = cont
    }

    private func makeURL() -> URL? {
        guard let access = tokens.access, !access.isEmpty else { return nil }
        // WS stays on the Cloudflare host (only vhost proxying /ws/ to Daphne).
        let host = APIClient.wsHost
        let escaped = access.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? access
        return URL(string: "wss://\(host)/ws/user/?token=\(escaped)")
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

    private func schedulePing() {
        pingWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.stopped, let task = self.task else { return }
            task.sendPing { [weak self] error in
                guard let self, !self.stopped else { return }
                if error != nil { self.scheduleReconnect() } else { self.schedulePing() }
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
        let payload = envelope["data"] as? [String: Any] ?? [:]
        switch event {
        case "notification":
            let unread = (payload["unread"] as? Int) ?? Int((payload["unread"] as? Double) ?? 0)
            continuation?.yield(.notification(unread))
        case "conversation":
            if let id = payload["id"] as? Int { continuation?.yield(.conversation(id)) }
        case "counts":
            continuation?.yield(.counts)
        default:
            break
        }
    }

    private func scheduleReconnect() {
        pingWork?.cancel(); pingWork = nil
        task?.cancel(with: .goingAway, reason: nil)
        task = nil
        guard !stopped, reconnectWork == nil else { return }
        attempts = min(attempts + 1, 4)
        let delay = min(pow(2.0, Double(attempts - 1)), 15)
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
        reconnectWork?.cancel(); reconnectWork = nil
        pingWork?.cancel(); pingWork = nil
        task?.cancel(with: .goingAway, reason: nil)
        task = nil
        continuation?.finish()
        continuation = nil
    }

    deinit { task?.cancel(with: .goingAway, reason: nil) }
}
