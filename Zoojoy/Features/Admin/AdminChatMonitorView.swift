import SwiftUI

@MainActor
final class AdminChatMonitorViewModel: ObservableObject {
    @Published var convos: [AdminConvo] = []
    @Published var loading = false
    @Published var error: String?
    @Published var busy = false

    private let cacheKey = "admin.chat"

    func load() async {
        loading = true; error = nil
        if convos.isEmpty, let cached: [AdminConvo] = ResponseCache.shared.list(for: cacheKey) {
            convos = cached
        }
        do { convos = try await AdminAPI.listConversations(cacheKey: cacheKey) }
        catch { if convos.isEmpty { self.error = zjErrorMessage(error) } }
        loading = false
    }

    func markSpam(_ c: AdminConvo) async {
        await run { try await AdminAPI.markConvoSpam(c.id) }
    }
    func delete(_ c: AdminConvo) async {
        await run { try await AdminAPI.deleteConvo(c.id) }
    }
    private func run(_ op: () async throws -> Void) async {
        busy = true; defer { busy = false }
        do { try await op(); await load() }
        catch { self.error = zjErrorMessage(error) }
    }
}

/// Staff chat monitor — lists conversations with a rich last-message
/// preview (text + media) and spam/delete actions.
struct AdminChatMonitorView: View {
    @StateObject private var model = AdminChatMonitorViewModel()
    @State private var confirmSpam: AdminConvo?
    @State private var confirmDelete: AdminConvo?

    var body: some View {
        Group {
            if model.loading && model.convos.isEmpty {
                ScrollView { SkeletonList(count: 5, style: .card).padding(.top, 8) }
            } else if let error = model.error, model.convos.isEmpty {
                LoadFailureView(message: error) { Task { await model.load() } }
            } else if model.convos.isEmpty {
                AdmEmpty(title: t("admin.chat.empty", "Чаты пусты"), systemImage: "bubble.left.and.bubble.right")
            } else {
                List(model.convos) { convo in
                    ConvoCard(convo: convo)
                        .listRowSeparator(.hidden)
                        .zjRow()
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) { confirmDelete = convo } label: {
                                Label(t("common.delete", "Удалить"), systemImage: "trash")
                            }
                            if !convo.isSpam {
                                Button { confirmSpam = convo } label: {
                                    Label(t("admin.chat.spam", "Спам"), systemImage: "exclamationmark.octagon")
                                }
                                .tint(.orange)
                            }
                        }
                }
                .listStyle(.plain)
                .refreshable { await model.load() }
            }
        }
        .zjScreen()
        .navigationTitle(t("admin.chat.title", "Монитор чатов"))
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await model.load()
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 10 * 1_000_000_000)
                if Task.isCancelled { break }
                if !model.busy { await model.load() }
            }
        }
        .confirmationDialog(t("admin.chat.markSpamAsk", "Пометить спамом?"), isPresented: dialog($confirmSpam), titleVisibility: .visible) {
            if let c = confirmSpam {
                Button(t("admin.chat.spam", "Спам"), role: .destructive) { Task { await model.markSpam(c) } }
            }
        } message: { Text(t("admin.chat.markSpamBody", "Переписка будет скрыта у пользователей.")) }
        .confirmationDialog(t("chatList.deleteConfirmTitle", "Удалить переписку?"), isPresented: dialog($confirmDelete), titleVisibility: .visible) {
            if let c = confirmDelete {
                Button(t("common.delete", "Удалить"), role: .destructive) { Task { await model.delete(c) } }
            }
        } message: { Text(t("volunteer.completeAskBodyGeneric", "Это действие нельзя отменить.")) }
    }

    private func dialog(_ binding: Binding<AdminConvo?>) -> Binding<Bool> {
        Binding(get: { binding.wrappedValue != nil }, set: { if !$0 { binding.wrappedValue = nil } })
    }
}

private struct ConvoCard: View {
    let convo: AdminConvo

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                ForEach(Array(convo.participants.prefix(2).enumerated()), id: \.offset) { idx, p in
                    AdmAvatar(url: p.avatarURL, initial: p.initial, size: 28)
                    Text(p.name).font(.caption.bold()).lineLimit(1)
                    if idx == 0 { Image(systemName: "arrow.right").font(.caption2).foregroundStyle(.secondary) }
                }
                Spacer()
                if convo.isSpam { AdmStatusPill(text: t("admin.chat.spamPill", "СПАМ"), color: .red) }
            }

            if let msg = convo.lastMessage {
                LastMessagePreview(msg: msg)
            } else {
                Text(t("admin.chat.noMessages", "Нет сообщений")).font(.caption).italic().foregroundStyle(.tertiary)
            }

            if let updated = convo.updatedAt {
                Text("\(convo.messageCount) \(t("admin.chat.msgCountUnit", "сообщ.")) · \(updated.ruShort)")
                    .font(.caption2).foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 6)
    }
}

/// Rich preview line mirroring the RN `LastMessagePreview`: a tiny
/// thumbnail for media, a sender label, and an icon+label for media-only
/// messages or the text otherwise.
private struct LastMessagePreview: View {
    let msg: AdminConvoMessage

    private var hasMedia: Bool {
        msg.imageThumbURL != nil || msg.stickerURL != nil || msg.circleVideoUrl != nil
    }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            if hasMedia {
                ZStack {
                    Color(.tertiarySystemFill)
                    if let url = msg.imageThumbURL {
                        AsyncImage(url: url) { $0.resizable().scaledToFill() } placeholder: { Color.clear }
                    } else if let sticker = msg.stickerURL {
                        AsyncImage(url: sticker) { $0.resizable().scaledToFit() } placeholder: { Color.clear }
                    } else {
                        Image(systemName: "play.circle.fill").foregroundStyle(.pink)
                    }
                }
                .frame(width: 36, height: 36)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("\(msg.sender?.name ?? "—"):").font(.caption2.bold()).foregroundStyle(.secondary)
                Text(previewText).font(.caption).lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .padding(8)
        .background(Color.zjElevated, in: RoundedRectangle(cornerRadius: 10))
    }

    @MainActor private var previewText: String {
        if let text = msg.text, !text.isEmpty {
            return iconPrefix.isEmpty ? text : "\(iconPrefix) \(text)"
        }
        return mediaLabel
    }

    /// Emoji prefix for a media+text message.
    @MainActor private var iconPrefix: String {
        if msg.hasAdoptionAgreement { return "📋" }
        if msg.hasAdoptionRequest { return "🐾" }
        if msg.voiceUrl != nil { return "🎤" }
        if msg.circleVideoUrl != nil { return "🎬" }
        if msg.attachmentUrl != nil { return "📎" }
        if msg.locationLat != nil && msg.locationLon != nil { return "📍" }
        if msg.imageThumbURL != nil { return "📷" }
        return ""
    }

    /// Standalone label for a media-only message.
    @MainActor private var mediaLabel: String {
        if msg.hasAdoptionAgreement { return "📋 \(t("admin.chat.platformRules", "Регламент платформы"))" }
        if msg.hasAdoptionRequest { return "🐾 \(t("admin.chat.petTransfer", "Передача питомца"))" }
        if msg.voiceUrl != nil {
            let dur = msg.voiceDuration ?? 0
            return "🎤 \(t("admin.chat.voice", "Голосовое")) · \(dur / 60):" + String(format: "%02d", dur % 60)
        }
        if msg.circleVideoUrl != nil { return "🎬 \(t("videoMessage", "Видео-сообщение"))" }
        if let sticker = msg.sticker { return "\(sticker.altEmoji ?? "🟦") \(t("admin.chat.sticker", "Стикер"))" }
        if msg.attachmentUrl != nil { return "📎 \(msg.attachmentName ?? t("chatDetail.fileLabel", "Файл"))" }
        if msg.locationLat != nil && msg.locationLon != nil {
            return "📍 \(msg.locationLabel ?? (msg.locationLiveUntil != nil ? t("admin.chat.liveLocation", "Live-локация") : t("attachment.location", "Локация")))"
        }
        if msg.imageThumbURL != nil { return "📷 \(t("attachment.photo", "Фото"))" }
        return "—"
    }
}
