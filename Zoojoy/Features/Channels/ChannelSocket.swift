import Foundation

/// Real-time channel-broadcast socket. Mirrors `ChatSocket` / `UserSocket`
/// (reconnect backoff + 20s keepalive ping + AsyncStream) but joins one
/// channel's broadcast group:
///
///   wss://www.zoojoy.uz/ws/broadcasts/<slug>/?token=<access>
///
/// Server frames (see `broadcasts/consumers.py` ChannelBroadcastConsumer):
///   { "event": "post.new",     "data": <ChannelPost JSON> }
///   { "event": "post.updated", "data": <ChannelPost JSON> }
///   { "event": "post.deleted", "data": { "id": <Int> } }
///
/// The channel view-model consumes `events`; the 15s poll stays a fallback
/// for when the socket is down.
final class ChannelSocket {

    enum Event {
        case new(ChannelPost)
        case updated(ChannelPost)
        case deleted(Int)
    }

    private let slug: String
    private let tokens = TokenStore.shared
    private let session: URLSession

    private var task: URLSessionWebSocketTask?
    private var attempts = 0
    private var stopped = false
    private var reconnectWork: DispatchWorkItem?
    private var pingWork: DispatchWorkItem?

    private var continuation: AsyncStream<Event>.Continuation?
    let events: AsyncStream<Event>

    init(slug: String, session: URLSession = .shared) {
        self.slug = slug
        self.session = session
        var cont: AsyncStream<Event>.Continuation!
        self.events = AsyncStream { cont = $0 }
        self.continuation = cont
    }

    private func makeURL() -> URL? {
        guard let access = tokens.access, !access.isEmpty else { return nil }
        // WS stays on the Cloudflare host (the only vhost proxying /ws/ to
        // Daphne) even though the HTTP API uses the direct origin.
        let host = APIClient.wsHost
        let escapedSlug = slug.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? slug
        let escapedTok = access.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? access
        return URL(string: "wss://\(host)/ws/broadcasts/\(escapedSlug)/?token=\(escapedTok)")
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
        let decoder = APIClient.decoder

        switch event {
        case "post.new":
            guard let payload = envelope["data"] as? [String: Any],
                  let blob = try? JSONSerialization.data(withJSONObject: payload),
                  let post = try? decoder.decode(ChannelPost.self, from: blob) else { return }
            continuation?.yield(.new(post))

        case "post.updated":
            guard let payload = envelope["data"] as? [String: Any],
                  let blob = try? JSONSerialization.data(withJSONObject: payload),
                  let post = try? decoder.decode(ChannelPost.self, from: blob) else { return }
            continuation?.yield(.updated(post))

        case "post.deleted":
            guard let payload = envelope["data"] as? [String: Any],
                  let id = payload["id"] as? Int else { return }
            continuation?.yield(.deleted(id))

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
