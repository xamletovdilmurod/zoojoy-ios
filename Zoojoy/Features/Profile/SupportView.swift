import SwiftUI
import PhotosUI

@MainActor
final class SupportViewModel: ObservableObject {
    @Published var messages: [SupportMessage] = []
    @Published var draft = ""
    @Published var pendingImageItem: PhotosPickerItem? { didSet { Task { await loadPendingImage() } } }
    @Published var pendingImageData: Data?
    @Published var loading = false
    @Published var sending = false
    @Published var error: String?

    private var pollTask: Task<Void, Never>?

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
        do { messages = try await ProfileAPI.getSupportMessages() }
        catch { if !silent { self.error = zjErrorMessage(error) } }
        if !silent { loading = false }
    }

    private func loadPendingImage() async {
        pendingImageData = await ProfilePhotoLoader.load(pendingImageItem)
    }

    func send() async {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty || pendingImageData != nil else { return }
        sending = true
        let image = pendingImageData
        draft = ""; pendingImageData = nil; pendingImageItem = nil
        do {
            if let image {
                _ = try await ProfileAPI.sendSupportMessage(text: text, image: image)
            } else {
                _ = try await ProfileAPI.sendSupportMessage(text: text)
            }
            await load(silent: true)
        } catch {
            self.error = zjErrorMessage(error)
        }
        sending = false
    }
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
        .navigationTitle("Поддержка Zoojoy")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Image("iconsupport")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 30, height: 30)
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .accessibilityLabel("Поддержка Zoojoy")
            }
        }
        .dismissKeyboardOnTap()
        .task { await model.startPolling() }
        .onDisappear { model.stopPolling() }
        .alert("Ошибка", isPresented: .init(get: { model.error != nil },
                                            set: { if !$0 { model.error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(model.error ?? "") }
    }

    private var infoStrip: some View {
        Label("Опишите проблему — мы уже знаем, с какого устройства вы пишете.", systemImage: "info.circle")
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
                if let url = m.imageURL {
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
                    Color(.secondarySystemGroupedBackground)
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
            Text("Напишите Zoojoy").font(.headline)
            Text("Опишите проблему или предложение — мы читаем и отвечаем каждый день.")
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
                    Text("Изображение прикреплено").font(.caption).foregroundStyle(.secondary)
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
                TextField("Сообщение...", text: $model.draft, axis: .vertical)
                    .lineLimit(1...5)
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(Color(.secondarySystemGroupedBackground), in: Capsule())
                Button {
                    Task { await model.send() }
                } label: {
                    Image(systemName: "pawprint.fill")
                        .foregroundStyle(.white)
                        .frame(width: 40, height: 40)
                        .background(LinearGradient(colors: [profileCoralLight, profileCoral],
                                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                                    in: Circle())
                }
                .disabled((model.draft.trimmingCharacters(in: .whitespaces).isEmpty && model.pendingImageData == nil) || model.sending)
                .opacity((model.draft.trimmingCharacters(in: .whitespaces).isEmpty && model.pendingImageData == nil) ? 0.5 : 1)
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
        }
        .background(.bar)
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
