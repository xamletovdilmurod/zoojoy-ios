import SwiftUI

@MainActor
final class AdminSupportListViewModel: ObservableObject {
    @Published var threads: [AdminSupportThread] = []
    @Published var loading = false
    @Published var error: String?

    private let cacheKey = "admin.support.threads"

    var open: [AdminSupportThread] { threads.filter { !$0.isResolved } }
    var resolved: [AdminSupportThread] { threads.filter { $0.isResolved } }

    func load() async {
        loading = true; error = nil
        if threads.isEmpty, let cached: [AdminSupportThread] = ResponseCache.shared.list(for: cacheKey) {
            threads = cached
        }
        do { threads = try await AdminAPI.listSupportThreads(cacheKey: cacheKey) }
        catch { if threads.isEmpty { self.error = zjErrorMessage(error) } }
        loading = false
    }
}

/// Admin support inbox — open and resolved threads.
struct AdminSupportListView: View {
    @StateObject private var model = AdminSupportListViewModel()
    let meId: Int

    var body: some View {
        Group {
            if model.loading && model.threads.isEmpty {
                ScrollView { SkeletonList(count: 7, style: .row).padding(.top, 8) }
            } else if let error = model.error, model.threads.isEmpty {
                LoadFailureView(message: error) { Task { await model.load() } }
            } else if model.threads.isEmpty {
                AdmEmpty(title: t("admin.support.empty", "Нет обращений"), systemImage: "lifepreserver")
            } else {
                List {
                    if !model.open.isEmpty {
                        Section(t("admin.support.openSection", "Открытые")) {
                            ForEach(model.open) { thread in row(thread) }
                        }
                    }
                    if !model.resolved.isEmpty {
                        Section(t("admin.support.resolvedSection", "Закрытые")) {
                            ForEach(model.resolved) { thread in row(thread) }
                        }
                    }
                }
                .listStyle(.insetGrouped)
                .refreshable { await model.load() }
                .zjScreen()
            }
        }
        .navigationTitle(t("profile.supportLabel", "Поддержка"))
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await model.load()
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 15 * 1_000_000_000)
                if Task.isCancelled { break }
                await model.load()
            }
        }
    }

    private func row(_ thread: AdminSupportThread) -> some View {
        NavigationLink {
            AdminSupportThreadView(threadId: thread.id, meId: meId)
        } label: {
            HStack(spacing: 12) {
                AdmAvatar(url: thread.user.avatarURL, initial: thread.user.initial, size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(thread.user.name).font(.subheadline.bold()).lineLimit(1)
                        Spacer()
                        if thread.isResolved {
                            AdmStatusPill(text: t("admin.support.resolvedPill", "ЗАКРЫТ"), color: .green)
                        } else if thread.unreadCount > 0 {
                            Text("\(thread.unreadCount)")
                                .font(.caption2.bold()).foregroundStyle(.white)
                                .padding(.horizontal, 7).padding(.vertical, 2)
                                .background(.red, in: Capsule())
                        }
                    }
                    if let last = thread.lastMessage, !last.isEmpty {
                        Text(last).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    if let updated = thread.updatedAt {
                        Text(updated.ruDateTime).font(.caption2).foregroundStyle(.tertiary)
                    }
                }
            }
            .padding(.vertical, 2)
        }
    }
}

// MARK: - Thread detail

@MainActor
final class AdminSupportThreadViewModel: ObservableObject {
    @Published var detail: AdminSupportThreadDetail?
    @Published var loading = false
    @Published var error: String?
    @Published var draft = ""
    @Published var sending = false

    let threadId: Int
    init(threadId: Int) { self.threadId = threadId }

    private var cacheKey: String { "admin.support.thread.\(threadId)" }

    var messages: [AdminSupportMessage] { detail?.messages ?? [] }
    var isResolved: Bool { detail?.thread.isResolved ?? false }

    func load() async {
        if detail == nil {
            loading = true
            if let cached: AdminSupportThreadDetail = ResponseCache.shared.object(for: cacheKey) {
                detail = cached
            }
        }
        error = nil
        do { detail = try await AdminAPI.supportThread(threadId, cacheKey: cacheKey) }
        catch { if detail == nil { self.error = zjErrorMessage(error) } }
        loading = false
    }

    func send() async {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        sending = true; defer { sending = false }
        do {
            _ = try await AdminAPI.replySupport(threadId, text: text)
            draft = ""
            await load()
        } catch { self.error = zjErrorMessage(error) }
    }

    func resolve() async {
        do { try await AdminAPI.resolveSupport(threadId); await load() }
        catch { self.error = zjErrorMessage(error) }
    }
}

struct AdminSupportThreadView: View {
    @StateObject private var model: AdminSupportThreadViewModel
    let meId: Int
    @State private var confirmResolve = false

    init(threadId: Int, meId: Int) {
        _model = StateObject(wrappedValue: AdminSupportThreadViewModel(threadId: threadId))
        self.meId = meId
    }

    var body: some View {
        VStack(spacing: 0) {
            if model.loading && model.detail == nil {
                AdmSupportThreadSkeleton()
            } else if let error = model.error, model.detail == nil {
                LoadFailureView(message: error) { Task { await model.load() } }
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 8) {
                            ForEach(model.messages) { msg in
                                AdmSupportBubble(msg: msg, mine: msg.sender.id == meId).id(msg.id)
                            }
                        }
                        .padding()
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .onChange(of: model.messages.count) {
                        if let last = model.messages.last {
                            withAnimation { proxy.scrollTo(last.id, anchor: .bottom) }
                        }
                    }
                }

                if !model.isResolved {
                    HStack(alignment: .bottom, spacing: 8) {
                        TextField(t("admin.support.replyPlaceholder", "Ответить пользователю…"), text: $model.draft, axis: .vertical)
                            .textFieldStyle(.roundedBorder)
                            .lineLimit(1...5)
                        Button {
                            Task { await model.send() }
                        } label: {
                            if model.sending {
                                ProgressView()
                            } else {
                                Image(systemName: "paperplane.fill")
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(model.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || model.sending)
                    }
                    .padding(.horizontal).padding(.vertical, 8)
                    .background(.bar)
                }
            }
        }
        .dismissKeyboardOnTap()
        .navigationTitle(model.detail?.thread.user.name ?? t("admin.support.threadTitle", "Обращение"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !model.isResolved && model.detail != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(t("admin.support.close", "Закрыть")) { confirmResolve = true }
                }
            }
        }
        .confirmationDialog(t("admin.support.closeTicketConfirm", "Закрыть тикет?"), isPresented: $confirmResolve, titleVisibility: .visible) {
            Button(t("admin.support.close", "Закрыть"), role: .destructive) { Task { await model.resolve() } }
        } message: { Text(t("admin.support.closeTicketMessage", "Пользователь сможет написать снова, и тикет откроется.")) }
        .task {
            await model.load()
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 4 * 1_000_000_000)
                if Task.isCancelled { break }
                if !model.sending { await model.load() }
            }
        }
        .refreshable { await model.load() }
    }
}

/// Cold-load placeholder for a support thread: a few chat bubbles +
/// a composer bar, shimmering. Matches the RN thread skeleton.
private struct AdmSupportThreadSkeleton: View {
    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                bubble(width: 230, mine: false)
                bubble(width: 180, mine: true)
                bubble(width: 210, mine: false)
                bubble(width: 140, mine: true)
                bubble(width: 250, mine: false)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .padding()
            .shimmering()
            HStack(spacing: 8) {
                SkeletonBar(height: 40, cornerRadius: 16)
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color(.systemGray5))
                    .frame(width: 44, height: 44)
            }
            .padding(.horizontal).padding(.vertical, 8)
            .shimmering()
        }
    }

    private func bubble(width: CGFloat, mine: Bool) -> some View {
        HStack {
            if mine { Spacer(minLength: 0) }
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(.systemGray5))
                .frame(width: width, height: 52)
            if !mine { Spacer(minLength: 0) }
        }
    }
}

private struct AdmSupportBubble: View {
    let msg: AdminSupportMessage
    let mine: Bool

    var body: some View {
        HStack {
            if mine { Spacer(minLength: 40) }
            VStack(alignment: mine ? .trailing : .leading, spacing: 2) {
                if !mine {
                    Text(msg.sender.isStaff == true ? t("admin.support.staffName", "👮 Поддержка") : msg.sender.name)
                        .font(.caption2.bold()).foregroundStyle(.pink)
                }
                Text(msg.text)
                    .foregroundStyle(mine ? .white : .primary)
                if let date = msg.createdAt {
                    Text(date.formatted(date: .omitted, time: .shortened))
                        .font(.caption2).foregroundStyle(mine ? .white.opacity(0.7) : .secondary)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(
                mine ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(Color.zjElevated),
                in: RoundedRectangle(cornerRadius: 16, style: .continuous)
            )
            if !mine { Spacer(minLength: 40) }
        }
    }
}
