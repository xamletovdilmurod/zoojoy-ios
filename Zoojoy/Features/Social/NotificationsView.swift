import SwiftUI

@MainActor
final class NotificationsViewModel: ObservableObject {
    @Published var page = NotificationPage()
    @Published var loading = false
    @Published var error: String?

    private let cacheKey = "notifications.inbox"

    func load() async {
        loading = true
        error = nil
        // Cache-then-fresh: paint the last-seen inbox instantly so the
        // bell never opens onto a blank screen, then refresh in place.
        if page.results.isEmpty, let cached: NotificationPage = ResponseCache.shared.object(for: cacheKey) {
            page = cached
        }
        do {
            page = try await NotificationsAPI.listCached(cacheKey: cacheKey)
            await markAllReadIfNeeded()
        } catch {
            if page.results.isEmpty { self.error = zjErrorMessage(error) }
        }
        loading = false
    }

    /// Silent background refresh for the 30s poll — no skeleton, no
    /// error surface; just swaps fresh data in if it arrives (RN
    /// `refetchInterval: 30_000`).
    func refresh() async {
        do {
            page = try await NotificationsAPI.listCached(cacheKey: cacheKey)
            await markAllReadIfNeeded()
        } catch {
            // Transient — keep whatever is on screen.
        }
    }

    /// Mark everything as read whenever the inbox shows unread rows —
    /// same UX as the RN inbox (Slack / WhatsApp pattern). Re-fires when
    /// the poll surfaces newly-arrived unread notifications.
    private func markAllReadIfNeeded() async {
        guard page.unreadCount > 0 else { return }
        _ = try? await NotificationsAPI.markRead(all: true)
        page.unreadCount = 0
        page.results = page.results.map { var n = $0; n.isRead = true; return n }
    }
}

/// Notifications inbox — opens from the bell icon. Lists everything the
/// backend pushed the user. Tapping a rich row (image and/or CTA
/// actions) opens the detail screen; other rows route to their context
/// (cross-domain) or show the body inline.
struct NotificationsView: View {
    @StateObject private var model = NotificationsViewModel()
    @State private var peeked: AppNotification?
    @State private var openConversationId: Int?
    @State private var openProfile = false

    var body: some View {
        NavigationStack {
            Group {
                if model.loading && model.page.results.isEmpty {
                    ScrollView {
                        SkeletonList(count: 6, style: .row)
                            .padding(.top, 8)
                    }
                } else if let error = model.error, model.page.results.isEmpty {
                    LoadFailureView(message: error) { Task { await model.load() } }
                } else if model.page.results.isEmpty {
                    emptyState
                } else {
                    List(model.page.results) { item in
                        rowLink(for: item)
                            .listRowInsets(.init(top: 6, leading: 12, bottom: 6, trailing: 12))
                    }
                    .listStyle(.plain)
                    .refreshable { await model.load() }
                }
            }
            .navigationTitle(t("notifications.title", "Уведомления"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    VStack(spacing: 1) {
                        Text(t("notifications.title", "Уведомления")).font(.headline)
                        Text("\(t("notifications.totalLabel", "Всего:")) \(model.page.total)")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
            .navigationDestination(item: $openConversationId) { id in
                ConversationView(conversationId: id)
            }
            .navigationDestination(isPresented: $openProfile) {
                ProfileView()
            }
        }
        .task { if model.page.results.isEmpty { await model.load() } }
        .task {
            // Poll every 30s while the inbox is on screen (RN
            // `refetchInterval: 30_000`); cancels automatically on exit.
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 30_000_000_000)
                if Task.isCancelled { break }
                await model.refresh()
            }
        }
        .alert(peeked?.title ?? "", isPresented: Binding(
            get: { peeked != nil },
            set: { if !$0 { peeked = nil } }
        )) {
            Button(t("common.close", "Закрыть"), role: .cancel) { peeked = nil }
        } message: {
            let body = peeked?.body ?? ""
            Text(body.isEmpty ? "—" : body)
        }
    }

    @ViewBuilder
    private func rowLink(for item: AppNotification) -> some View {
        if item.isRich {
            NavigationLink {
                NotificationDetailView(notificationId: item.id, preloaded: item)
            } label: {
                NotificationRow(item: item)
            }
            .buttonStyle(.plain)
            .swipeActions(edge: .trailing) {
                Button(t("notifications.preview", "Просмотр")) { peeked = item }.tint(.gray)
            }
        } else {
            Button {
                open(item)
            } label: {
                NotificationRow(item: item)
            }
            .buttonStyle(.plain)
            .swipeActions(edge: .trailing) {
                Button(t("notifications.preview", "Просмотр")) { peeked = item }.tint(.gray)
            }
        }
    }

    private func open(_ n: AppNotification) {
        if n.type == .chat, let convoId = n.conversationId {
            openConversationId = convoId
            return
        }
        if n.type == .application {
            openProfile = true
            return
        }
        if !n.body.isEmpty { peeked = n }
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label(t("notifications.empty", "Уведомлений пока нет"), systemImage: "bell.slash")
        } description: {
            Text(t("notifications.emptyDescription", "Здесь появятся новые сообщения, ответы по заявкам и важные новости."))
        }
    }
}

/// One inbox row — image/icon chip + title + body + first-action pill +
/// unread dot, on a tinted card when unread (RN list row).
private struct NotificationRow: View {
    let item: AppNotification

    private var tint: Color {
        switch item.type {
        case .chat:        return Color(red: 0x7C / 255, green: 0x5C / 255, blue: 0xFC / 255)
        case .application: return Color(red: 0x10 / 255, green: 0xB9 / 255, blue: 0x81 / 255)
        case .broadcast:   return SocPalette.coral
        case .system:      return Color(red: 0x8B / 255, green: 0x7E / 255, blue: 0x74 / 255)
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            leading
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(item.title)
                        .font(.subheadline.weight(.heavy))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if let created = item.createdAt {
                        Text(created.socTimeAgo)
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                }
                if !item.body.isEmpty {
                    Text(item.body)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                if let action = item.firstAction {
                    Text(action.label)
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(Capsule().fill(SocPalette.coral))
                        .lineLimit(1)
                        .padding(.top, 2)
                }
            }
            if !item.isRead {
                Circle().fill(tint).frame(width: 9, height: 9).padding(.top, 6)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(item.isRead ? Color.clear : tint.opacity(0.10))
        )
    }

    @ViewBuilder
    private var leading: some View {
        if let url = item.imageURL {
            AsyncImage(url: url) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                tint.opacity(0.13)
            }
            .frame(width: 56, height: 56)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        } else {
            ZStack {
                Circle().fill(tint.opacity(0.16))
                Image(systemName: item.type.symbol)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(tint)
            }
            .frame(width: 48, height: 48)
        }
    }
}
