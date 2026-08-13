import SwiftUI

/// App-wide realtime hub. Owns the per-user websocket and republishes its
/// events as observable state the UI binds to: the notification bell badge,
/// a chat-list "something changed" tick, and a profile-counts tick. Connect
/// on sign-in, disconnect on logout.
@MainActor
final class RealtimeStore: ObservableObject {
    static let shared = RealtimeStore()
    private init() {}

    /// Total unread notifications — drives the header bell badge live.
    @Published var unreadNotifications = 0
    /// Total unread chat messages across every conversation — drives the
    /// Чаты tab-bar badge live. Seeded from the conversation-list fetch on
    /// connect and refreshed whenever a conversation bump arrives.
    @Published var chatUnread = 0
    /// Bumped whenever any conversation gets a new message — the chat list
    /// observes this and refreshes (bump + unread) without polling.
    @Published private(set) var conversationTick = 0
    /// Bumped when the user's listings/requests change — profile re-fetches.
    @Published private(set) var countsTick = 0

    private var socket: UserSocket?
    private var consumeTask: Task<Void, Never>?

    /// Idempotent: opens the socket and starts consuming its events. Safe to
    /// call repeatedly (e.g. on every sign-in path) — a live socket is reused.
    func connect() {
        guard socket == nil else { return }
        let socket = UserSocket()
        self.socket = socket
        socket.connect()
        refreshChatUnread()
        consumeTask = Task { [weak self] in
            for await event in socket.events {
                guard let self else { break }
                switch event {
                case let .notification(n): self.unreadNotifications = n
                case .conversation:
                    self.conversationTick &+= 1
                    self.refreshChatUnread()
                case .counts:              self.countsTick &+= 1
                }
            }
        }
    }

    func disconnect() {
        consumeTask?.cancel(); consumeTask = nil
        socket?.disconnect(); socket = nil
        unreadNotifications = 0
        chatUnread = 0
    }

    /// Seed the badge from the initial REST fetch so it's correct immediately,
    /// before the first socket event arrives.
    func seedUnread(_ n: Int) { unreadNotifications = n }

    /// Publish the Чаты tab-bar unread total. Idempotent — only republishes
    /// on an actual change so a 10s poll can't churn the tab shell.
    func setChatUnread(_ n: Int) { if chatUnread != n { chatUnread = n } }

    /// Pull the conversation list and sum its per-conversation unread counts
    /// into `chatUnread`, so the Чаты tab badge is correct even before the
    /// chat list is ever opened (cold launch) and stays live off-tab.
    func refreshChatUnread() {
        Task { [weak self] in
            guard let convos = try? await ChatAPI.listConversations() else { return }
            self?.setChatUnread(convos.reduce(0) { $0 + $1.unreadCount })
        }
    }
}
