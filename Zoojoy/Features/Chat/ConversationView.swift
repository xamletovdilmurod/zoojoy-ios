import SwiftUI
import PhotosUI

/// One chat thread. Public entry: `ConversationView(conversationId:)`.
///
/// Layout: a scrolling message list (oldest at top, newest at the bottom,
/// auto-scrolled into view), a reply/edit preview strip, and the composer.
struct ConversationView: View {
    @StateObject private var model: ConversationViewModel
    @EnvironmentObject private var auth: AuthStore
    @Environment(\.dismiss) private var dismiss

    @State private var photoItem: PhotosPickerItem?
    @State private var showCircleRecorder = false
    @State private var deleteCandidate: Message?
    @StateObject private var voice = VoiceRecorder()
    @State private var micDenied = false

    init(conversationId: Int) {
        _model = StateObject(wrappedValue: ConversationViewModel(conversationId: conversationId))
    }

    var body: some View {
        VStack(spacing: 0) {
            messageList
            if model.isIncomingRequest {
                incomingRequestBar
            } else if model.isOutgoingRequest {
                outgoingRequestStrip
            } else {
                composerBar
            }
        }
        .navigationTitle(model.headerTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) { header }
        }
        .task {
            if case let .signedIn(user) = auth.phase {
                model.start(meId: user.id, meUser: ChatUser(id: user.id,
                                                            username: user.username,
                                                            displayName: user.displayName,
                                                            avatarUrl: user.avatarUrl))
            } else {
                model.start(meId: nil, meUser: nil)
            }
        }
        .onDisappear { model.stop() }
        .onChange(of: photoItem) { _, item in handlePhoto(item) }
        .confirmationDialog("Удалить сообщение?",
                            isPresented: Binding(get: { deleteCandidate != nil },
                                                 set: { if !$0 { deleteCandidate = nil } }),
                            titleVisibility: .visible) {
            Button("Удалить", role: .destructive) {
                if let m = deleteCandidate { model.delete(m) }
                deleteCandidate = nil
            }
            Button("Отмена", role: .cancel) { deleteCandidate = nil }
        } message: {
            Text("Его больше не увидишь ни ты, ни собеседник.")
        }
        .sheet(isPresented: $showCircleRecorder) {
            CircleRecorderView(conversationId: model.conversationId) { _ in
                showCircleRecorder = false
                Task { await model.loadMessages() }
            }
        }
    }

    // MARK: - Header

    private var header: some View {
        VStack(spacing: 1) {
            Text(model.headerTitle).font(.headline).lineLimit(1)
            if let sub = model.headerSubtitle {
                Text(sub)
                    .font(.caption2)
                    .foregroundStyle(sub == "в сети" ? Color.green : .secondary)
            }
        }
    }

    // MARK: - Message list

    private var messageList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 4) {
                    if model.loading && model.messages.isEmpty {
                        MessageSkeletonList()
                    } else if model.messages.isEmpty {
                        emptyState
                    }
                    ForEach(model.daySections) { section in
                        Text(section.label)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 6)
                        ForEach(section.messages) { msg in
                            MessageBubble(
                                message: msg,
                                mine: model.isMine(msg),
                                replyPreview: model.replyPreview(for: msg),
                                onReact: { emoji in model.toggleReaction(msg, emoji: emoji) },
                                onReply: { model.replyTarget = msg },
                                onEdit: { model.beginEdit(msg) },
                                onDelete: { deleteCandidate = msg },
                                onRetry: { model.retry(msg) }
                            )
                            .id(msg.stableKey)
                        }
                    }
                    Color.clear.frame(height: 1).id(bottomAnchor)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Color(.systemGroupedBackground))
            .onChange(of: model.messages.count) { _, _ in
                withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(bottomAnchor, anchor: .bottom) }
            }
            .onChange(of: model.loading) { _, isLoading in
                if !isLoading { proxy.scrollTo(bottomAnchor, anchor: .bottom) }
            }
        }
    }

    private let bottomAnchor = "chat-bottom-anchor"

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "bubble.left.and.bubble.right")
                .font(.system(size: 38))
                .foregroundStyle(Color(red: 1, green: 0.72, blue: 0.6))
            Text("Напиши первое сообщение").font(.headline)
            Text("Будь вежлив — это первое впечатление")
                .font(.subheadline).foregroundStyle(.secondary)
        }
        .padding(.top, 60)
    }

    // MARK: - Message-request banners

    /// Shown to the recipient of a pending request — Accept / Decline.
    /// Declining pops the screen; the composer is hidden until accepted.
    private var incomingRequestBar: some View {
        VStack(spacing: 12) {
            Text("\(model.headerTitle) хочет начать переписку")
                .font(.subheadline)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            HStack(spacing: 10) {
                Button {
                    Task { if await model.declineRequest() { dismiss() } }
                } label: {
                    Text("Отклонить")
                        .font(.subheadline.weight(.bold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(model.requestBusy)

                Button {
                    model.acceptRequest()
                } label: {
                    Text("Принять")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(Color.pink, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(model.requestBusy)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .background(.bar)
    }

    /// Shown to the initiator of a pending request — passive waiting state.
    private var outgoingRequestStrip: some View {
        Text("⏳ Запрос на переписку отправлен. Дождитесь подтверждения.")
            .font(.subheadline)
            .multilineTextAlignment(.center)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 16)
            .padding(.vertical, 16)
            .background(.bar)
    }

    // MARK: - Composer

    private var composerBar: some View {
        VStack(spacing: 0) {
            if let reply = model.replyTarget {
                previewStrip(icon: "arrowshape.turn.up.left",
                             title: "В ответ: \(reply.sender?.name ?? "")",
                             body: reply.previewText) { model.replyTarget = nil }
            }
            if let edit = model.editTarget {
                previewStrip(icon: "pencil",
                             title: "Редактирование",
                             body: edit.text) { model.cancelEdit() }
            }
            Divider()
            if voice.isRecording {
                recordingBar
            } else {
                HStack(spacing: 8) {
                    PhotosPicker(selection: $photoItem, matching: .images) {
                        Image(systemName: "paperclip").font(.title3).foregroundStyle(.secondary)
                    }
                    TextField(model.editTarget != nil ? "Измени сообщение..." : "Сообщение...",
                              text: $model.draft, axis: .vertical)
                        .textFieldStyle(.plain)
                        .lineLimit(1...5)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Color(.secondarySystemBackground), in: Capsule())
                        .onChange(of: model.draft) { _, _ in model.noteTyping() }

                    if model.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Button { showCircleRecorder = true } label: {
                            Image(systemName: "video.circle").font(.title2).foregroundStyle(.pink)
                        }
                        micButton
                    } else {
                        Button { model.sendText() } label: {
                            Image(systemName: "arrow.up.circle.fill").font(.title).foregroundStyle(.pink)
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
            }
        }
        .background(.bar)
    }

    // MARK: - Voice recording

    /// Press-and-hold to record, release to send. Mirrors the RN
    /// hold-to-talk mic.
    private var micButton: some View {
        Image(systemName: "mic.fill")
            .font(.title2)
            .foregroundStyle(.pink)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in if !voice.isRecording { beginRecording() } }
                    .onEnded { _ in endRecording(send: true) }
            )
            .alert("Доступ к микрофону", isPresented: $micDenied) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Разрешите доступ к микрофону в Настройках.")
            }
    }

    private var recordingBar: some View {
        HStack(spacing: 10) {
            Button { endRecording(send: false) } label: {
                Image(systemName: "trash").foregroundStyle(.red)
            }
            Circle().fill(.red).frame(width: 9, height: 9)
            Text("Запись… \(VoiceMessageView.fmt(voice.elapsed))")
                .font(.subheadline).foregroundStyle(.secondary)
            Spacer()
            Button { endRecording(send: true) } label: {
                Image(systemName: "arrow.up.circle.fill").font(.title).foregroundStyle(.pink)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    private func beginRecording() {
        Task {
            if await voice.requestPermission() {
                voice.start()
            } else {
                micDenied = true
            }
        }
    }

    private func endRecording(send: Bool) {
        guard voice.isRecording else { return }
        if send, let (data, url, secs) = voice.finish() {
            model.sendVoice(data: data, localURL: url, duration: secs)
        } else {
            voice.cancel()
        }
    }

    private func previewStrip(icon: String, title: String, body: String, onClose: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon).foregroundStyle(.pink)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.caption.bold()).foregroundStyle(.pink)
                Text(body).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Button { onClose() } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color(.secondarySystemBackground))
    }

    // MARK: - Photo handling

    private func handlePhoto(_ item: PhotosPickerItem?) {
        guard let item else { return }
        Task {
            guard let data = try? await item.loadTransferable(type: Data.self) else { return }
            // Persist to a temp file so the optimistic bubble can show it.
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent(UUID().uuidString + ".jpg")
            try? data.write(to: url)
            model.sendImage(data: data, localURL: url, mime: "image/jpeg", filename: "photo.jpg")
            photoItem = nil
        }
    }
}

// MARK: - Cold-load skeleton

/// Chat-bubble skeleton shown only on a cold open (no cached thread).
/// Alternating left/right capsules of varied widths read as a half-loaded
/// conversation instead of a blank spinner.
private struct MessageSkeletonList: View {
    private let rows: [(mine: Bool, width: CGFloat)] = [
        (false, 180), (false, 120), (true, 150), (false, 210),
        (true, 90), (true, 170), (false, 140), (true, 110),
    ]

    var body: some View {
        VStack(spacing: 10) {
            ForEach(rows.indices, id: \.self) { i in
                let row = rows[i]
                HStack {
                    if row.mine { Spacer(minLength: 60) }
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(Color(.systemGray5))
                        .frame(width: row.width, height: 34)
                    if !row.mine { Spacer(minLength: 60) }
                }
            }
        }
        .padding(.horizontal, 6)
        .padding(.top, 16)
        .shimmering()
        .accessibilityHidden(true)
    }
}
