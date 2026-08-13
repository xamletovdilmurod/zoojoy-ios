import SwiftUI
import MapKit

/// Renders one message bubble across every media variant, plus the
/// reply quote, reactions, edited/sent markers, and the long-press
/// action menu. Mirrors `components/chat/MessageBubble.tsx`.
///
/// Tapping interactive content (links, photos, files, locations) opens
/// the right in-app surface: links/web docs → `InAppBrowser` (SafariView),
/// downloadable documents → QuickLook (`FilePreview`), photos →
/// `ImageViewer` (zoomable), locations → full-screen `Map`.
struct MessageBubble: View {
    let message: Message
    let mine: Bool
    let replyPreview: Message?
    /// True for one beat after a reaction lands on this message (live over
    /// the WS or my own toggle) — bounces the reaction row in.
    var reactionBumped: Bool = false
    let onReact: (String) -> Void
    let onReply: () -> Void
    let onForward: () -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void
    let onRetry: () -> Void
    /// True when this message is pinned for the chat — flips the menu item
    /// between "Pin" and "Unpin".
    var isPinned: Bool = false
    var onTogglePin: () -> Void = {}
    /// Stop broadcasting this live-location message (shown only on my own
    /// in-flight live share). Nil for everything else.
    var onStopLive: (() -> Void)? = nil
    /// False when the chat has "restrict saving" on — hides the Forward
    /// action (the server also refuses, this just matches the UI).
    var canForward: Bool = true
    /// When set, tapping a photo opens the conversation-wide swipeable gallery
    /// (starting at this message) instead of this bubble's single viewer — so
    /// you can swipe between all the photos in the chat.
    var onOpenImage: ((Message) -> Void)? = nil

    @State private var browser = InAppBrowser()
    @State private var imageItem: ImageViewerItem?
    @State private var fileItem: FilePreviewItem?
    /// System share sheet target — "скачать/сохранить" on file messages.
    @State private var shareItem: ShareURLItem?
    @State private var fetchingShare = false
    @State private var showLocation = false
    @StateObject private var fileDownload = MediaDownloadModel(kind: .file, autoDownload: false)
    /// Shared animated-emoji catalog — lets a plain sent emoji play its GIF.
    @ObservedObject private var emojiStore = AnimatedEmojiStore.shared

    /// Telegram swipe-to-reply: horizontal drag offset of the bubble, and a
    /// latch so the reply only fires ONCE per swipe (past the threshold).
    @State private var swipeOffset: CGFloat = 0
    @State private var swipeReplyFired = false

    private static let quickReactions = ["❤️", "👍", "😂", "😮", "😢", "🔥"]

    /// Drag distance (points) past which the swipe triggers a reply.
    private static let replySwipeThreshold: CGFloat = 56

    var body: some View {
        Group {
            if message.kind == .adoption || message.isSystem == true {
                systemRow
            } else if message.kind == .sticker {
                stickerRow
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
        .inAppBrowser(browser)
        .imageViewer(item: $imageItem)
        .filePreview(item: $fileItem)
        .fullScreenCover(isPresented: $showLocation) { locationViewer }
        .onChange(of: fileDownload.phase) { _, phase in
            // Auto-open the moment a tapped file finishes downloading.
            if phase == .ready, let local = fileDownload.localURL, fileItem == nil {
                fileItem = FilePreviewItem(localURL: local, suggestedName: message.attachmentName)
            }
        }
    }

    // MARK: - Bubble

    @ViewBuilder
    private var bubbleInner: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let fwd = message.forwardedFrom, !fwd.name.isEmpty { forwardedHeader(fwd) }
            if let reply = replyPreview { replyQuote(reply) }
            content
        }
    }

    private var bubble: some View {
        Group {
            if message.kind == .circle {
                // A round video has NO bubble — it sits bare on the chat
                // background (Telegram). No colored plate, and no rounded-rect
                // clip (which would crop the round's enlarge + shadow on play).
                bubbleInner.padding(bubblePadding)
            } else {
                bubbleInner
                    .padding(bubblePadding)
                    .background(bubbleBackground)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
        }
        .contextMenu { menu }
        .offset(x: swipeOffset)
        .overlay(alignment: .trailing) { swipeReplyArrow }
        .animation(.spring(response: 0.32, dampingFraction: 0.78), value: swipeOffset)
        // A plain gesture (not highPriority) so the parent ScrollView keeps
        // vertical panning; a clearly-horizontal drag wins for reply.
        .gesture(replySwipeGesture)
    }

    /// The reply arrow Telegram reveals as the bubble is dragged. It fades +
    /// scales in with the drag and rides just inside the gap the bubble
    /// vacates as it slides left, so it stays on-screen for both my own
    /// (right-aligned) and the peer's (left-aligned) bubbles.
    @ViewBuilder
    private var swipeReplyArrow: some View {
        let progress = min(1, abs(swipeOffset) / Self.replySwipeThreshold)
        Image(systemName: "arrowshape.turn.up.left.fill")
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(.pink)
            .padding(7)
            .background(Color(.tertiarySystemFill), in: Circle())
            .scaleEffect(0.6 + 0.4 * progress)
            .opacity(Double(progress))
            // Sits at the bubble's trailing edge and follows the slide, so it
            // surfaces in the vacated gap (never pushed off the screen edge).
            .offset(x: 6 - swipeOffset)
            .allowsHitTesting(false)
    }

    /// Telegram swipe-to-reply: a leftward horizontal drag slides the bubble
    /// and, once it passes the threshold, fires `onReply` once (with a light
    /// haptic). The bubble springs back on release. A small minimum distance
    /// + a horizontal-dominance check keeps it from fighting vertical
    /// scrolling or the long-press context menu.
    private var replySwipeGesture: some Gesture {
        DragGesture(minimumDistance: 14, coordinateSpace: .local)
            .onChanged { value in
                guard abs(value.translation.width) > abs(value.translation.height) else { return }
                // Only the leftward direction triggers reply; clamp the
                // rightward pull to a tiny rubber-band so it feels alive
                // without revealing the arrow on the wrong side.
                let dx = value.translation.width
                swipeOffset = dx < 0 ? max(dx, -90) : min(dx, 12)
                if !swipeReplyFired && dx <= -Self.replySwipeThreshold {
                    swipeReplyFired = true
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    onReply()
                }
            }
            .onEnded { _ in
                swipeReplyFired = false
                swipeOffset = 0
            }
    }

    private var bubblePadding: EdgeInsets {
        if showsBareJumbo { return EdgeInsets(top: 2, leading: 2, bottom: 2, trailing: 2) }
        switch message.kind {
        case .circle: return EdgeInsets()   // bare round, no plate gap
        case .image, .video, .location: return EdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4)
        default: return EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12)
        }
    }

    @ViewBuilder
    private var bubbleBackground: some View {
        if showsBareJumbo {
            Color.clear
        } else if mine {
            LinearGradient(colors: [Color(red: 1, green: 0.64, blue: 0.48),
                                    Color(red: 1, green: 0.42, blue: 0.42),
                                    Color(red: 0.94, green: 0.32, blue: 0.31)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
        } else {
            Color.zjElevated
        }
    }

    /// Telegram-style "Forwarded from <name>" header atop a forwarded bubble.
    private func forwardedHeader(_ fwd: ForwardedFrom) -> some View {
        HStack(spacing: 5) {
            Image(systemName: "arrowshape.turn.up.right.fill")
                .font(.system(size: 10, weight: .bold))
            Text("\(t("chat.forwardedFrom", "Переслано от")) \(fwd.name)")
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(1)
        }
        .foregroundStyle(mine ? Color.white.opacity(0.9) : storyCoral)
    }

    @ViewBuilder
    private var content: some View {
        switch message.kind {
        case .image:
            VStack(alignment: .leading, spacing: 6) {
                if !message.text.isEmpty { textLine }
                imageContent
            }

        case .voice:
            VoiceMessageView(url: voiceURLForDisplay,
                             duration: message.voiceDuration ?? 0,
                             mine: mine,
                             remoteURL: message.voiceURL,
                             uploading: isUploading,
                             uploadProgress: message.uploadProgress ?? 0,
                             senderName: message.sender?.name)

        case .circle:
            CircleVideoBubble(url: message.circleVideoURL,
                              duration: message.circleDuration ?? 0,
                              mine: mine,
                              localURL: message.localMediaURL,
                              posterURL: message.circlePosterURL,
                              senderName: message.sender?.name,
                              sentAt: message.createdAt,
                              messageID: message.id,
                              uploading: isUploading,
                              uploadProgress: message.uploadProgress ?? 0)

        case .video:
            VStack(alignment: .leading, spacing: 6) {
                if !message.text.isEmpty { textLine }
                InlineVideoBubble(remoteURL: message.attachmentURL,
                                  localURL: message.localMediaURL,
                                  uploading: isUploading,
                                  uploadProgress: message.uploadProgress ?? 0,
                                  bytes: message.attachmentSize)
            }

        case .file:
            VStack(alignment: .leading, spacing: 6) {
                if !message.text.isEmpty { textLine }
                fileRow
            }

        case .location:
            locationContent

        default:
            if let jumbo = jumboEmojis {
                JumboEmojiView(emojis: jumbo, store: emojiStore)
            } else if let link = firstLinkURL(in: message.text) {
                VStack(alignment: .leading, spacing: 6) {
                    textLine
                    LinkPreviewCard(url: link,
                                    tint: mine ? Color(red: 0.75, green: 0.89, blue: 1.0) : .pink) { browser.open($0) }
                        .frame(maxWidth: 240)
                }
            } else {
                textLine
            }
        }
    }

    /// 1–3 emoji and nothing else → render them large (and animated when the
    /// catalog has a GIF for them), Telegram-style. Text messages only — media
    /// captions never count.
    private var jumboEmojis: [String]? {
        switch message.kind {
        case .image, .voice, .circle, .video, .file, .location, .adoption, .sticker:
            return nil
        default:
            return message.text.jumboEmojiRun
        }
    }

    /// A clean standalone emoji message drops the bubble chrome entirely.
    private var showsBareJumbo: Bool {
        jumboEmojis != nil
            && (message.forwardedFrom?.name.isEmpty ?? true)
            && replyPreview == nil
    }

    // MARK: - Text (linkified)

    private var textLine: some View {
        LinkifiedText(text: message.text,
                      tint: mine ? Color(red: 0.75, green: 0.89, blue: 1.0) : .pink,
                      baseColor: mine ? .white : .primary) { browser.open($0) }
            .font(.body)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: - Image

    private var imageContent: some View {
        DownloadableImage(remoteURL: message.displayImageURL,
                          localURL: message.localMediaURL,
                          uploading: isUploading,
                          uploadProgress: message.uploadProgress ?? 0,
                          bytes: message.attachmentSize,
                          width: 240, height: imageHeight) {
            if let onOpenImage {
                onOpenImage(message)
            } else {
                imageItem = ImageViewerItem(url: message.displayImageURL,
                                            local: message.localMediaURL,
                                            caption: message.text.isEmpty ? nil : message.text)
            }
        }
    }

    private var imageHeight: CGFloat { 240 }

    // MARK: - File / document

    private var fileRow: some View {
        Button { openFile() } label: {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(mine ? Color.white.opacity(0.2) : Color.pink.opacity(0.12))
                        .frame(width: 40, height: 40)
                    if fileDownload.phase == .loading {
                        DownloadRing(phase: .loading, progress: fileDownload.progress, size: 36, dims: false)
                    } else {
                        Image(systemName: fileIcon)
                            .font(.title2)
                            .foregroundStyle(mine ? .white : .pink)
                    }
                }
                .frame(width: 40, height: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(message.attachmentName ?? t("chatDetail.fileLabel", "Файл"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(mine ? .white : .primary)
                        .lineLimit(1)
                    if let size = message.attachmentSize, size > 0 {
                        Text(Self.byteString(size))
                            .font(.caption2)
                            .foregroundStyle(mine ? Color.white.opacity(0.8) : .secondary)
                    }
                }
                Spacer(minLength: 4)
                Button { downloadAndShare() } label: {
                    if fetchingShare {
                        ProgressView().controlSize(.small)
                            .frame(width: 30, height: 30)
                    } else {
                        Image(systemName: "square.and.arrow.down")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(mine ? .white.opacity(0.9) : .pink)
                            .frame(width: 30, height: 30)
                            .background((mine ? Color.white.opacity(0.15) : Color.pink.opacity(0.1)),
                                        in: Circle())
                    }
                }
                .buttonStyle(.plain)
            }
            .padding(6)
            .frame(maxWidth: 240, alignment: .leading)
        }
        .buttonStyle(.plain)
        .sheet(item: $shareItem) { item in ShareSheet(items: [item.url]) }
    }

    /// «Скачать»: ensure a LOCAL copy exists (named like the original file),
    /// then raise the system share sheet — Save to Files, AirDrop, etc.
    private func downloadAndShare() {
        if fetchingShare { return }
        let name = message.attachmentName
            ?? message.attachmentURL?.lastPathComponent ?? "file"
        if let local = message.localMediaURL, local.isFileURL {
            shareItem = ShareURLItem(url: local)
            return
        }
        if let ready = fileDownload.localURL {
            shareItem = ShareURLItem(url: ready)
            return
        }
        guard let remote = message.attachmentURL else { return }
        fetchingShare = true
        Task {
            defer { fetchingShare = false }
            do {
                let (tmp, _) = try await URLSession.shared.download(from: remote)
                let dest = FileManager.default.temporaryDirectory
                    .appendingPathComponent(name)
                try? FileManager.default.removeItem(at: dest)
                try FileManager.default.moveItem(at: tmp, to: dest)
                shareItem = ShareURLItem(url: dest)
            } catch {
                // transient network failure — the button simply stays available
            }
        }
    }

    private var fileIcon: String {
        let ext = (message.attachmentName as NSString?)?.pathExtension.lowercased()
            ?? message.attachmentURL?.pathExtension.lowercased() ?? ""
        switch ext {
        case "pdf": return "doc.richtext.fill"
        case "zip", "rar", "7z", "tar", "gz": return "doc.zipper"
        case "doc", "docx", "pages", "txt", "rtf": return "doc.text.fill"
        case "xls", "xlsx", "numbers", "csv": return "tablecells.fill"
        case "ppt", "pptx", "key": return "rectangle.on.rectangle.angled"
        case "mp3", "wav", "m4a", "aac": return "music.note"
        case "mp4", "mov", "avi", "mkv": return "play.rectangle.fill"
        case "png", "jpg", "jpeg", "gif", "heic", "webp": return "photo.fill"
        default: return "doc.fill"
        }
    }

    /// Documents go through QuickLook; obvious web pages (html) open in
    /// the in-app browser instead. Remote files download first (the icon
    /// becomes a filling ring), then open from the local copy — matching
    /// Telegram's tap-to-download-then-open for arbitrary files.
    private func openFile() {
        guard let url = message.attachmentURL else { return }
        let ext = (message.attachmentName as NSString?)?.pathExtension.lowercased()
            ?? url.pathExtension.lowercased()
        if ext == "html" || ext == "htm" {
            browser.open(url)
            return
        }
        if let local = message.localMediaURL, local.isFileURL {
            fileItem = FilePreviewItem(localURL: local, suggestedName: message.attachmentName)
            return
        }
        switch fileDownload.phase {
        case .ready:
            if let local = fileDownload.localURL {
                fileItem = FilePreviewItem(localURL: local, suggestedName: message.attachmentName)
            } else {
                fileItem = FilePreviewItem(remoteURL: url, suggestedName: message.attachmentName)
            }
        case .loading:
            fileDownload.cancel()
        case .initial:
            fileDownload.bind(localURL: nil, remoteURL: url)
            fileDownload.start()
        }
    }

    // MARK: - Location

    private var locationContent: some View {
        Button { showLocation = true } label: {
            VStack(alignment: .leading, spacing: 0) {
                LocationSnapshot(coordinate: locationCoordinate, isLive: isLiveLocation)
                    .frame(width: 240, height: 140)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text(message.locationLabel?.isEmpty == false ? message.locationLabel! : t("chat.location", "Местоположение"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(mine ? .white : .primary)
                        .lineLimit(1)
                    Text(coordString)
                        .font(.caption2)
                        .foregroundStyle(mine ? Color.white.opacity(0.75) : .secondary)
                    if isLiveLocation {
                        HStack(spacing: 4) {
                            Circle().fill(Color.green).frame(width: 6, height: 6)
                            Text(t("chat.liveLocationBroadcast", "Трансляция геопозиции"))
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(mine ? Color.white.opacity(0.9) : .secondary)
                        }
                        if mine, let onStopLive {
                            Button { onStopLive() } label: {
                                Text(t("chat.stopLiveLocation", "Остановить трансляцию"))
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 10).padding(.vertical, 5)
                                    .background(Color.red.opacity(0.85), in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .padding(.top, 2)
                        }
                    }
                }
                .padding(.horizontal, 8).padding(.top, 6).padding(.bottom, 4)
            }
            .frame(width: 240)
        }
        .buttonStyle(.plain)
    }

    private var locationCoordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: message.locationLat?.value ?? 0,
                               longitude: message.locationLon?.value ?? 0)
    }
    private var isLiveLocation: Bool {
        guard let until = message.locationLiveUntil else { return false }
        return until > Date()
    }
    private var coordString: String {
        String(format: "%.5f°, %.5f°", message.locationLat?.value ?? 0, message.locationLon?.value ?? 0)
    }

    private var locationViewer: some View {
        LocationFullScreen(coordinate: locationCoordinate,
                           label: message.locationLabel,
                           isLive: isLiveLocation) { showLocation = false }
    }

    // MARK: - Sticker (large, no bubble)

    private var stickerRow: some View {
        HStack {
            if mine { Spacer(minLength: 40) }
            VStack(alignment: mine ? .trailing : .leading, spacing: 3) {
                // AnimatedImage so an animated WebP/GIF sticker actually plays
                // (AsyncImage froze it on frame 0).
                AnimatedImage(url: message.sticker?.imageURL, contentMode: .fit)
                    .frame(width: 130, height: 130)
                    .contextMenu { menu }
                if !message.reactions.isEmpty { reactionRow }
                footer
            }
            if !mine { Spacer(minLength: 40) }
        }
        .padding(.vertical, 1)
    }

    // MARK: - Reply quote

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
                Text(t("chat.edited", "изменено")).font(.caption2).foregroundStyle(.secondary)
            }
            Text(Self.timeString(message.createdAt)).font(.caption2).foregroundStyle(.secondary)
            if mine {
                switch message.sendState {
                case .sending: Image(systemName: "clock").font(.caption2).foregroundStyle(.secondary)
                case .failed:
                    Button { onRetry() } label: {
                        HStack(spacing: 2) {
                            Image(systemName: "exclamationmark.circle.fill")
                            Text(t("chat.notSent", "Не отправлено"))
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
                .pressable(scale: 0.9)
            }
        }
        .scaleEffect(reactionBumped ? 1.18 : 1)
        .animation(.spring(response: 0.3, dampingFraction: 0.5), value: reactionBumped)
        .transition(.scale.combined(with: .opacity))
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
        Button { onReply() } label: { Label(t("common.reply", "Ответить"), systemImage: "arrowshape.turn.up.left") }
        if canForward {
            Button { onForward() } label: { Label(t("chat.forward", "Переслать"), systemImage: "arrowshape.turn.up.right") }
        }
        if message.id > 0 {
            Button { onTogglePin() } label: {
                isPinned
                    ? Label(t("chat.unpin", "Открепить"), systemImage: "pin.slash")
                    : Label(t("chat.pin", "Закрепить"), systemImage: "pin")
            }
        }
        if !message.text.isEmpty {
            Button {
                UIPasteboard.general.string = message.text
            } label: { Label(t("chatDetail.copy", "Скопировать"), systemImage: "doc.on.doc") }
        }
        if mine && message.kind == .text {
            Button { onEdit() } label: { Label(t("publicProfile.edit", "Изменить"), systemImage: "pencil") }
        }
        if mine {
            Button(role: .destructive) { onDelete() } label: { Label(t("common.delete", "Удалить"), systemImage: "trash") }
        }
    }

    // MARK: - System / adoption rows

    private var systemRow: some View {
        VStack(spacing: 4) {
            if let req = message.adoptionRequest {
                adoptionCard(title: t("chatDetail.ownerPickedYou", "ВЛАДЕЛЕЦ ВЫБРАЛ ВАС"),
                             body: t("chat.signAgreementToTransfer", "Подпишите соглашение, чтобы оформить передачу."),
                             pet: req.animal?.title)
            } else if let ag = message.adoptionAgreement {
                adoptionCard(title: t("chatDetail.agreementSigned", "СОГЛАШЕНИЕ ПОДПИСАНО"),
                             body: t("chat.agreementSavedInChat", "Соглашение оформлено и хранится в этом чате."),
                             pet: ag.animal?.title)
            } else if !message.text.isEmpty {
                Text(message.text)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(.ultraThinMaterial, in: Capsule())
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

    private var voiceURLForDisplay: URL? {
        message.localMediaURL ?? message.voiceURL
    }

    /// True only for my own optimistic media still streaming to the server
    /// — gates the send-side filling ring.
    private var isUploading: Bool { mine && message.sendState == .sending }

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

// MARK: - Linkified text

/// Renders message text with tappable links. URLs (http/https + bare
/// domains on a curated TLD list, matching the RN regex), phone numbers
/// and `@mentions` are highlighted; tapping a web link routes to the
/// in-app browser. Built on `NSDataDetector` for URLs/phones plus a
/// project-specific bare-domain/mention scan, then composed as a single
/// `AttributedString` so line-wrapping stays native.
struct LinkifiedText: View {
    let text: String
    let tint: Color
    let baseColor: Color
    let onOpen: (URL) -> Void

    var body: some View {
        Text(attributed)
            .foregroundStyle(baseColor)
            .tint(tint)
            .environment(\.openURL, OpenURLAction { url in
                if url.scheme == "http" || url.scheme == "https" {
                    onOpen(url); return .handled
                }
                return .systemAction
            })
    }

    private var attributed: AttributedString {
        var attr = AttributedString(text)
        for span in Self.detect(in: text) {
            guard let range = Range(span.range, in: attr) else { continue }
            attr[range].foregroundColor = tint
            attr[range].underlineStyle = Text.LineStyle.single
            attr[range].link = span.url
        }
        return attr
    }

    private struct Span { let range: NSRange; let url: URL }

    /// Curated TLDs so "version 1.0" / "3.14" aren't linkified — mirrors
    /// the RN `TLD_LIST`.
    private static let tlds: Set<String> = [
        "com","net","org","io","ai","app","dev","info","co","xyz","tech",
        "me","tv","fm","gg","studio","blog","news","store","shop","online","site",
        "uz","ru","ua","kz","kg","tj","tm","az","am","ge","by","md","lv","lt","ee",
    ]

    private static func detect(in text: String) -> [Span] {
        guard !text.isEmpty else { return [] }
        var spans: [Span] = []
        var covered: [NSRange] = []
        let full = NSRange(text.startIndex..., in: text)

        if let detector = try? NSDataDetector(types:
            NSTextCheckingResult.CheckingType.link.rawValue |
            NSTextCheckingResult.CheckingType.phoneNumber.rawValue) {
            detector.enumerateMatches(in: text, range: full) { match, _, _ in
                guard let match else { return }
                if let url = match.url {
                    spans.append(Span(range: match.range, url: url))
                    covered.append(match.range)
                } else if match.resultType == .phoneNumber, let phone = match.phoneNumber {
                    let digits = phone.filter { $0.isNumber || $0 == "+" }
                    if let url = URL(string: "tel:\(digits)") {
                        spans.append(Span(range: match.range, url: url))
                        covered.append(match.range)
                    }
                }
            }
        }

        appendBareDomains(in: text, covered: &covered, into: &spans)
        appendMentions(in: text, covered: &covered, into: &spans)
        return spans
    }

    private static func appendBareDomains(in text: String, covered: inout [NSRange], into spans: inout [Span]) {
        let pattern = #"(?<![@\w./])((?:[a-z0-9](?:[a-z0-9-]*[a-z0-9])?\.)+([a-z]{2,})(?:/[^\s)<>"',]*)?)"#
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return }
        let ns = text as NSString
        re.enumerateMatches(in: text, range: NSRange(location: 0, length: ns.length)) { m, _, _ in
            guard let m, m.numberOfRanges >= 3 else { return }
            let tldRange = m.range(at: 2)
            guard tldRange.location != NSNotFound else { return }
            let tld = ns.substring(with: tldRange).lowercased()
            guard tlds.contains(tld) else { return }
            let range = m.range(at: 1)
            if covered.contains(where: { NSIntersectionRange($0, range).length > 0 }) { return }
            let raw = ns.substring(with: range)
            if let url = URL(string: raw.lowercased().hasPrefix("http") ? raw : "https://\(raw)") {
                spans.append(Span(range: range, url: url))
                covered.append(range)
            }
        }
    }

    private static func appendMentions(in text: String, covered: inout [NSRange], into spans: inout [Span]) {
        let pattern = #"(?<!\w)@([A-Za-z0-9_]{2,})"#
        guard let re = try? NSRegularExpression(pattern: pattern) else { return }
        let ns = text as NSString
        re.enumerateMatches(in: text, range: NSRange(location: 0, length: ns.length)) { m, _, _ in
            guard let m else { return }
            let range = m.range
            if covered.contains(where: { NSIntersectionRange($0, range).length > 0 }) { return }
            let handle = ns.substring(with: m.range(at: 1))
            if let url = URL(string: "https://zoojoy.uz/u/\(handle)") {
                spans.append(Span(range: range, url: url))
                covered.append(range)
            }
        }
    }
}

// MARK: - Location snapshot + full-screen

/// A static map preview for a location bubble. Uses `MKMapSnapshotter`
/// so the bubble shows a real map tile with a coral pin — no live `Map`
/// per bubble (which would be heavy in a scrolling list).
struct LocationSnapshot: View {
    let coordinate: CLLocationCoordinate2D
    var isLive: Bool = false

    @State private var image: UIImage?
    @State private var cam: MapCameraPosition

    init(coordinate: CLLocationCoordinate2D, isLive: Bool = false) {
        self.coordinate = coordinate
        self.isLive = isLive
        _cam = State(initialValue: .region(MKCoordinateRegion(
            center: coordinate,
            span: MKCoordinateSpan(latitudeDelta: 0.008, longitudeDelta: 0.008))))
    }

    var body: some View {
        ZStack {
            if isLive {
                // Live ("Трансляция"): a real, non-interactive map that smoothly
                // animates the pin to each new coordinate the sender broadcasts —
                // not a snapshot re-rendered (which flickered) every 10s.
                Map(position: $cam, interactionModes: []) {
                    Annotation("", coordinate: coordinate) {
                        Image(systemName: "location.fill")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(7)
                            .background(Color.pink, in: Circle())
                            .overlay(Circle().stroke(.white, lineWidth: 2))
                    }
                }
                .onChange(of: coordinate.latitude) { _, _ in
                    withAnimation(.easeInOut(duration: 0.9)) {
                        cam = .region(MKCoordinateRegion(
                            center: coordinate,
                            span: MKCoordinateSpan(latitudeDelta: 0.008, longitudeDelta: 0.008)))
                    }
                }
            } else {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Color(.tertiarySystemFill)
                    ProgressView()
                }
                Image(systemName: "mappin.circle.fill")
                    .font(.system(size: 30))
                    .foregroundStyle(.pink, .white)
                    .shadow(radius: 3)
                    .offset(y: -8)
            }
            if isLive {
                VStack {
                    HStack {
                        HStack(spacing: 4) {
                            Circle().fill(.green).frame(width: 7, height: 7)
                            Text("LIVE").font(.caption2.weight(.heavy)).foregroundStyle(.white)
                        }
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(.black.opacity(0.55), in: Capsule())
                        Spacer()
                    }
                    Spacer()
                }
                .padding(8)
            }
        }
        .task(id: "\(coordinate.latitude),\(coordinate.longitude)") {
            if !isLive { await snapshot() }
        }
    }

    /// Rendered map tiles cached by coordinate so scrolling past a location
    /// bubble doesn't re-run MKMapSnapshotter every time (that re-fetched tiles
    /// and stuttered the list). Live locations re-key as the pin moves.
    private static let cache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 120
        return c
    }()

    private func snapshot() async {
        let key = String(format: "%.5f,%.5f", coordinate.latitude, coordinate.longitude) as NSString
        if let cached = Self.cache.object(forKey: key) {
            image = cached
            return
        }
        let options = MKMapSnapshotter.Options()
        options.region = MKCoordinateRegion(center: coordinate,
                                            span: MKCoordinateSpan(latitudeDelta: 0.01, longitudeDelta: 0.01))
        options.size = CGSize(width: 240, height: 140)
        options.showsBuildings = true
        let snapshotter = MKMapSnapshotter(options: options)
        if let result = try? await snapshotter.start() {
            Self.cache.setObject(result.image, forKey: key)
            image = result.image
        }
    }
}

/// Full-screen interactive map for a tapped location bubble.
struct LocationFullScreen: View {
    let coordinate: CLLocationCoordinate2D
    let label: String?
    var isLive: Bool = false
    var onClose: () -> Void

    @State private var camera: MapCameraPosition

    init(coordinate: CLLocationCoordinate2D, label: String?, isLive: Bool = false, onClose: @escaping () -> Void) {
        self.coordinate = coordinate
        self.label = label
        self.isLive = isLive
        self.onClose = onClose
        _camera = State(initialValue: .region(MKCoordinateRegion(
            center: coordinate,
            span: MKCoordinateSpan(latitudeDelta: 0.01, longitudeDelta: 0.01))))
    }

    private var resolvedLabel: String {
        label?.isEmpty == false ? label! : t("chat.location", "Местоположение")
    }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Map(position: $camera) {
                Marker(resolvedLabel, coordinate: coordinate)
                    .tint(.pink)
            }
            .ignoresSafeArea()

            VStack(spacing: 12) {
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.primary)
                        .padding(10)
                        .background(.ultraThinMaterial, in: Circle())
                }
                Button { openInMaps(name: resolvedLabel) } label: {
                    Image(systemName: "arrow.triangle.turn.up.right.diamond.fill")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.primary)
                        .padding(10)
                        .background(.ultraThinMaterial, in: Circle())
                }
            }
            .padding()
        }
    }

    private func openInMaps(name: String) {
        let item = MKMapItem(placemark: MKPlacemark(coordinate: coordinate))
        item.name = name
        item.openInMaps()
    }
}

/// Large emoji rendering for an emoji-only message: each emoji that has an
/// animated counterpart in the catalog plays its GIF; the rest render as a big
/// glyph. Sized like Telegram — biggest for a single emoji.
private struct JumboEmojiView: View {
    let emojis: [String]
    @ObservedObject var store: AnimatedEmojiStore

    private var glyphSize: CGFloat {
        switch emojis.count {
        case 1:  return 94
        case 2:  return 66
        default: return 52
        }
    }

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(emojis.enumerated()), id: \.offset) { _, e in
                if let url = store.url(for: e) {
                    AnimatedImage(url: url, contentMode: .fit)
                        .frame(width: glyphSize, height: glyphSize)
                } else {
                    Text(e).font(.system(size: glyphSize * 0.92))
                }
            }
        }
        .padding(.vertical, 2)
    }
}
