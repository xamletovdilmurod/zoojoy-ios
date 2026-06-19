import SwiftUI

/// The Telegram-style "shared media" block at the bottom of a public
/// profile: a segmented filter (Messages / Media / Files / Links) over the
/// 1:1 conversation you share with this user. The whole section hides when
/// you've never chatted directly. Each tab loads (and caches) its own
/// server-filtered slice of the full history.
enum SharedHistoryFilter: String, CaseIterable, Identifiable {
    case messages = "all"
    case media
    case files
    case links

    var id: String { rawValue }

    @MainActor var title: String {
        switch self {
        case .messages: return t("sharedHistory.messages", "Сообщения")
        case .media:    return t("sharedHistory.media", "Медиа")
        case .files:    return t("sharedHistory.files", "Файлы")
        case .links:    return t("sharedHistory.links", "Ссылки")
        }
    }
}

@MainActor
final class SharedHistoryViewModel: ObservableObject {
    @Published var filter: SharedHistoryFilter = .messages
    @Published private(set) var conversationId: Int?
    /// Nil until the first load resolves; false → never chatted (hide section).
    @Published private(set) var hasConversation: Bool?
    @Published private(set) var loadingFilters: Set<SharedHistoryFilter> = []
    @Published private(set) var cache: [SharedHistoryFilter: [Message]] = [:]

    let userId: Int
    init(userId: Int) { self.userId = userId }

    var current: [Message] { cache[filter] ?? [] }
    var isLoadingCurrent: Bool { loadingFilters.contains(filter) && cache[filter] == nil }

    /// Loads the active filter once; cached thereafter. The first call also
    /// resolves whether a shared conversation exists at all.
    func loadCurrent() async {
        let f = filter
        guard cache[f] == nil, !loadingFilters.contains(f) else { return }
        loadingFilters.insert(f)
        defer { loadingFilters.remove(f) }
        do {
            let r = try await ChatAPI.fetchSharedHistory(userId: userId, filter: f.rawValue)
            conversationId = r.conversationId
            hasConversation = r.conversationId != nil
            cache[f] = r.results
        } catch {
            // Keep the section visible on a transient error only if we already
            // know a conversation exists; otherwise leave `hasConversation` nil.
            if hasConversation == nil { hasConversation = false }
        }
    }
}

struct SharedHistorySection: View {
    @StateObject private var model: SharedHistoryViewModel
    private let onOpenConversation: (Int) -> Void

    @State private var imageItem: ImageViewerItem?
    @State private var browserURL: URL?

    init(userId: Int, onOpenConversation: @escaping (Int) -> Void) {
        _model = StateObject(wrappedValue: SharedHistoryViewModel(userId: userId))
        self.onOpenConversation = onOpenConversation
    }

    private static let columns = Array(repeating: GridItem(.flexible(), spacing: 2), count: 3)

    var body: some View {
        Group {
            if model.hasConversation == true {
                section
            } else {
                Color.clear.frame(height: 0)
            }
        }
        .task { await model.loadCurrent() }
        .imageViewer(item: $imageItem)
        .inAppBrowser(url: $browserURL)
    }

    private var section: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(t("sharedHistory.title", "ОБЩЕЕ"))
                .font(.caption).foregroundStyle(SocPalette.label)
                .padding(.horizontal, 28)

            VStack(spacing: 0) {
                picker
                Rectangle().fill(SocPalette.divider).frame(height: 0.5)
                content
                    .frame(maxWidth: .infinity, minHeight: 80, alignment: .top)
            }
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(SocPalette.cardBG))
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .padding(.horizontal, 12)
        }
        .padding(.top, 22)
    }

    private var picker: some View {
        Picker("", selection: $model.filter) {
            ForEach(SharedHistoryFilter.allCases) { f in
                Text(f.title).tag(f)
            }
        }
        .pickerStyle(.segmented)
        .padding(10)
        .onChange(of: model.filter) { _, _ in Task { await model.loadCurrent() } }
    }

    @ViewBuilder
    private var content: some View {
        if model.isLoadingCurrent {
            ProgressView().tint(SocPalette.label).padding(.vertical, 26)
                .frame(maxWidth: .infinity)
        } else if model.current.isEmpty {
            emptyState
        } else {
            switch model.filter {
            case .media:    mediaGrid
            case .files:    fileList
            case .links:    linkList
            case .messages: messageList
            }
        }
    }

    private var emptyState: some View {
        Text(emptyTitle)
            .font(.subheadline).foregroundStyle(SocPalette.label)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 28)
    }

    private var emptyTitle: String {
        switch model.filter {
        case .media:    return t("sharedHistory.emptyMedia", "Нет общих медиа")
        case .files:    return t("sharedHistory.emptyFiles", "Нет файлов")
        case .links:    return t("sharedHistory.emptyLinks", "Нет ссылок")
        case .messages: return t("sharedHistory.emptyMessages", "Нет сообщений")
        }
    }

    // MARK: - Media grid

    private var mediaGrid: some View {
        LazyVGrid(columns: Self.columns, spacing: 2) {
            ForEach(model.current) { msg in
                mediaCell(msg)
            }
        }
        .padding(2)
    }

    @ViewBuilder
    private func mediaCell(_ msg: Message) -> some View {
        let url = msg.kind == .circle ? (msg.circlePosterURL ?? msg.displayImageURL) : msg.displayImageURL
        Color(.secondarySystemFill)
            .overlay {
                if let url {
                    AsyncImage(url: url) { $0.resizable().scaledToFill() } placeholder: { Color.clear }
                }
            }
            .overlay(alignment: .center) {
                if msg.kind == .circle {
                    Image(systemName: "play.circle.fill")
                        .font(.title2).foregroundStyle(.white.opacity(0.9))
                        .shadow(radius: 3)
                }
            }
            .aspectRatio(1, contentMode: .fill)
            .clipped()
            .contentShape(Rectangle())
            .onTapGesture {
                if msg.kind == .circle {
                    openConversation()
                } else if let u = msg.displayImageURL {
                    imageItem = ImageViewerItem(url: u)
                }
            }
    }

    // MARK: - Files

    private var fileList: some View {
        VStack(spacing: 0) {
            ForEach(Array(model.current.enumerated()), id: \.element.id) { idx, msg in
                Button { openConversation() } label: {
                    HStack(spacing: 12) {
                        Image(systemName: msg.kind == .video ? "play.rectangle.fill" : "doc.fill")
                            .font(.title3).foregroundStyle(SocPalette.link)
                            .frame(width: 40, height: 40)
                            .background(SocPalette.link.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(msg.attachmentName ?? t("chatDetail.fileLabel", "Файл"))
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(SocPalette.value).lineLimit(1)
                            Text(fileSubtitle(msg))
                                .font(.caption).foregroundStyle(SocPalette.label)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 14).padding(.vertical, 10)
                }
                .buttonStyle(.plain)
                if idx < model.current.count - 1 {
                    Rectangle().fill(SocPalette.divider).frame(height: 0.5).padding(.leading, 66)
                }
            }
        }
    }

    private func fileSubtitle(_ msg: Message) -> String {
        var parts: [String] = []
        if let bytes = msg.attachmentSize, bytes > 0 { parts.append(byteString(bytes)) }
        if let at = msg.createdAt { parts.append(at.formatted(date: .abbreviated, time: .omitted)) }
        return parts.joined(separator: " · ")
    }

    private func byteString(_ bytes: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }

    // MARK: - Links

    private var linkList: some View {
        VStack(spacing: 0) {
            ForEach(Array(model.current.enumerated()), id: \.element.id) { idx, msg in
                Button { openLink(msg) } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "link")
                            .font(.title3).foregroundStyle(SocPalette.link)
                            .frame(width: 40, height: 40)
                            .background(SocPalette.link.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(firstURL(in: msg.text)?.host ?? t("sharedHistory.links", "Ссылки"))
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(SocPalette.link).lineLimit(1)
                            Text(msg.text)
                                .font(.caption).foregroundStyle(SocPalette.label).lineLimit(2)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 14).padding(.vertical, 10)
                }
                .buttonStyle(.plain)
                if idx < model.current.count - 1 {
                    Rectangle().fill(SocPalette.divider).frame(height: 0.5).padding(.leading, 66)
                }
            }
        }
    }

    // MARK: - Messages (all)

    private var messageList: some View {
        VStack(spacing: 0) {
            ForEach(Array(model.current.enumerated()), id: \.element.id) { idx, msg in
                Button { openConversation() } label: {
                    HStack(alignment: .top, spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(msg.sender?.name ?? "")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(SocPalette.link).lineLimit(1)
                            Text(msg.previewText)
                                .font(.system(size: 15))
                                .foregroundStyle(SocPalette.value).lineLimit(2)
                        }
                        Spacer(minLength: 8)
                        if let at = msg.createdAt {
                            Text(at.formatted(date: .omitted, time: .shortened))
                                .font(.caption2).foregroundStyle(SocPalette.label)
                        }
                    }
                    .padding(.horizontal, 14).padding(.vertical, 10)
                }
                .buttonStyle(.plain)
                if idx < model.current.count - 1 {
                    Rectangle().fill(SocPalette.divider).frame(height: 0.5).padding(.leading, 14)
                }
            }
        }
    }

    // MARK: - Helpers

    private func openConversation() {
        if let id = model.conversationId { onOpenConversation(id) }
    }

    private func openLink(_ msg: Message) {
        if let url = firstURL(in: msg.text) { browserURL = url }
        else { openConversation() }
    }

    private func firstURL(in text: String) -> URL? {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return nil }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return detector.firstMatch(in: text, options: [], range: range)?.url
    }
}
