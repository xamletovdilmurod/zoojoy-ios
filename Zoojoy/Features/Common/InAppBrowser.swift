import SwiftUI
import SafariServices

/// Reusable in-app browser, the SwiftUI port of the RN `lib/inAppBrowser`.
///
/// Anywhere in the app can keep a web link inside Zoojoy instead of
/// bouncing the user out to Safari. Three ways to use it:
///
///   1. `.inAppBrowser(url: $someURLBinding)` — present an `SFSafariViewController`
///      as a sheet whenever the bound `URL?` becomes non-nil; it clears the
///      binding back to nil on dismiss.
///
///   2. `@State private var browser = InAppBrowser()` + `.inAppBrowser(browser)`
///      then call `browser.open("https://…")` from any tap handler. The
///      observable presenter trims, validates and (for non-http schemes)
///      hands `tel:`/`mailto:`/app-deep-links straight to the OS.
///
///   3. Free function `openInApp(_:using:)` — a drop-in replacement for a
///      raw `UIApplication.shared.open`, taking an `InAppBrowser` presenter.
///
/// Mirrors RN parity exactly: `http(s)` URLs open in-app; every other
/// scheme (`tel:`, `mailto:`, `sms:`, `geo:`, app deep links, …) falls
/// through to the system so the OS can route it to the right app.

// MARK: - Observable presenter

/// Lightweight presenter you can hold as `@State` and drive imperatively.
/// `open(_:)` decides in-app vs OS; the bound sheet shows when `webURL`
/// is set. Use with the `.inAppBrowser(_:)` modifier overload.
@MainActor
@Observable
final class InAppBrowser {
    /// The http(s) URL currently presented in-app (nil = nothing shown).
    var webURL: URL?

    init() {}

    /// Drop-in replacement for `UIApplication.shared.open`. `http(s)` URLs
    /// open in the in-app browser; anything else (tel/mailto/sms/app links)
    /// goes to the OS so it can hand off to the right app.
    func open(_ rawURL: String) {
        let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let url = URL(string: trimmed) else { return }
        open(url)
    }

    /// URL overload of `open(_:)`.
    func open(_ url: URL) {
        if isInAppScheme(url) {
            webURL = url
        } else {
            UIApplication.shared.open(url)
        }
    }

    /// Dismiss any presented in-app browser.
    func close() { webURL = nil }

    private func isInAppScheme(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased() else { return false }
        return scheme == "http" || scheme == "https"
    }
}

// MARK: - SFSafariViewController wrapper

/// `UIViewControllerRepresentable` over `SFSafariViewController`. Tinted to
/// the directory coral so it feels in-app. Used internally by the modifiers;
/// expose directly only if a screen needs custom presentation.
struct SafariView: UIViewControllerRepresentable {
    let url: URL
    var tint: Color = .dirCoral

    func makeUIViewController(context: Context) -> SFSafariViewController {
        let config = SFSafariViewController.Configuration()
        config.barCollapsingEnabled = true
        config.entersReaderIfAvailable = false
        let vc = SFSafariViewController(url: url, configuration: config)
        vc.preferredControlTintColor = UIColor(tint)
        vc.dismissButtonStyle = .close
        return vc
    }

    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}

// MARK: - View modifiers

private struct InAppBrowserBindingModifier: ViewModifier {
    @Binding var url: URL?
    var tint: Color

    func body(content: Content) -> some View {
        content.sheet(isPresented: Binding(
            get: { url != nil },
            set: { if !$0 { url = nil } }
        )) {
            if let url { SafariView(url: url, tint: tint).ignoresSafeArea() }
        }
    }
}

private struct InAppBrowserPresenterModifier: ViewModifier {
    @Bindable var browser: InAppBrowser
    var tint: Color

    func body(content: Content) -> some View {
        content.sheet(isPresented: Binding(
            get: { browser.webURL != nil },
            set: { if !$0 { browser.webURL = nil } }
        )) {
            if let url = browser.webURL { SafariView(url: url, tint: tint).ignoresSafeArea() }
        }
    }
}

extension View {
    /// Present an in-app browser as a sheet whenever the bound `URL?` is
    /// non-nil; clears it to nil on dismiss. Simplest adoption path:
    ///
    ///     @State private var link: URL?
    ///     …
    ///     .inAppBrowser(url: $link)
    ///     Button("Open") { link = URL(string: "https://zoojoy.uz") }
    func inAppBrowser(url: Binding<URL?>, tint: Color = .dirCoral) -> some View {
        modifier(InAppBrowserBindingModifier(url: url, tint: tint))
    }

    /// Bind an `InAppBrowser` presenter so `browser.open(_:)` calls show
    /// the in-app browser. Pairs with `@State private var browser = InAppBrowser()`.
    func inAppBrowser(_ browser: InAppBrowser, tint: Color = .dirCoral) -> some View {
        modifier(InAppBrowserPresenterModifier(browser: browser, tint: tint))
    }
}

// MARK: - Free helper

/// Drop-in replacement for a raw URL open: routes `http(s)` through the
/// given in-app browser presenter and everything else to the OS. Mirrors
/// the RN `openInApp(url)`.
@MainActor
func openInApp(_ rawURL: String, using browser: InAppBrowser) {
    browser.open(rawURL)
}
