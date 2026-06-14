import SwiftUI

@MainActor
final class ChannelSubscribersViewModel: ObservableObject {
    let slug: String
    @Published var subscribers: [ChannelSubscriber] = []
    @Published var loading = false
    @Published var error: String?

    init(slug: String) { self.slug = slug }

    func load() async {
        loading = true
        error = nil
        do {
            subscribers = try await ChannelsAPI.fetchChannelSubscribers(slug: slug)
        } catch {
            self.error = zjErrorMessage(error)
        }
        loading = false
    }
}

/// Channel subscribers list. The owner is shown first with a "ВЛАДЕЛЕЦ"
/// badge, followed by the rest of the subscribers.
struct ChannelSubscribersView: View {
    let slug: String
    @StateObject private var model: ChannelSubscribersViewModel

    init(slug: String) {
        self.slug = slug
        _model = StateObject(wrappedValue: ChannelSubscribersViewModel(slug: slug))
    }

    var body: some View {
        Group {
            if model.loading && model.subscribers.isEmpty {
                ProgressView("Загрузка…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let error = model.error, model.subscribers.isEmpty {
                LoadFailureView(message: error) { Task { await model.load() } }
            } else if model.subscribers.isEmpty {
                ContentUnavailableView("Пока никто не подписан",
                                       systemImage: "person.2",
                                       description: nil)
            } else {
                List(model.subscribers) { sub in
                    SubscriberRow(subscriber: sub)
                }
                .listStyle(.plain)
                .refreshable { await model.load() }
            }
        }
        .navigationTitle("Подписчики")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !model.subscribers.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Text("\(model.subscribers.count)").foregroundStyle(.secondary)
                }
            }
        }
        .task { if model.subscribers.isEmpty { await model.load() } }
    }
}

struct SubscriberRow: View {
    let subscriber: ChannelSubscriber

    var body: some View {
        HStack(spacing: 12) {
            avatar
                .frame(width: 46, height: 46)
                .clipShape(Circle())

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(subscriber.name)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    if let emoji = subscriber.emojiStatus, !emoji.isEmpty,
                       subscriber.emojiStatusIcon?.iconURL == nil {
                        Text(emoji).font(.subheadline)
                    }
                    if subscriber.hasVerifiedTick {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.caption2)
                            .foregroundStyle(.tint)
                    }
                    if subscriber.isOwner {
                        Text("ВЛАДЕЛЕЦ")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(Color(red: 1.0, green: 0.42, blue: 0.42))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Color(red: 1.0, green: 0.42, blue: 0.42).opacity(0.18), in: Capsule())
                    }
                }
                Text("@\(subscriber.username)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()
            Image(systemName: "chevron.right")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private var avatar: some View {
        if let url = subscriber.avatarURL {
            AsyncImage(url: url) { image in
                image.resizable().scaledToFill()
            } placeholder: { fallback }
        } else {
            fallback
        }
    }

    private var fallback: some View {
        ZStack {
            Color(red: 1.0, green: 0.55, blue: 0.38)
            Text(String(subscriber.name.prefix(1)).uppercased())
                .font(.headline)
                .foregroundStyle(.white)
        }
    }
}
