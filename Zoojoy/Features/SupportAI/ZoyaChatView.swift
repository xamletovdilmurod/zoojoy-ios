import SwiftUI
import PhotosUI

// MARK: - Palette (coral -> violet, matches the app's launch mark)

enum ZoyaTint {
    static let coral  = Color(red: 1.00, green: 0.42, blue: 0.42)   // #FF6B6B
    static let violet = Color(red: 0.49, green: 0.36, blue: 0.99)   // #7C5CFC
    static let grad = LinearGradient(colors: [coral, violet],
                                     startPoint: .topLeading, endPoint: .bottomTrailing)
}

// MARK: - Model

struct ZoyaMessage: Identifiable, Equatable {
    enum Role { case user, assistant }
    let id = UUID()
    let role: Role
    var text: String
    var image: UIImage? = nil
}

struct ZoyaConversation: Identifiable, Equatable {
    let id: UUID
    var title: String
    var messages: [ZoyaMessage]
    var updatedAt: Date
}

@MainActor
final class ZoyaChatModel: ObservableObject {
    /// Shared so conversations survive closing/re-opening the cover.
    static let shared = ZoyaChatModel()

    @Published var conversations: [ZoyaConversation] = []
    @Published var currentId: UUID = UUID()
    @Published var input = ""
    @Published var sending = false
    @Published var assistantName = "Zoya"
    @Published var pendingImage: UIImage?

    private let saveKey = "zoya.conversations.v1"
    private var newTitle: String { t("zoya.newChat", "Новый чат") }

    init() {
        restore()
        if conversations.isEmpty { conversations = [ZoyaConversation(id: UUID(), title: newTitle, messages: [], updatedAt: .now)] }
        currentId = conversations.first!.id
        greetIfEmpty()
    }

    // MARK: - Current conversation as a mutable proxy
    private var idx: Int { conversations.firstIndex { $0.id == currentId } ?? 0 }
    var messages: [ZoyaMessage] {
        get { conversations.indices.contains(idx) ? conversations[idx].messages : [] }
        set {
            guard conversations.indices.contains(idx) else { return }
            conversations[idx].messages = newValue
            conversations[idx].updatedAt = .now
            if conversations[idx].title == newTitle, let first = newValue.first(where: { $0.role == .user }), !first.text.isEmpty {
                conversations[idx].title = String(first.text.prefix(40))
            }
            persist()
        }
    }

    // MARK: - Conversation management (ChatGPT-style)
    func newConversation() {
        let c = ZoyaConversation(id: UUID(), title: newTitle, messages: [], updatedAt: .now)
        conversations.insert(c, at: 0)
        currentId = c.id
        greetIfEmpty()
        persist()
    }
    func select(_ id: UUID) { currentId = id }
    func delete(_ id: UUID) {
        conversations.removeAll { $0.id == id }
        if conversations.isEmpty { conversations = [ZoyaConversation(id: UUID(), title: newTitle, messages: [], updatedAt: .now)] }
        if !conversations.contains(where: { $0.id == currentId }) { currentId = conversations.first!.id }
        greetIfEmpty(); persist()
    }
    func clearHistory() { conversations = []; newConversation() }

    /// Streaming-time mutation: grow the last bubble WITHOUT re-encoding the
    /// whole store per token; callers persist() once when the stream ends.
    func appendStreamDelta(_ piece: String) {
        guard conversations.indices.contains(idx),
              let last = conversations[idx].messages.indices.last else { return }
        conversations[idx].messages[last].text += piece
    }
    func persistNow() { persist() }

    private struct MRow: Codable { let role: String; let text: String }
    private struct CRow: Codable { let id: UUID; let title: String; let messages: [MRow]; let updatedAt: Date }
    private func persist() {
        let rows = conversations.map { c in
            CRow(id: c.id, title: c.title,
                 messages: c.messages.map { MRow(role: $0.role == .user ? "user" : "assistant", text: $0.text) },
                 updatedAt: c.updatedAt) }
        if let d = try? JSONEncoder().encode(rows) { UserDefaults.standard.set(d, forKey: saveKey) }
    }
    private func restore() {
        guard let d = UserDefaults.standard.data(forKey: saveKey),
              let rows = try? JSONDecoder().decode([CRow].self, from: d) else { return }
        conversations = rows.map { r in
            ZoyaConversation(id: r.id, title: r.title,
                             messages: r.messages.map { ZoyaMessage(role: $0.role == "user" ? .user : .assistant, text: $0.text) },
                             updatedAt: r.updatedAt) }
    }

    private func turns() -> [SupportAIAPI.Turn] {
        messages.map { .init(role: $0.role == .user ? "user" : "assistant", content: $0.text) }
    }

    func greetIfEmpty() {
        guard messages.isEmpty else { return }
        messages.append(.init(role: .assistant,
            text: t("zoya.greeting", "Привет! Я Zoya — помощник Zoojoy. Спросите, как добавить питомца, про усыновление, чаты, аккаунт — или пришлите фото. 🐾")))
    }

    func send() {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let img = pendingImage
        guard (!text.isEmpty || img != nil), !sending else { return }
        input = ""; pendingImage = nil
        let history = turns()
        messages.append(.init(role: .user, text: text.isEmpty ? t("zoya.photoMsg", "📷 Фото") : text, image: img))
        let b64 = img.flatMap { $0.jpegData(compressionQuality: 0.6)?.base64EncodedString() }
        deliver(text, history: history, image: b64)
    }

    func sendVoice(_ text: String) async -> String? {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        let history = turns()
        messages.append(.init(role: .user, text: clean))
        // On-device Zoya first — offline + private; server on a miss.
        if ZoyaLocalEngine.shared.canAnswerLocally(clean) {
            let hist = history.map { (role: $0.role, text: $0.content) }
            var started = false
            let full = await ZoyaLocalEngine.shared.answer(clean, history: hist) { piece in
                if !started { started = true; self.messages.append(.init(role: .assistant, text: piece)) }
                else { self.appendStreamDelta(piece) }
            }
            if let full, !full.isEmpty { self.persistNow(); return full }
        }
        return await deliverAwaiting(clean, history: history, image: nil)
    }

    /// Voice-mode send: streams the reply and hands out SENTENCE-sized chunks
    /// as they complete, so speech can start ~seconds in instead of waiting
    /// for the whole answer. Returns the full reply (or nil on total failure).
    /// Tries on-device Zoya FIRST (offline, private, instant) exactly like the
    /// text chat's `deliver`; only falls through to server streaming on a miss.
    func streamVoice(_ text: String, onChunk: @escaping (String) -> Void) async -> String? {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        let history = turns()
        messages.append(.init(role: .user, text: clean))
        var full = ""
        var buf = ""
        var appended = false
        let boundaries: Set<Character> = [".", "!", "?", "…", "\n"]
        func flushSentences(force: Bool = false) {
            if force {
                let piece = buf.trimmingCharacters(in: .whitespacesAndNewlines)
                buf = ""
                if !piece.isEmpty { onChunk(piece) }
                return
            }
            while let cut = buf.lastIndex(where: { boundaries.contains($0) }),
                  buf.distance(from: buf.startIndex, to: cut) >= 15 {
                let piece = String(buf[...cut]).trimmingCharacters(in: .whitespacesAndNewlines)
                buf = String(buf[buf.index(after: cut)...])
                if !piece.isEmpty { onChunk(piece) }
            }
        }
        func ingest(_ d: String) {
            full += d
            buf += d
            if !appended {
                appended = true
                messages.append(.init(role: .assistant, text: d))
            } else {
                appendStreamDelta(d)
            }
            flushSentences()
        }

        // On-device Zoya first — offline, private; in-scope queries only.
        if ZoyaLocalEngine.shared.canAnswerLocally(clean) {
            let hist = history.map { (role: $0.role, text: $0.content) }
            let local = await ZoyaLocalEngine.shared.answer(clean, history: hist) { piece in ingest(piece) }
            if let local, !local.isEmpty { flushSentences(force: true); persistNow(); return full }
        }

        do {
            for try await event in SupportAIAPI.stream(clean, history: history, image: nil) {
                switch event {
                case .delta(let d):
                    ingest(d)
                case .status:
                    break
                case .done:
                    break
                case .failure(let msg):
                    if !appended { messages.append(.init(role: .assistant, text: msg)) }
                }
            }
            flushSentences(force: true)
            persistNow()
            if appended { return full }
        } catch {
            if appended { flushSentences(force: true); persistNow(); return full }
        }
        // Stream never produced anything — fall back to the plain call.
        let reply = await deliverAwaiting(clean, history: history, image: nil)
        if let reply { onChunk(reply) }
        return reply
    }

    private func deliver(_ text: String, history: [SupportAIAPI.Turn], image: String?) {
        sending = true
        Task {
            // On-device Zoya first — offline, instant, private. Only when the local
            // model is loaded, the query is in scope, and there's no image (images
            // need the server's vision tool). Falls through to server on a miss.
            if image == nil, ZoyaLocalEngine.shared.canAnswerLocally(text) {
                let hist = history.map { (role: $0.role, text: $0.content) }
                var started = false
                let full = await ZoyaLocalEngine.shared.answer(text, history: hist) { piece in
                    if !started {
                        started = true; self.sending = false
                        self.messages.append(.init(role: .assistant, text: piece))
                    } else {
                        self.appendStreamDelta(piece)
                    }
                }
                if let full, !full.isEmpty { self.sending = false; self.persistNow(); return }
            }
            // Live-typing path: tokens land in the bubble as Zoya writes them.
            // Any failure BEFORE the first token falls back to the plain call.
            var streamedAny = false
            do {
                for try await event in SupportAIAPI.stream(text, history: history, image: image) {
                    switch event {
                    case .delta(let piece):
                        if !streamedAny {
                            streamedAny = true
                            sending = false
                            messages.append(.init(role: .assistant, text: piece))
                        } else {
                            appendStreamDelta(piece)
                        }
                    case .status:
                        break
                    case .done:
                        sending = false
                        persistNow()
                    case .failure(let msg):
                        if !streamedAny {
                            sending = false
                            streamedAny = true
                            messages.append(.init(role: .assistant, text: msg))
                        }
                    }
                }
                sending = false
                if streamedAny { return }
            } catch {
                if streamedAny { sending = false; return }
            }
            _ = await deliverAwaiting(text, history: history, image: image)
        }
    }

    @discardableResult
    private func deliverAwaiting(_ text: String, history: [SupportAIAPI.Turn], image: String?) async -> String? {
        sending = true
        defer { sending = false }
        do {
            let r = try await SupportAIAPI.send(text, history: history, image: image)
            if let name = r.assistant, !name.isEmpty { assistantName = name }
            let reply = (r.reply?.isEmpty == false ? r.reply : nil) ?? r.detail
                ?? t("zoya.empty", "Хм, не совсем понял. Переформулируйте, пожалуйста.")
            messages.append(.init(role: .assistant, text: reply))
            return reply
        } catch {
            let msg = t("zoya.error", "Не удалось связаться с ассистентом. Попробуйте позже.")
            messages.append(.init(role: .assistant, text: msg))
            return nil
        }
    }
}

// MARK: - Animated orb (used by the floating button + the talk screen)

struct ZoyaOrb: View {
    var size: CGFloat = 56
    var active: Bool = true          // pulses while true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulse = false

    var body: some View {
        ZStack {
            Circle().fill(ZoyaTint.grad)
            Circle()
                .stroke(.white.opacity(0.35), lineWidth: size * 0.03)
                .scaleEffect(pulse ? 1.12 : 0.92)
                .opacity(pulse ? 0 : 0.8)
            Image(systemName: "bubbles.and.sparkles.fill")
                .font(.system(size: size * 0.52, weight: .bold))
                .foregroundStyle(.white)
                .scaleEffect(pulse ? 1.08 : 1.0)
        }
        .frame(width: size, height: size)
        .shadow(color: ZoyaTint.violet.opacity(0.45), radius: size * 0.22, y: size * 0.1)
        .onAppear {
            guard active, !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 1.6).repeatForever(autoreverses: true)) { pulse = true }
        }
    }
}

// MARK: - Floating button (over the tab bar)

struct ZoyaFloatingButton: View {
    let action: () -> Void
    var body: some View {
        Button(action: action) { ZoyaOrb(size: 58) }
            .buttonStyle(.plain)
            .accessibilityLabel(t("zoya.open", "Спросить Zoya"))
    }
}

// MARK: - Chat page (floats over the bottom menu as a cover)

struct ZoyaChatView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var model = ZoyaChatModel.shared
    @State private var showTalk = false
    @State private var showConversations = false
    @State private var photoItem: PhotosPickerItem?
    @FocusState private var inputFocused: Bool
    @AppStorage("zoya.aiConsent.v1") private var aiConsented = false
    @State private var showConsent = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ZoyaModelBanner()
                messagesList
                if let img = model.pendingImage { attachmentChip(img) }
                inputBar
            }
            .background(Color(.systemGroupedBackground).ignoresSafeArea())
            .navigationTitle(model.assistantName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { showConversations = true } label: { Image(systemName: "line.3.horizontal") }
                        .accessibilityLabel(t("zoya.conversations", "Мои чаты с Zoya"))
                }
                ToolbarItem(placement: .principal) { Text(model.assistantName).font(.headline) }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button { model.newConversation() } label: { Image(systemName: "square.and.pencil") }
                        .accessibilityLabel(t("zoya.newChat", "Новый чат"))
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                        .accessibilityLabel(t("common.close", "Закрыть"))
                }
            }
            .sheet(isPresented: $showTalk) { ZoyaTalkView(model: model) }
            .sheet(isPresented: $showConversations) { ZoyaConversationsDrawer(model: model, isPresented: $showConversations) }
            .fullScreenCover(isPresented: $showConsent) {
                ZoyaConsentSheet(
                    onAccept: { aiConsented = true; showConsent = false },
                    onDecline: { showConsent = false; dismiss() }
                )
            }
            .onAppear {
                model.greetIfEmpty()
                if !aiConsented { showConsent = true }
            }
            .task { await ZoyaLocalEngine.shared.prepare() }
            .onChange(of: photoItem) { _, item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self),
                       let ui = UIImage(data: data) {
                        model.pendingImage = ui
                    }
                }
            }
        }
    }

    private var messagesList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 12) {
                    ForEach(model.messages) { ZoyaBubble(message: $0) }
                    if model.sending { TypingRow().id("typing") }
                    Color.clear.frame(height: 1).id("bottom")
                }
                .padding(.horizontal, 14).padding(.vertical, 16)
            }
            .onChange(of: model.messages.count) { _, _ in
                withAnimation(.easeOut) { proxy.scrollTo("bottom", anchor: .bottom) }
            }
            .onChange(of: model.sending) { _, _ in
                withAnimation(.easeOut) { proxy.scrollTo("bottom", anchor: .bottom) }
            }
        }
    }

    private func attachmentChip(_ img: UIImage) -> some View {
        HStack {
            Image(uiImage: img).resizable().scaledToFill()
                .frame(width: 44, height: 44).clipShape(RoundedRectangle(cornerRadius: 8))
            Text(t("zoya.attached", "Фото прикреплено")).font(.footnote).foregroundStyle(.secondary)
            Spacer()
            Button { model.pendingImage = nil } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
        }
        .padding(.horizontal, 14).padding(.vertical, 6)
    }

    private var inputBar: some View {
        HStack(spacing: 10) {
            PhotosPicker(selection: $photoItem, matching: .images) {
                Image(systemName: "paperclip").font(.title3).foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                TextField(t("zoya.placeholder", "Спросите Zoya…"), text: $model.input, axis: .vertical)
                    .lineLimit(1...5)
                    .focused($inputFocused)
                Button { showTalk = true } label: {
                    Image(systemName: "waveform")
                        .font(.title3)
                        .foregroundStyle(ZoyaTint.violet)
                        .symbolEffect(.pulse)
                }
                .accessibilityLabel(t("zoya.talk", "Голосовой режим"))
            }
            .padding(.horizontal, 14).padding(.vertical, 9)
            .background(Color(.secondarySystemGroupedBackground), in: Capsule())

            Button(action: model.send) {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.system(size: 32))
                    .foregroundStyle(canSend ? AnyShapeStyle(ZoyaTint.grad) : AnyShapeStyle(Color.secondary.opacity(0.4)))
            }
            .disabled(!canSend)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(.thinMaterial)
    }

    private var canSend: Bool {
        !model.input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !model.sending
    }
}

// MARK: - Conversations drawer (ChatGPT-style manager)

private struct ZoyaConversationsDrawer: View {
    @ObservedObject var model: ZoyaChatModel
    @Binding var isPresented: Bool
    var body: some View {
        NavigationStack {
            List {
                Button {
                    model.newConversation(); isPresented = false
                } label: {
                    Label(t("zoya.newChat", "Новый чат"), systemImage: "square.and.pencil")
                        .foregroundStyle(ZoyaTint.violet).fontWeight(.semibold)
                }
                Section(t("zoya.myChats", "Мои чаты")) {
                    ForEach(model.conversations) { c in
                        Button { model.select(c.id); isPresented = false } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(c.title).lineLimit(1).foregroundStyle(.primary)
                                    if let last = c.messages.last(where: { !$0.text.isEmpty }) {
                                        Text(last.text).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                    }
                                }
                                Spacer()
                                if c.id == model.currentId {
                                    Image(systemName: "checkmark.circle.fill").foregroundStyle(ZoyaTint.violet)
                                }
                            }
                        }
                    }
                    .onDelete { offsets in
                        offsets.map { model.conversations[$0].id }.forEach { model.delete($0) }
                    }
                }
            }
            .navigationTitle(t("zoya.conversations", "Чаты с Zoya"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(t("common.done", "Готово")) { isPresented = false }
                }
            }
        }
    }
}

// MARK: - Bubbles

private struct ZoyaBubble: View {
    let message: ZoyaMessage
    var mine: Bool { message.role == .user }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            if mine { Spacer(minLength: 40) }
            VStack(alignment: mine ? .trailing : .leading, spacing: 6) {
                if let img = message.image {
                    Image(uiImage: img).resizable().scaledToFill()
                        .frame(maxWidth: 220, maxHeight: 220)
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                }
                if !message.text.isEmpty {
                    Text(message.text)
                        .foregroundStyle(mine ? .white : .primary)
                        .padding(.horizontal, 14).padding(.vertical, 10)
                        .background(
                            mine ? AnyShapeStyle(ZoyaTint.grad)
                                 : AnyShapeStyle(Color(.secondarySystemGroupedBackground)),
                            in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
            }
            if !mine { Spacer(minLength: 40) }
        }
    }
}

private struct TypingRow: View {
    @State private var anim = false
    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                Text(t("zoya.thinking", "Zoya думает"))
                    .font(.footnote).foregroundStyle(.secondary)
                HStack(spacing: 4) {
                    ForEach(0..<3) { i in
                        Circle().fill(ZoyaTint.violet)
                            .frame(width: 6, height: 6)
                            .scaleEffect(anim ? 1.0 : 0.35)
                            .opacity(anim ? 1 : 0.3)
                            .animation(.easeInOut(duration: 0.6).repeatForever(autoreverses: true)
                                        .delay(Double(i) * 0.18), value: anim)
                    }
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .background(Color(.secondarySystemGroupedBackground), in: Capsule())
            Spacer(minLength: 40)
        }
        .onAppear { anim = true }
    }
}
