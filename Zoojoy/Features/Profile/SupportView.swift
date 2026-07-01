import SwiftUI
import PhotosUI

@MainActor
final class SupportViewModel: ObservableObject {
    @Published var messages: [SupportMessage] = []
    @Published var localImages: [Int: Data] = [:]
    @Published var draft = ""
    @Published var pendingImageItem: PhotosPickerItem? { didSet { Task { await loadPendingImage() } } }
    @Published var pendingImageData: Data?
    @Published var loading = false
    @Published var error: String?
    @Published var awaitingReply = false

    private var pollTask: Task<Void, Never>?
    private var awaitStaffBaseline = 0
    private var awaitToken = 0

    func startPolling() async {
        await load()
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3))
                await self?.load(silent: true)
            }
        }
    }

    func stopPolling() { pollTask?.cancel(); pollTask = nil }

    func load(silent: Bool = false) async {
        if !silent { loading = true }
        do {
            let fresh = try await ProfileAPI.getSupportMessages()
            let confirmedText = Set(fresh.compactMap { $0.sender != nil ? $0.text : nil })
            let cutoff = Date().addingTimeInterval(-30)
            let pending = messages.filter { msg in
                guard msg.id < 0 else { return false }
                if let t = msg.text, confirmedText.contains(t) { return false }
                if let at = msg.createdAt, at < cutoff { return false }
                return true
            }
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                messages = fresh + pending
            }
            if awaitingReply, messages.filter({ $0.isFromStaff }).count > awaitStaffBaseline {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { awaitingReply = false }
            }
            let live = Set(messages.map(\.id))
            localImages = localImages.filter { live.contains($0.key) }
        }
        catch { if !silent { self.error = zjErrorMessage(error) } }
        if !silent { loading = false }
    }

    private func loadPendingImage() async {
        pendingImageData = await ProfilePhotoLoader.load(pendingImageItem)
    }

    func send(myId: Int?) async {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty || pendingImageData != nil else { return }
        let image = pendingImageData
        let savedDraft = draft
        let savedItem = pendingImageItem
        let optimisticId = -Int(Date().timeIntervalSince1970 * 1000)
        let optimistic = SupportMessage(id: optimisticId,
                                        text: text.isEmpty ? nil : text,
                                        isFromStaff: false,
                                        createdAt: Date(),
                                        sender: myId.map { SupportMessage.Sender(id: $0) })
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
            draft = ""; pendingImageData = nil; pendingImageItem = nil
            if let image { localImages[optimisticId] = image }
            messages.append(optimistic)
        }
        awaitStaffBaseline = messages.filter { $0.isFromStaff }.count
        awaitToken &+= 1
        let awaitTok = awaitToken
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { awaitingReply = true }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(120))
            guard let self, self.awaitToken == awaitTok else { return }
            withAnimation { self.awaitingReply = false }
        }
        do {
            if let image {
                _ = try await ProfileAPI.sendSupportMessage(text: text, image: image)
            } else {
                _ = try await ProfileAPI.sendSupportMessage(text: text)
            }
        } catch {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                messages.removeAll { $0.id == optimisticId }
                localImages[optimisticId] = nil
                draft = savedDraft
                pendingImageData = image
                pendingImageItem = savedItem
                awaitingReply = false
            }
            self.error = zjErrorMessage(error)
        }
    }
}

extension SupportMessage {
    /// Local optimistic construction (the synthesized memberwise init is
    /// suppressed by the custom decoder init). Carries a negative `id` so the
    /// 3s poll can reconcile it against the server copy.
    init(id: Int, text: String?, isFromStaff: Bool, createdAt: Date?, sender: Sender?) {
        self.id = id
        self.text = text
        self.image = nil
        self.isFromStaff = isFromStaff
        self.createdAt = createdAt
        self.sender = sender
    }
}

extension SupportMessage.Sender {
    init(id: Int) { self.id = id }
}

/// Support chat — direct line to the Zoojoy team. Staff bubbles are
/// coral-tinted; the user's bubbles are coral-gradient. Polls every 3s.
/// Mirrors RN `app/profile/support.tsx`.
struct SupportView: View {
    @EnvironmentObject private var store: ProfileStore
    @StateObject private var model = SupportViewModel()

    private var myId: Int? { store.me?.id }

    var body: some View {
        VStack(spacing: 0) {
            infoStrip
            messagesList
            composer
        }
        .zjScreen()
        .navigationTitle(t("support.title", "Поддержка Zoojoy"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Image("iconsupport")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 30, height: 30)
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .accessibilityLabel(t("support.title", "Поддержка Zoojoy"))
            }
        }
        .dismissKeyboardOnTap()
        .task { await model.startPolling() }
        .onDisappear { model.stopPolling() }
        .alert(t("common.error", "Ошибка"), isPresented: .init(get: { model.error != nil },
                                            set: { if !$0 { model.error = nil } })) {
            Button(t("common.ok", "OK"), role: .cancel) {}
        } message: { Text(model.error ?? "") }
    }

    private var infoStrip: some View {
        Label(t("support.infoStrip", "Опишите проблему — мы уже знаем, с какого устройства вы пишете."), systemImage: "info.circle")
            .font(.caption)
            .foregroundStyle(profileViolet)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14).padding(.vertical, 10)
            .background(profileViolet.opacity(0.1))
    }

    private var messagesList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                if model.loading && model.messages.isEmpty {
                    SupportThreadSkeleton()
                } else if model.messages.isEmpty {
                    emptyState
                } else {
                    LazyVStack(spacing: 8) {
                        ForEach(model.messages) { message in
                            bubble(message).id(message.id)
                        }
                        if model.awaitingReply {
                            SupportTypingRow().id("zoya-typing")
                        }
                    }
                    .padding(14)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: model.messages.count) {
                if let last = model.messages.last {
                    withAnimation { proxy.scrollTo(last.id, anchor: .bottom) }
                }
            }
            .onChange(of: model.awaitingReply) {
                if model.awaitingReply {
                    withAnimation { proxy.scrollTo("zoya-typing", anchor: .bottom) }
                }
            }
            .zjScreen()
        }
    }

    private func bubble(_ m: SupportMessage) -> some View {
        let mine = m.sender?.id == myId
        return HStack {
            if mine { Spacer(minLength: 40) }
            VStack(alignment: mine ? .trailing : .leading, spacing: 4) {
                if !mine && m.isFromStaff {
                    Text("🐾 ZOOJOY")
                        .font(.system(size: 10, weight: .black)).tracking(0.4)
                        .foregroundStyle(profileCoral)
                }
                if let data = model.localImages[m.id], let img = UIImage(data: data) {
                    Image(uiImage: img).resizable().scaledToFill()
                        .frame(width: 200, height: 200)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                } else if let url = m.imageURL {
                    AsyncImage(url: url) { $0.resizable().scaledToFill() } placeholder: {
                        Color(.secondarySystemFill)
                    }
                    .frame(width: 200, height: 200)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                }
                if let text = m.text, !text.isEmpty {
                    Text(text).foregroundStyle(mine ? .white : .primary)
                }
                if let at = m.createdAt {
                    Text(at.formatted(date: .omitted, time: .shortened))
                        .font(.caption2)
                        .foregroundStyle(mine ? .white.opacity(0.7) : .secondary)
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 9)
            .background {
                if mine {
                    LinearGradient(colors: [profileCoralLight, profileCoral],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                } else {
                    Color.zjGroupedElevated
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            if !mine { Spacer(minLength: 40) }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Circle()
                .fill(LinearGradient(colors: [profileCoralLight, profileCoral],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: 72, height: 72)
                .overlay(Text("🐾").font(.system(size: 36)))
            Text(t("support.empty.title", "Напишите Zoojoy")).font(.headline)
            Text(t("support.empty.subtitle", "Опишите проблему или предложение — мы читаем и отвечаем каждый день."))
                .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .padding(.vertical, 60).padding(.horizontal, 32)
    }

    private var composer: some View {
        VStack(spacing: 8) {
            if model.pendingImageData != nil {
                HStack(spacing: 10) {
                    if let data = model.pendingImageData, let img = UIImage(data: data) {
                        Image(uiImage: img).resizable().scaledToFill()
                            .frame(width: 48, height: 48).clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                    Text(t("support.imageAttached", "Изображение прикреплено")).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button { model.pendingImageData = nil; model.pendingImageItem = nil } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 14)
            }
            HStack(spacing: 8) {
                PhotosPicker(selection: $model.pendingImageItem, matching: .images) {
                    Image(systemName: "paperclip").font(.title3).foregroundStyle(profileCoral)
                }
                TextField(t("chat.message", "Сообщение..."), text: $model.draft, axis: .vertical)
                    .lineLimit(1...5)
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(Color.zjGroupedElevated, in: Capsule())
                Button {
                    Task { await model.send(myId: myId) }
                } label: {
                    Image(systemName: "pawprint.fill")
                        .foregroundStyle(.white)
                        .frame(width: 40, height: 40)
                        .background(LinearGradient(colors: [profileCoralLight, profileCoral],
                                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                                    in: Circle())
                }
                .disabled(model.draft.trimmingCharacters(in: .whitespaces).isEmpty && model.pendingImageData == nil)
                .opacity((model.draft.trimmingCharacters(in: .whitespaces).isEmpty && model.pendingImageData == nil) ? 0.5 : 1)
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
        }
        .background(.bar)
    }
}

/// "Zoojoy печатает…" indicator shown on the staff side while Zoya composes
/// her reply in the background. Three coral dots bounce in a staggered loop.
private struct SupportTypingRow: View {
    @State private var animating = false

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 5) {
                Text("🐾 ZOOJOY")
                    .font(.system(size: 10, weight: .black)).tracking(0.4)
                    .foregroundStyle(profileCoral)
                HStack(spacing: 5) {
                    ForEach(0..<3, id: \.self) { i in
                        Circle()
                            .fill(profileCoral.opacity(0.75))
                            .frame(width: 7, height: 7)
                            .scaleEffect(animating ? 1 : 0.45)
                            .opacity(animating ? 1 : 0.4)
                            .animation(.easeInOut(duration: 0.6).repeatForever().delay(Double(i) * 0.2),
                                       value: animating)
                    }
                }
                .padding(.vertical, 2)
            }
            .padding(.horizontal, 14).padding(.vertical, 9)
            .background(Color.zjGroupedElevated)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            Spacer(minLength: 40)
        }
        .transition(.opacity.combined(with: .move(edge: .bottom)))
        .onAppear { animating = true }
        .accessibilityLabel(t("support.typing", "Zoojoy печатает…"))
    }
}

/// Cold-load placeholder for the support thread — a few alternating chat
/// bubbles, shimmering, matching the loaded layout so the screen doesn't
/// flash a bare spinner before the first poll lands.
private struct SupportThreadSkeleton: View {
    private let rows: [(width: CGFloat, mine: Bool)] = [
        (220, false), (160, true), (200, false), (130, true), (240, false), (170, true),
    ]

    var body: some View {
        VStack(spacing: 10) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack {
                    if row.mine { Spacer(minLength: 40) }
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(profileSkeletonFill)
                        .frame(width: row.width, height: 44)
                    if !row.mine { Spacer(minLength: 40) }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .top)
        .shimmering()
        .accessibilityHidden(true)
    }
}
