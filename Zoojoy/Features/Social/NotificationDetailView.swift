import SwiftUI

@MainActor
final class NotificationDetailViewModel: ObservableObject {
    @Published var notification: AppNotification?
    @Published var loading = false
    @Published var error: String?

    private let id: Int

    init(id: Int, preloaded: AppNotification?) {
        self.id = id
        self.notification = preloaded
    }

    func load() async {
        loading = true
        error = nil
        do {
            let fresh = try await NotificationsAPI.get(id: id)
            notification = fresh
            await markReadIfNeeded(fresh)
        } catch {
            // Keep any preloaded row visible; only surface the error when
            // we have nothing to show.
            if notification == nil { self.error = zjErrorMessage(error) }
        }
        loading = false
    }

    /// Mark-as-read on open — opening the detail counts as having read
    /// the notification, even on a cold-start from a push tap.
    private func markReadIfNeeded(_ n: AppNotification) async {
        guard !n.isRead else { return }
        _ = try? await NotificationsAPI.markRead(ids: [n.id])
        notification?.isRead = true
    }
}

/// Rich notification detail — hero image, title + body, CTA-button
/// stack. Action URLs route in-app (zoojoy:// or /path) or open https
/// links in Safari.
struct NotificationDetailView: View {
    @StateObject private var model: NotificationDetailViewModel
    @Environment(\.openURL) private var openURL
    @State private var webLink: URL?

    init(notificationId: Int, preloaded: AppNotification? = nil) {
        _model = StateObject(wrappedValue: NotificationDetailViewModel(id: notificationId, preloaded: preloaded))
    }

    var body: some View {
        Group {
            if let n = model.notification {
                body(for: n)
            } else if model.loading {
                detailSkeleton
            } else {
                ContentUnavailableView {
                    Label(t("chat.failedLoad", "Не удалось загрузить"), systemImage: "exclamationmark.circle")
                } description: {
                    Text(model.error ?? t("notifications.detail.unavailable", "Уведомление недоступно."))
                }
            }
        }
        .zjScreen()
        .navigationTitle(t("notifications.detail.title", "Уведомление"))
        .navigationBarTitleDisplayMode(.inline)
        .inAppBrowser(url: $webLink)
        .task { await model.load() }
    }

    /// Cold-load skeleton — mirrors the detail layout (hero → title →
    /// body → action buttons) so real data swaps in without a shift.
    private var detailSkeleton: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                SkeletonBar(width: nil, height: 210, cornerRadius: 0)
                VStack(alignment: .leading, spacing: 10) {
                    SkeletonBar(width: 220, height: 24)
                    VStack(alignment: .leading, spacing: 8) {
                        SkeletonBar(height: 14)
                        SkeletonBar(height: 14)
                        SkeletonBar(width: 180, height: 14)
                    }
                    .padding(.top, 4)
                }
                .padding(.horizontal, 20)
                .padding(.top, 20)
                VStack(spacing: 10) {
                    SkeletonBar(width: nil, height: 52, cornerRadius: 16)
                    SkeletonBar(width: nil, height: 52, cornerRadius: 16)
                }
                .padding(.horizontal, 20)
                .padding(.top, 24)
            }
            .padding(.bottom, 32)
        }
        .shimmering()
    }

    private func body(for n: AppNotification) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let url = n.imageURL {
                    AsyncImage(url: url) { image in
                        image.resizable().scaledToFill()
                    } placeholder: {
                        Color.zjElevated
                    }
                    .frame(maxWidth: .infinity)
                    .aspectRatio(16.0 / 9.0, contentMode: .fit)
                    .clipped()
                }

                VStack(alignment: .leading, spacing: 10) {
                    Text(n.title)
                        .font(.title2.weight(.bold))
                    if !n.body.isEmpty {
                        Text(n.body)
                            .font(.body)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 20)

                if let actions = n.actions, !actions.isEmpty {
                    VStack(spacing: 10) {
                        ForEach(actions) { action in
                            actionButton(action)
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 24)
                }
            }
            .padding(.bottom, 32)
        }
    }

    @ViewBuilder
    private func actionButton(_ action: NotificationAction) -> some View {
        let primary = action.primary ?? false
        Button {
            handle(action)
        } label: {
            Text(action.label)
                .font(.headline)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .foregroundStyle(primary ? .white : SocPalette.coral)
                .background(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(primary ? SocPalette.coral : Color.clear)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(SocPalette.coral, lineWidth: primary ? 0 : 1.5)
                )
        }
        .buttonStyle(.plain)
    }

    private func handle(_ action: NotificationAction) {
        let url = action.url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !url.isEmpty else { return }
        // Internal deep-links (`zoojoy://path` or `/path`) have no native
        // route table here yet, so open the equivalent web page in-app so
        // the button always lands somewhere meaningful.
        if url.hasPrefix("zoojoy://") {
            let path = String(url.dropFirst("zoojoy://".count))
            webLink = URL(string: "https://www.zoojoy.uz/\(path.hasPrefix("/") ? String(path.dropFirst()) : path)")
            return
        }
        if url.hasPrefix("/") {
            webLink = URL(string: "https://www.zoojoy.uz\(url)")
            return
        }
        if let external = URL(string: url) { openURL(external) }
    }
}
