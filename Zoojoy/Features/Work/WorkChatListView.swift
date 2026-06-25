import SwiftUI

@MainActor
final class WorkChatViewModel: ObservableObject {
    @Published var channels: [Conversation] = []
    @Published var loading = false
    @Published var error: String?

    private let cacheKey = "work.channels"

    func load() async {
        if channels.isEmpty,
           let cached: [Conversation] = ResponseCache.shared.list(for: cacheKey) {
            channels = cached.filter { $0.isStaffChannel }
        }
        if channels.isEmpty { loading = true }
        error = nil
        do {
            channels = try await WorkAPI.staffChannels(cacheKey: cacheKey)
        } catch {
            if channels.isEmpty { self.error = (error as? APIError)?.errorDescription ?? error.localizedDescription }
        }
        loading = false
    }
}

/// Staff group channels for the Работа mini-app — reuses the chat infra
/// (opens the normal ConversationView) but lives only here.
struct WorkChatListView: View {
    @StateObject private var model = WorkChatViewModel()
    @StateObject private var nav = WorkNavLock()
    @State private var showComposer = false

    var body: some View {
      NavigationStack(path: $nav.path) {
        ScrollView {
            if model.loading && model.channels.isEmpty {
                SkeletonList().padding(.horizontal, 16).padding(.top, 12)
            } else if let e = model.error, model.channels.isEmpty {
                LoadFailureView(message: e) { Task { await model.load() } }.padding(.top, 60)
            } else if model.channels.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "bubble.left.and.bubble.right").font(.system(size: 38)).foregroundStyle(.secondary)
                    Text(t("work.noChannels", "Нет рабочих чатов"))
                        .font(.subheadline).foregroundStyle(.secondary)
                    Button { showComposer = true } label: {
                        Label(t("work.newChannel", "Создать чат"), systemImage: "plus")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(WorkPalette.coral)
                    }.padding(.top, 4)
                }
                .frame(maxWidth: .infinity).padding(.top, 60)
            } else {
                LazyVStack(spacing: 10) {
                    ForEach(model.channels) { ch in
                        Button { nav.push(ch) } label: { channelRow(ch) }
                            .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16).padding(.vertical, 12)
            }
        }
        .zjScreen()
        .navigationTitle(t("work.chat", "Рабочие чаты"))
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { showComposer = true } label: { Image(systemName: "square.and.pencil") }
            }
        }
        .sheet(isPresented: $showComposer) {
            WorkChannelComposerView { Task { await model.load() } }
        }
        .navigationDestination(for: Conversation.self) { ch in
            // Native push (list slides left, chat slides in from the right, edge
            // swipe-back) + hide the tab bar so the chat floats over the menu —
            // exactly like the main Zoojoy app. Works now that the shell is a
            // real TabView (this modifier was a no-op under the old custom bar).
            ConversationView(conversationId: ch.id, seed: ch)
                .toolbar(.hidden, for: .tabBar)
        }
        .refreshable { await model.load() }
        .task { await model.load() }
        .workCloseToolbar()
      }
    }

    private func channelRow(_ ch: Conversation) -> some View {
        HStack(spacing: 12) {
            ZStack {
                Circle().fill(WorkPalette.violet.opacity(0.9)).frame(width: 46, height: 46)
                if let url = ch.avatarUrl.flatMap({ URL(string: $0) }) {
                    AsyncImage(url: url) { $0.resizable().scaledToFill() } placeholder: { Color.clear }
                        .frame(width: 46, height: 46).clipShape(Circle())
                } else {
                    Image(systemName: "person.3.fill").font(.system(size: 18)).foregroundStyle(.white)
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(ch.title?.isEmpty == false ? ch.title! : t("work.channel", "Канал"))
                    .font(.subheadline.weight(.semibold)).foregroundStyle(.primary).lineLimit(1)
                Text(t("work.members", "Участников: ") + "\(ch.participants.count)")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            Spacer()
            if ch.unreadCount > 0 {
                Text("\(ch.unreadCount)")
                    .font(.caption2.weight(.bold)).foregroundStyle(.white)
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .background(WorkPalette.coral, in: Capsule())
            }
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
        }
        .padding(12).glassCard(cornerRadius: 14)
    }
}

/// Create a staff channel — title + member picker.
struct WorkChannelComposerView: View {
    var onDone: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var members: [WorkUser] = []
    @State private var showPicker = false
    @State private var saving = false
    @State private var error: String?

    private var canSave: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !saving
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(t("work.channelName", "Название чата"), text: $title)
                }
                Section(t("work.members2", "Участники")) {
                    Button { showPicker = true } label: {
                        HStack {
                            if members.isEmpty {
                                Text(t("work.pickMembers", "Добавить участников")).foregroundStyle(WorkPalette.coral)
                            } else {
                                WorkAvatarStack(users: members, size: 26)
                                Text(members.map(\.name).joined(separator: ", "))
                                    .font(.subheadline).foregroundStyle(.primary).lineLimit(1)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                if let error {
                    Section { Text(error).font(.footnote).foregroundStyle(WorkPalette.coral) }
                }
            }
            .navigationTitle(t("work.newChannel", "Новый чат"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(t("common.cancel", "Отмена")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(t("common.create", "Создать")) { save() }.disabled(!canSave)
                }
            }
            .sheet(isPresented: $showPicker) {
                WorkStaffPicker(preselected: Set(members.map(\.id)),
                                title: t("work.members2", "Участники")) { ids in
                    Task {
                        let all = (try? await WorkAPI.staff()) ?? []
                        members = all.filter { ids.contains($0.id) }
                    }
                }
            }
        }
    }

    private func save() {
        saving = true; error = nil
        Task {
            do {
                _ = try await WorkAPI.createChannel(title: title.trimmingCharacters(in: .whitespacesAndNewlines),
                                                    memberIds: members.map(\.id))
                onDone()
                dismiss()
            } catch {
                self.error = (error as? APIError)?.errorDescription ?? error.localizedDescription
                saving = false
            }
        }
    }
}
