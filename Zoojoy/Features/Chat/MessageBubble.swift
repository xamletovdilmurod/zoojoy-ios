import SwiftUI

/// Renders one message bubble across every media variant, plus the
/// reply quote, reactions, edited/sent markers, and the long-press
/// action menu. Mirrors `components/chat/MessageBubble.tsx`.
struct MessageBubble: View {
    let message: Message
    let mine: Bool
    let replyPreview: Message?
    let onReact: (String) -> Void
    let onReply: () -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void
    let onRetry: () -> Void

    private static let quickReactions = ["❤️", "👍", "😂", "😮", "😢", "🔥"]

    var body: some View {
        if message.kind == .adoption || message.isSystem == true {
            systemRow
        } else {
            HStack {
                if mine { Spacer(minLength: 40) }
                VStack(alignment: mine ? .trailing : .leading, spacing: 3) {
                    bubble
                    if !message.reactions.isEmpty { reactionRow }
                    footer
                }
                if !mine { Spacer(minLength: 40) }
            }
            .padding(.vertical, 1)
        }
    }

    // MARK: - Bubble

    private var bubble: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let reply = replyPreview { replyQuote(reply) }
            content
        }
        .padding(message.kind == .sticker ? 0 : 10)
        .background(bubbleBackground)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .contextMenu { menu }
    }

    @ViewBuilder
    private var bubbleBackground: some View {
        if message.kind == .sticker {
            Color.clear
        } else if mine {
            Color.pink
        } else {
            Color(.secondarySystemBackground)
        }
    }

    @ViewBuilder
    private var content: some View {
        switch message.kind {
        case .sticker:
            AsyncImage(url: message.sticker?.imageURL) { $0.resizable().scaledToFit() }
                placeholder: { Color.clear }
                .frame(width: 120, height: 120)

        case .image:
            VStack(alignment: .leading, spacing: 6) {
                AsyncImage(url: imageURLForDisplay) { $0.resizable().scaledToFill() }
                    placeholder: { ZStack { Color(.tertiarySystemFill); ProgressView() } }
                    .frame(maxWidth: 240, maxHeight: 280)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                if !message.text.isEmpty { textLine }
            }

        case .voice:
            VoiceMessageView(url: voiceURLForDisplay, duration: message.voiceDuration ?? 0, mine: mine)

        case .circle:
            CircleVideoBubble(url: message.circleVideoURL, duration: message.circleDuration ?? 0)

        case .file:
            fileRow

        case .location:
            locationRow

        default:
            textLine
        }
    }

    private var textLine: some View {
        Text(message.text)
            .foregroundStyle(mine ? .white : Color.primary)
            .font(.body)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var fileRow: some View {
        HStack(spacing: 10) {
            Image(systemName: "doc.fill").font(.title2)
                .foregroundStyle(mine ? .white : .pink)
            VStack(alignment: .leading, spacing: 2) {
                Text(message.attachmentName ?? "Файл")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(mine ? .white : .primary)
                    .lineLimit(1)
                if let size = message.attachmentSize, size > 0 {
                    Text(Self.byteString(size))
                        .font(.caption2)
                        .foregroundStyle(mine ? Color.white.opacity(0.8) : .secondary)
                }
            }
        }
    }

    private var locationRow: some View {
        HStack(spacing: 8) {
            Image(systemName: "mappin.circle.fill").font(.title2)
                .foregroundStyle(mine ? .white : .pink)
            VStack(alignment: .leading, spacing: 2) {
                Text(message.locationLabel?.isEmpty == false ? message.locationLabel! : "Локация")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(mine ? .white : .primary)
                if message.locationLiveUntil != nil {
                    Text("Трансляция геопозиции")
                        .font(.caption2)
                        .foregroundStyle(mine ? Color.white.opacity(0.8) : .secondary)
                }
            }
        }
    }

    private func replyQuote(_ reply: Message) -> some View {
        HStack(spacing: 6) {
            Rectangle().fill(mine ? Color.white : Color.pink).frame(width: 3)
            VStack(alignment: .leading, spacing: 1) {
                Text(reply.sender?.name ?? "")
                    .font(.caption2.bold())
                    .foregroundStyle(mine ? .white : .pink)
                Text(reply.previewText)
                    .font(.caption2)
                    .foregroundStyle(mine ? Color.white.opacity(0.85) : .secondary)
                    .lineLimit(1)
            }
        }
        .padding(6)
        .background((mine ? Color.white : Color.pink).opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
    }

    // MARK: - Footer (time, edited, send state)

    private var footer: some View {
        HStack(spacing: 4) {
            if message.isEdited {
                Text("изменено").font(.caption2).foregroundStyle(.secondary)
            }
            Text(Self.timeString(message.createdAt)).font(.caption2).foregroundStyle(.secondary)
            if mine {
                switch message.sendState {
                case .sending: Image(systemName: "clock").font(.caption2).foregroundStyle(.secondary)
                case .failed:
                    Button { onRetry() } label: {
                        HStack(spacing: 2) {
                            Image(systemName: "exclamationmark.circle.fill")
                            Text("Не отправлено")
                        }
                        .font(.caption2).foregroundStyle(.red)
                    }
                case .sent:
                    Image(systemName: message.isRead == true ? "checkmark.circle.fill" : "checkmark")
                        .font(.caption2)
                        .foregroundStyle(message.isRead == true ? .blue : .secondary)
                }
            }
        }
        .padding(.horizontal, 4)
    }

    // MARK: - Reactions

    private var reactionRow: some View {
        HStack(spacing: 4) {
            ForEach(message.reactions) { r in
                Button { onReact(r.emoji) } label: {
                    HStack(spacing: 2) {
                        Text(r.emoji).font(.caption)
                        if r.count > 1 { Text("\(r.count)").font(.caption2.bold()) }
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(r.mine ? Color.pink.opacity(0.2) : Color(.tertiarySystemFill), in: Capsule())
                    .overlay(Capsule().stroke(r.mine ? Color.pink : .clear, lineWidth: 1))
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - Context menu

    @ViewBuilder
    private var menu: some View {
        ControlGroup {
            ForEach(Self.quickReactions, id: \.self) { emoji in
                Button(emoji) { onReact(emoji) }
            }
        }
        .controlGroupStyle(.compactMenu)
        Button { onReply() } label: { Label("Ответить", systemImage: "arrowshape.turn.up.left") }
        if !message.text.isEmpty {
            Button {
                UIPasteboard.general.string = message.text
            } label: { Label("Скопировать", systemImage: "doc.on.doc") }
        }
        if mine && message.kind == .text {
            Button { onEdit() } label: { Label("Изменить", systemImage: "pencil") }
        }
        if mine {
            Button(role: .destructive) { onDelete() } label: { Label("Удалить", systemImage: "trash") }
        }
    }

    // MARK: - System / adoption rows

    private var systemRow: some View {
        VStack(spacing: 4) {
            if let req = message.adoptionRequest {
                adoptionCard(title: "ВЛАДЕЛЕЦ ВЫБРАЛ ВАС",
                             body: "Подпишите соглашение, чтобы оформить передачу.",
                             pet: req.animal?.title)
            } else if let ag = message.adoptionAgreement {
                adoptionCard(title: "СОГЛАШЕНИЕ ПОДПИСАНО",
                             body: "Соглашение оформлено и хранится в этом чате.",
                             pet: ag.animal?.title)
            } else if !message.text.isEmpty {
                Text(message.text)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(Color(.secondarySystemFill), in: Capsule())
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
    }

    private func adoptionCard(title: String, body: String, pet: String?) -> some View {
        VStack(spacing: 4) {
            Text(title).font(.caption2.bold()).foregroundStyle(.pink)
            if let pet { Text(pet).font(.subheadline.weight(.semibold)) }
            Text(body).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .padding(12)
        .frame(maxWidth: 300)
        .background(Color.pink.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
    }

    // MARK: - Helpers

    private var imageURLForDisplay: URL? {
        message.localMediaURL ?? message.displayImageURL
    }
    private var voiceURLForDisplay: URL? {
        message.localMediaURL ?? message.voiceURL
    }

    static func timeString(_ date: Date?) -> String {
        guard let date else { return "" }
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f.string(from: date)
    }

    static func byteString(_ bytes: Int) -> String {
        let f = ByteCountFormatter()
        f.countStyle = .file
        return f.string(fromByteCount: Int64(bytes))
    }
}
