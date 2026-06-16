import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

/// Telegram-style composer at the bottom of an owner's channel feed.
/// Supports text + a photo or video attachment (picked from the library),
/// a hold-to-record voice message, and an optional poll. When there's
/// nothing to send the send button becomes a press-and-hold mic.
/// Submission is awaited; the bar clears on success.
@MainActor
struct ChannelComposer: View {
    let authorName: String
    var submit: (_ text: String, _ media: [ChannelUploadFile], _ poll: ChannelPollPayload?) async -> Bool

    @State private var text = ""
    @State private var attachment: ChannelUploadFile?
    @State private var attachmentLabel = ""
    @State private var pickerItem: PhotosPickerItem?
    @State private var sending = false
    @State private var showPoll = false
    @State private var poll: ChannelPollPayload?
    @StateObject private var recorder = VoiceRecorder()
    @State private var micDenied = false
    @State private var startingVoice = false
    @State private var holdingMic = false

    /// True when there's text / an attachment / a poll to send. Drives the
    /// send-vs-mic swap, mirroring the RN inline composer.
    private var hasContent: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || attachment != nil
            || (poll?.isValid ?? false)
    }

    private var canSend: Bool { hasContent && !sending }

    var body: some View {
        VStack(spacing: 6) {
            if let attachment {
                attachmentChip(attachment)
            }
            if let poll, poll.isValid {
                pollChip(poll)
            }

            HStack(alignment: .bottom, spacing: 8) {
                Menu {
                    PhotosPicker(selection: $pickerItem, matching: .images) {
                        Label(t("attachment.photo", "Фото"), systemImage: "photo")
                    }
                    PhotosPicker(selection: $pickerItem, matching: .videos) {
                        Label(t("attachment.video", "Видео"), systemImage: "film")
                    }
                    Button { showPoll = true } label: {
                        Label(t("poll.title", "Опрос"), systemImage: "chart.bar")
                    }
                } label: {
                    Image(systemName: "paperclip")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                        .frame(width: 32, height: 32)
                }

                TextField(recorder.isRecording ? "\(t("composer.recording", "Запись…"))  \(timeString(recorder.elapsed))" : "Broadcast",
                          text: $text, axis: .vertical)
                    .lineLimit(1...5)
                    .disabled(recorder.isRecording)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))

                if sending {
                    ProgressView().frame(width: 36, height: 36)
                } else if hasContent {
                    Button {
                        Task { await send() }
                    } label: {
                        Image(systemName: "arrow.up")
                            .font(.headline)
                            .foregroundStyle(.white)
                            .frame(width: 36, height: 36)
                            .background(Color(red: 0.13, green: 0.62, blue: 0.85), in: Circle())
                    }
                    .pressable()
                } else {
                    micButton
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .onChange(of: pickerItem) { _, item in
            Task { await loadAttachment(item) }
        }
        .sheet(isPresented: $showPoll) {
            PollEditorSheet(poll: poll) { newPoll in
                poll = newPoll
                showPoll = false
            } onCancel: { showPoll = false }
        }
        .alert(t("composer.micTitle", "Микрофон"), isPresented: $micDenied) {
            Button(t("common.ok", "ОК"), role: .cancel) {}
        } message: {
            Text(t("composer.micDeniedMessage", "Разрешите доступ к микрофону в настройках, чтобы записать голосовое."))
        }
    }

    /// Press-and-hold mic — records a voice clip on hold, attaches it on
    /// release (drop too-short clips). Mirrors the RN inline composer's mic.
    private var micButton: some View {
        Image(systemName: "mic.fill")
            .font(.headline)
            .foregroundStyle(recorder.isRecording ? .white : Color.secondary)
            .frame(width: 36, height: 36)
            .background(recorder.isRecording ? Color(red: 1.0, green: 0.42, blue: 0.42) : Color.clear, in: Circle())
            .scaleEffect(recorder.isRecording ? 1.15 : 1)
            .animation(.spring(response: 0.25), value: recorder.isRecording)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        holdingMic = true
                        if !recorder.isRecording && !startingVoice {
                            startingVoice = true
                            Task { await startVoice() }
                        }
                    }
                    .onEnded { _ in
                        holdingMic = false
                        stopVoice()
                    }
            )
    }

    private func timeString(_ secs: Int) -> String {
        String(format: "%d:%02d", secs / 60, secs % 60)
    }

    private func startVoice() async {
        defer { startingVoice = false }
        guard await recorder.requestPermission() else { micDenied = true; return }
        // The finger may have lifted while the permission prompt was up —
        // don't start a recording nobody is holding.
        guard holdingMic else { return }
        recorder.start()
    }

    private func stopVoice() {
        startingVoice = false
        guard recorder.isRecording else { return }
        if let (data, _, _) = recorder.finish() {
            attachment = ChannelUploadFile(field: "audio", data: data,
                                           filename: "voice.m4a", mime: "audio/m4a")
            attachmentLabel = t("composer.voiceLabel", "Голосовое")
            pickerItem = nil
        }
    }

    private func attachmentChip(_ file: ChannelUploadFile) -> some View {
        HStack(spacing: 10) {
            Image(systemName: attachmentIcon(file.field))
                .foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 1) {
                Text(attachmentLabel).font(.caption.weight(.semibold))
                Text(file.filename).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Button { attachment = nil; pickerItem = nil } label: {
                Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
            }
        }
        .padding(8)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func attachmentIcon(_ field: String) -> String {
        switch field {
        case "image": return "photo"
        case "audio": return "waveform"
        default: return "film"
        }
    }

    private func pollChip(_ p: ChannelPollPayload) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "chart.bar").foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 1) {
                Text(t("poll.title", "Опрос")).font(.caption.weight(.semibold))
                Text(p.question).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Button { poll = nil } label: {
                Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
            }
        }
        .padding(8)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func loadAttachment(_ item: PhotosPickerItem?) async {
        guard let item, let data = try? await item.loadTransferable(type: Data.self) else { return }
        let isVideo = item.supportedContentTypes.contains { $0.conforms(to: .movie) }
        if isVideo {
            attachment = ChannelUploadFile(field: "video", data: data, filename: "post.mp4", mime: "video/mp4")
            attachmentLabel = t("attachment.video", "Видео")
        } else {
            let isPNG = data.starts(with: [0x89, 0x50, 0x4E, 0x47])
            attachment = ChannelUploadFile(field: "image", data: data,
                                           filename: isPNG ? "post.png" : "post.jpg",
                                           mime: isPNG ? "image/png" : "image/jpeg")
            attachmentLabel = t("attachment.photo", "Фото")
        }
    }

    private func send() async {
        sending = true
        let media = attachment.map { [$0] } ?? []
        let ok = await submit(text.trimmingCharacters(in: .whitespacesAndNewlines), media, poll)
        sending = false
        if ok {
            text = ""
            attachment = nil
            pickerItem = nil
            poll = nil
        }
    }
}

/// Sheet for building a poll attached to a post. Question + up to 10
/// options, with quiz / multi-choice / anonymity toggles.
@MainActor
struct PollEditorSheet: View {
    @State private var question: String
    @State private var options: [String]
    @State private var isQuiz: Bool
    @State private var multiChoice: Bool
    @State private var isAnonymous: Bool
    @State private var correctOption: Int?

    var onSave: (ChannelPollPayload) -> Void
    var onCancel: () -> Void

    init(poll: ChannelPollPayload?, onSave: @escaping (ChannelPollPayload) -> Void, onCancel: @escaping () -> Void) {
        _question = State(initialValue: poll?.question ?? "")
        _options = State(initialValue: poll?.options ?? ["", ""])
        _isQuiz = State(initialValue: poll?.isQuiz ?? false)
        _multiChoice = State(initialValue: poll?.multiChoice ?? false)
        _isAnonymous = State(initialValue: poll?.isAnonymous ?? true)
        _correctOption = State(initialValue: poll?.correctOption)
        self.onSave = onSave
        self.onCancel = onCancel
    }

    private var trimmedOptions: [String] {
        options.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
    }
    private var isValid: Bool {
        !question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && trimmedOptions.filter { !$0.isEmpty }.count >= 2
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(t("poll.questionSection", "Вопрос")) {
                    TextField(t("poll.questionPlaceholder", "Вопрос опроса"), text: $question, axis: .vertical)
                }

                Section(t("poll.optionsSection", "Варианты")) {
                    ForEach(options.indices, id: \.self) { i in
                        HStack {
                            if isQuiz {
                                Button {
                                    correctOption = (correctOption == i) ? nil : i
                                } label: {
                                    Image(systemName: correctOption == i ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(correctOption == i ? .green : .secondary)
                                }
                                .buttonStyle(.plain)
                            }
                            TextField("\(t("poll.option", "Вариант")) \(i + 1)", text: $options[i])
                        }
                    }
                    .onDelete { options.remove(atOffsets: $0) }
                    if options.count < 10 {
                        Button { options.append("") } label: {
                            Label(t("poll.addOption", "Добавить вариант"), systemImage: "plus")
                        }
                    }
                }

                Section {
                    Toggle(t("poll.quiz", "Викторина"), isOn: $isQuiz)
                    Toggle(t("poll.multiChoice", "Несколько ответов"), isOn: $multiChoice)
                    Toggle(t("poll.anonymous", "Анонимный опрос"), isOn: $isAnonymous)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .dismissKeyboardOnTap()
            .navigationTitle(t("poll.title", "Опрос"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(t("common.cancel", "Отмена"), action: onCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(t("publicProfile.done", "Готово")) {
                        onSave(ChannelPollPayload(
                            question: question.trimmingCharacters(in: .whitespacesAndNewlines),
                            options: trimmedOptions.filter { !$0.isEmpty },
                            isQuiz: isQuiz,
                            multiChoice: multiChoice,
                            isAnonymous: isAnonymous,
                            correctOption: isQuiz ? correctOption : nil
                        ))
                    }
                    .disabled(!isValid)
                }
            }
        }
        .presentationDetents([.large])
    }
}
