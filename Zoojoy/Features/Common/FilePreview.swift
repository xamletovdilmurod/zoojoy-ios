import SwiftUI
import QuickLook
import UniformTypeIdentifiers

/// Reusable QuickLook document preview, the SwiftUI port of the RN
/// "tap an attachment → open it" flow (`onOpenFile`).
///
/// QuickLook renders PDFs, Office docs, images, audio/video, archives,
/// text and more inside the app — no third-party viewer. It needs a
/// *local* file URL, so a remote attachment is downloaded to a temp
/// file first; web pages (no QL handler) fall back to the in-app
/// browser at the call site.
///
/// Two adoption paths:
///
///   1. `.filePreview(item: $previewItem)` — bind a `FilePreviewItem?`;
///      the sheet appears whenever it becomes non-nil and clears it on
///      dismiss. The item carries either a ready local URL or a remote
///      URL the loader fetches on present.
///
///   2. `QuickLookPreview(url:)` directly, when you already hold a
///      local file URL and want to present it yourself.
///
/// Pairs with `InAppBrowser` for the remote-web-doc case: decide at the
/// tap site whether a URL is a downloadable document (QuickLook) or a
/// web page (SafariView).

// MARK: - Preview item

/// What to preview. `remoteURL` is fetched to a temp file the first
/// time it's shown; `localURL` (a `file://` path) is shown straight
/// away. `suggestedName` titles the preview + names the temp download.
struct FilePreviewItem: Identifiable, Equatable {
    let id = UUID()
    var localURL: URL? = nil
    var remoteURL: URL? = nil
    var suggestedName: String? = nil

    /// Build from a local file already on disk.
    init(localURL: URL, suggestedName: String? = nil) {
        self.localURL = localURL
        self.suggestedName = suggestedName ?? localURL.lastPathComponent
    }

    /// Build from a remote attachment URL (downloaded on present).
    init(remoteURL: URL, suggestedName: String? = nil) {
        self.remoteURL = remoteURL
        self.suggestedName = suggestedName
    }
}

// MARK: - Loader + container

/// Resolves a `FilePreviewItem` to a local file (downloading the remote
/// case to a temp file once) and hosts the QuickLook controller. Shows a
/// spinner while fetching and a tolerant failure state if the download
/// fails — never a blank sheet.
struct FilePreviewSheet: View {
    let item: FilePreviewItem
    var onClose: () -> Void

    @State private var localURL: URL?
    @State private var failed = false

    var body: some View {
        NavigationStack {
            Group {
                if let localURL {
                    QuickLookPreview(url: localURL)
                        .ignoresSafeArea(edges: .bottom)
                } else if failed {
                    ContentUnavailableView {
                        Label(t("filePreview.openFailed", "Не удалось открыть файл"), systemImage: "doc.questionmark")
                    } description: {
                        Text(t("filePreview.downloadFailed", "Документ не получилось загрузить."))
                    } actions: {
                        Button(t("common.retry", "Повторить")) {
                            Task { await resolve() }
                        }
                        .pressable()
                    }
                } else {
                    VStack(spacing: 12) {
                        ProgressView()
                        Text(t("common.loading", "Загрузка…")).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle(item.suggestedName ?? t("filePreview.title", "Документ"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(t("common.close", "Закрыть")) { onClose() }
                }
            }
        }
        .task(id: item.id) { await resolve() }
    }

    private func resolve() async {
        failed = false
        localURL = nil
        if let local = item.localURL {
            localURL = local
            return
        }
        guard let remote = item.remoteURL else { failed = true; return }
        if let downloaded = await Self.download(remote, named: item.suggestedName) {
            localURL = downloaded
        } else {
            failed = true
        }
    }

    /// Download to a temp file QuickLook can read, preserving a sensible
    /// extension so QL picks the right renderer (it keys off the path
    /// extension / UTType, not the MIME on the wire).
    static func download(_ url: URL, named: String?) async -> URL? {
        do {
            let (tmp, response) = try await URLSession.shared.download(from: url)
            let ext = bestExtension(for: url, suggestedName: named, response: response)
            let base = (named.flatMap { ($0 as NSString).deletingPathExtension }) ?? UUID().uuidString
            let safe = base.isEmpty ? UUID().uuidString : base
            let dest = FileManager.default.temporaryDirectory
                .appendingPathComponent("ql-\(UUID().uuidString)-\(safe)")
                .appendingPathExtension(ext)
            try? FileManager.default.removeItem(at: dest)
            try FileManager.default.moveItem(at: tmp, to: dest)
            return dest
        } catch {
            return nil
        }
    }

    private static func bestExtension(for url: URL, suggestedName: String?, response: URLResponse) -> String {
        if let name = suggestedName {
            let e = (name as NSString).pathExtension
            if !e.isEmpty { return e }
        }
        let urlExt = url.pathExtension
        if !urlExt.isEmpty { return urlExt }
        if let mime = response.mimeType,
           let ut = UTType(mimeType: mime),
           let pref = ut.preferredFilenameExtension {
            return pref
        }
        return "dat"
    }
}

// MARK: - QLPreviewController bridge

/// `UIViewControllerRepresentable` over `QLPreviewController` for a single
/// local file URL. Use directly when you already have a `file://` URL.
struct QuickLookPreview: UIViewControllerRepresentable {
    let url: URL

    func makeCoordinator() -> Coordinator { Coordinator(url: url) }

    func makeUIViewController(context: Context) -> QLPreviewController {
        let controller = QLPreviewController()
        controller.dataSource = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: QLPreviewController, context: Context) {
        context.coordinator.url = url
        controller.reloadData()
    }

    final class Coordinator: NSObject, QLPreviewControllerDataSource {
        var url: URL
        init(url: URL) { self.url = url }

        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
        func previewController(_ controller: QLPreviewController,
                               previewItemAt index: Int) -> QLPreviewItem {
            url as QLPreviewItem
        }
    }
}

// MARK: - View modifier

private struct FilePreviewModifier: ViewModifier {
    @Binding var item: FilePreviewItem?

    func body(content: Content) -> some View {
        content.sheet(item: $item) { current in
            FilePreviewSheet(item: current) { item = nil }
        }
    }
}

extension View {
    /// Present a QuickLook document preview whenever the bound
    /// `FilePreviewItem?` becomes non-nil; clears it on dismiss.
    ///
    ///     @State private var preview: FilePreviewItem?
    ///     …
    ///     .filePreview(item: $preview)
    ///     Button("Open") { preview = FilePreviewItem(remoteURL: docURL, suggestedName: "Договор.pdf") }
    func filePreview(item: Binding<FilePreviewItem?>) -> some View {
        modifier(FilePreviewModifier(item: item))
    }
}
