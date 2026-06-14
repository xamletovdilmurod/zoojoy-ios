import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

/// Telegram-style composer at the bottom of an owner's channel feed.
/// Supports text + a photo or video attachment (picked from the library)
/// + an optional poll. Submission is awaited; the bar clears on success.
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

    private var canSend: Bool {
        (!text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || attachment != nil
            || (poll?.isValid ?? false)) && !sending
    }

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
                        Label("Фото", systemImage: "photo")
                    }
                    PhotosPicker(selection: $pickerItem, matching: .videos) {
                        Label("Видео", systemImage: "film")
                    }
                    Button { showPoll = true } label: {
                        Label("Опрос", systemImage: "chart.bar")
                    }
                } label: {
                    Image(systemName: "paperclip")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                        .frame(width: 32, height: 32)
                }

                TextField("Broadcast", text: $text, axis: .vertical)
                    .lineLimit(1...5)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))

                Button {
                    Task { await send() }
                } label: {
                    if sending {
                        ProgressView()
                            .frame(width: 36, height: 36)
                    } else {
                        Image(systemName: "arrow.up")
                            .font(.headline)
                            .foregroundStyle(.white)
                            .frame(width: 36, height: 36)
                            .background(canSend ? Color(red: 0.13, green: 0.62, blue: 0.85) : Color(.systemGray3), in: Circle())
                    }
                }
                .disabled(!canSend)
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
    }

    private func attachmentChip(_ file: ChannelUploadFile) -> some View {
        HStack(spacing: 10) {
            Image(systemName: file.field == "image" ? "photo" : "film")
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

    private func pollChip(_ p: ChannelPollPayload) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "chart.bar").foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 1) {
                Text("Опрос").font(.caption.weight(.semibold))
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
            attachmentLabel = "Видео"
        } else {
            let isPNG = data.starts(with: [0x89, 0x50, 0x4E, 0x47])
            attachment = ChannelUploadFile(field: "image", data: data,
                                           filename: isPNG ? "post.png" : "post.jpg",
                                           mime: isPNG ? "image/png" : "image/jpeg")
            attachmentLabel = "Фото"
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
                Section("Вопрос") {
                    TextField("Вопрос опроса", text: $question, axis: .vertical)
                }

                Section("Варианты") {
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
                            TextField("Вариант \(i + 1)", text: $options[i])
                        }
                    }
                    .onDelete { options.remove(atOffsets: $0) }
                    if options.count < 10 {
                        Button { options.append("") } label: {
                            Label("Добавить вариант", systemImage: "plus")
                        }
                    }
                }

                Section {
                    Toggle("Викторина", isOn: $isQuiz)
                    Toggle("Несколько ответов", isOn: $multiChoice)
                    Toggle("Анонимный опрос", isOn: $isAnonymous)
                }
            }
            .navigationTitle("Опрос")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена", action: onCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово") {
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
