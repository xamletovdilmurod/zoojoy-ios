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

@MainActor
final class ZoyaChatModel: ObservableObject {
    /// Shared so the conversation survives closing/re-opening the cover.
    static let shared = ZoyaChatModel()

    @Published var messages: [ZoyaMessage] = [] { didSet { persist() } }
    @Published var input = ""
    @Published var sending = false
    @Published var assistantName = "Zoya"
    @Published var pendingImage: UIImage?

    private let saveKey = "zoya.chat.history.v1"
    init() { restore() }

    private struct Row: Codable { let role: String; let text: String }
    private func persist() {
        let rows = messages.map { Row(role: $0.role == .user ? "user" : "assistant", text: $0.text) }
        if let data = try? JSONEncoder().encode(rows) { UserDefaults.standard.set(data, forKey: saveKey) }
    }
    private func restore() {
        guard let data = UserDefaults.standard.data(forKey: saveKey),
              let rows = try? JSONDecoder().decode([Row].self, from: data) else { return }
        messages = rows.map { ZoyaMessage(role: $0.role == "user" ? .user : .assistant, text: $0.text) }
    }

    /// Called from Settings → "Очистить чат с Zoya".
    func clearHistory() { messages = [] }

    private func turns() -> [SupportAIAPI.Turn] {
        messages.map { .init(role: $0.role == .user ? "user" : "assistant", content: $0.text) }
    }

    func greetIfEmpty() {
        guard messages.isEmpty else { return }
        messages.append(.init(role: .assistant,
            text: t("zoya.greeting", "Привет! Я Zoya — помощник Zoojoy. Спросите, как добавить питомца, про усыновление, чаты или ваш аккаунт. 🐾")))
    }

    func send() {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !sending else { return }
        let img = pendingImage
        input = ""; pendingImage = nil
        let history = turns()
        messages.append(.init(role: .user, text: text, image: img))
        deliver(text, history: history)
    }

    /// Used by the voice screen: append the spoken turn and return the reply
    /// text so it can be read aloud. Returns nil on failure.
    func sendVoice(_ text: String) async -> String? {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        let history = turns()
        messages.append(.init(role: .user, text: clean))
        return await deliverAwaiting(clean, history: history)
    }

    private func deliver(_ text: String, history: [SupportAIAPI.Turn]) {
        sending = true
        Task { _ = await deliverAwaiting(text, history: history) }
    }

    @discardableResult
    private func deliverAwaiting(_ text: String, history: [SupportAIAPI.Turn]) async -> String? {
        sending = true
        defer { sending = false }
        do {
            let r = try await SupportAIAPI.send(text, history: history)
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
    @State private var photoItem: PhotosPickerItem?
    @FocusState private var inputFocused: Bool

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                messagesList
                if let img = model.pendingImage { attachmentChip(img) }
                inputBar
            }
            .background(Color(.systemGroupedBackground).ignoresSafeArea())
            .navigationTitle(model.assistantName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Text(model.assistantName).font(.headline)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                }
            }
            .sheet(isPresented: $showTalk) { ZoyaTalkView(model: model) }
            .onAppear { model.greetIfEmpty() }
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
