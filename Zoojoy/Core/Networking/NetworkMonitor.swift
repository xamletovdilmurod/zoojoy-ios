import Foundation
import Network
import Combine

/// App-wide connectivity monitor. Publishes `isOnline` and fires `restored`
/// the moment the path transitions offline → online, so the chat can resend
/// any pending (not-failed) outbox uploads automatically — the user never has
/// to retry a send that failed only because the internet blinked.
@MainActor
final class NetworkMonitor: ObservableObject {
    static let shared = NetworkMonitor()

    @Published private(set) var isOnline = true
    /// Emits when connectivity is RESTORED (unsatisfied → satisfied).
    let restored = PassthroughSubject<Void, Never>()

    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "com.zoojoy.network.monitor")
    private var started = false

    private init() {}

    func start() {
        guard !started else { return }
        started = true
        monitor.pathUpdateHandler = { [weak self] path in
            let online = path.status == .satisfied
            Task { @MainActor in
                guard let self else { return }
                let was = self.isOnline
                self.isOnline = online
                if online && !was { self.restored.send() }
            }
        }
        monitor.start(queue: queue)
    }
}
