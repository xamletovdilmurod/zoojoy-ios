import SwiftUI
import WebKit

/// The Работа mini-app as a WKWebView that loads the server-rendered dashboard
/// on demand — so the native app bundles no extra screens. Fetches a one-time
/// ticket, opens /work-app/login/ (which logs the staff session in), and shows
/// an "opening workspace" state until the page paints.
struct WorkWebAppView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var ticket: String?
    @State private var loaded = false
    @State private var failed = false
    @State private var splashIn = false

    private var loginURL: URL? { URL(string: WorkAPI.webHost + "/work-app/login/") }

    var body: some View {
        ZStack {
            Color.zjBackground.ignoresSafeArea()

            if let ticket, let url = loginURL {
                WorkWeb(url: url, ticket: ticket) {
                    withAnimation(.easeOut(duration: 0.3)) { loaded = true }
                }
                .opacity(loaded ? 1 : 0)
                .ignoresSafeArea(edges: .bottom)
            }

            if !loaded {
                VStack(spacing: 16) {
                    WorkAppIcon(size: 86)
                        .scaleEffect(splashIn ? 1 : 0.7)
                        .shadow(color: WorkPalette.coral.opacity(0.45), radius: 22, y: 8)
                    if failed {
                        Text(t("work.openFailed", "Не удалось открыть"))
                            .font(.subheadline).foregroundStyle(.secondary)
                        Button(t("common.retry", "Повторить")) { Task { await loadTicket() } }
                            .font(.subheadline.weight(.semibold)).foregroundStyle(WorkPalette.coral)
                    } else {
                        ProgressView().tint(WorkPalette.coral)
                        Text(t("work.opening", "Открываем рабочее пространство…"))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }

            VStack {
                HStack {
                    Spacer()
                    Button { dismiss() } label: {
                        Image(systemName: "xmark").font(.system(size: 14, weight: .bold))
                            .foregroundStyle(.primary).frame(width: 34, height: 34)
                            .background(.ultraThinMaterial, in: Circle())
                            .environment(\.colorScheme, .dark)
                    }
                }
                .padding(.horizontal, 14).padding(.top, 6)
                Spacer()
            }
        }
        .task {
            await loadTicket()
            if !reduceMotion {
                withAnimation(.spring(response: 0.5, dampingFraction: 0.7)) { splashIn = true }
            }
        }
    }

    private func loadTicket() async {
        failed = false
        do { ticket = try await WorkAPI.webTicket() }
        catch { failed = true }
    }
}

/// Thin WKWebView wrapper that loads `url` with the X-Work-Ticket header and
/// reports first paint via `onFinish`.
private struct WorkWeb: UIViewRepresentable {
    let url: URL
    let ticket: String
    var onFinish: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish) }

    func makeUIView(context: Context) -> WKWebView {
        let web = WKWebView(frame: .zero, configuration: WKWebViewConfiguration())
        web.navigationDelegate = context.coordinator
        web.isOpaque = false
        web.backgroundColor = UIColor(Color.zjBackground)
        web.scrollView.backgroundColor = UIColor(Color.zjBackground)
        var req = URLRequest(url: url)
        req.setValue(ticket, forHTTPHeaderField: "X-Work-Ticket")
        web.load(req)
        return web
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate {
        let onFinish: () -> Void
        init(onFinish: @escaping () -> Void) { self.onFinish = onFinish }
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { onFinish() }
        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { onFinish() }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { onFinish() }
    }
}
