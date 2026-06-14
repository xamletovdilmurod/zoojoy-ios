import SwiftUI
import UIKit

/// Coral identity palette shared across the ported auth screens — keeps
/// the RN look (coral primary, warm secondaries) without redefining any
/// of the Animals-domain helpers.
enum AuthPalette {
    static let coral = Color(red: 1.0, green: 0.42, blue: 0.42)        // #FF6B6B
    static let coralLight = Color(red: 1.0, green: 0.549, blue: 0.38)  // #FF8C61
    static let violet = Color(red: 0.486, green: 0.361, blue: 0.988)   // #7C5CFC

    /// Warm secondary text. Resolves to the brown #8B7E74 in light mode
    /// and the system secondary label in dark mode so captions stay
    /// legible on a dark canvas.
    static let warm = Color(uiColor: UIColor { trait in
        trait.userInterfaceStyle == .dark
            ? UIColor.secondaryLabel
            : UIColor(red: 0.545, green: 0.494, blue: 0.455, alpha: 1) // #8B7E74
    })

    /// The full-screen auth backdrop. Stays the warm cream #FFF5F0 in
    /// light mode but follows the system background in dark mode, so the
    /// adaptive (.primary) titles drawn on top remain readable in both.
    static let cream = Color(uiColor: UIColor { trait in
        trait.userInterfaceStyle == .dark
            ? UIColor.systemBackground
            : UIColor(red: 1.0, green: 0.961, blue: 0.945, alpha: 1) // #FFF5F0
    })

    /// The coral→coral diagonal used on every primary CTA in RN.
    static let primaryGradient = LinearGradient(
        colors: [coralLight, coral],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )
}

/// Field label eyebrow — the tiny black uppercase caption above each
/// RN text input.
struct AuthFieldLabel: View {
    let text: String
    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 10, weight: .black))
            .tracking(1.2)
            .foregroundStyle(AuthPalette.warm)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Icon-leading rounded input matching the RN `Field` component. Wraps a
/// TextField or SecureField passed as `content` so we can keep the same
/// chrome for both.
struct AuthInputRow<Content: View>: View {
    let icon: String
    var trailing: AnyView? = nil
    @ViewBuilder var content: () -> Content

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 16))
                .foregroundStyle(AuthPalette.warm)
                .frame(width: 20)
            content()
                .textFieldStyle(.plain)
            if let trailing { trailing }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .background(Color(.secondarySystemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(AuthPalette.coral.opacity(0.18), lineWidth: 1)
        )
    }
}

/// The coral gradient primary button used on every auth CTA.
struct AuthPrimaryButton: View {
    let title: String
    var icon: String? = "arrow.right"
    var busy: Bool = false
    var disabled: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if busy {
                    ProgressView().tint(.white)
                } else {
                    Text(title).font(.system(size: 16, weight: .black))
                    if let icon { Image(systemName: icon).font(.system(size: 16, weight: .bold)) }
                }
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .background(AuthPalette.primaryGradient)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .opacity(disabled || busy ? 0.6 : 1)
        }
        .disabled(disabled || busy)
    }
}

/// Circular icon hero (gradient-filled rounded square) used in the
/// register / forgot / add-account headers.
struct AuthIconHero: View {
    let icon: String
    var gradient: LinearGradient = AuthPalette.primaryGradient
    var size: CGFloat = 96
    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.29, style: .continuous)
            .fill(gradient)
            .frame(width: size, height: size)
            .overlay(
                Image(systemName: icon)
                    .font(.system(size: size * 0.45, weight: .bold))
                    .foregroundStyle(.white)
            )
    }
}

/// "Continue with Google" button — white card with the 4-colour G mark,
/// mirroring the RN `GoogleSignInButton` chrome.
struct AuthGoogleButton: View {
    var label: String = "Войти через Google"
    var disabled: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                GoogleGMark(size: 18)
                Text(label).font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color(red: 0.12, green: 0.12, blue: 0.12))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(Color.white)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(Color(red: 0.898, green: 0.878, blue: 0.855), lineWidth: 1)
            )
            .opacity(disabled ? 0.45 : 1)
        }
        .disabled(disabled)
    }
}

/// Google "G" four-colour mark — four arcs of the brand ring plus the
/// blue crossbar, drawn with SwiftUI shapes so it stays crisp at any
/// size and ships no asset.
struct GoogleGMark: View {
    var size: CGFloat = 18

    private static let red = Color(red: 0.918, green: 0.263, blue: 0.208)    // #EA4335
    private static let yellow = Color(red: 0.984, green: 0.737, blue: 0.020) // #FBBC05
    private static let green = Color(red: 0.204, green: 0.659, blue: 0.325)  // #34A853
    private static let blue = Color(red: 0.259, green: 0.522, blue: 0.957)   // #4285F4

    var body: some View {
        let lw = size * 0.22
        ZStack {
            arc(from: -45, to: 50).stroke(Self.blue, style: .init(lineWidth: lw))
            arc(from: 50, to: 140).stroke(Self.green, style: .init(lineWidth: lw))
            arc(from: 140, to: 230).stroke(Self.yellow, style: .init(lineWidth: lw))
            arc(from: 230, to: 315).stroke(Self.red, style: .init(lineWidth: lw))
            // Blue crossbar from centre to the right edge.
            Rectangle()
                .fill(Self.blue)
                .frame(width: size * 0.30, height: lw)
                .offset(x: size * 0.20, y: 0)
        }
        .frame(width: size, height: size)
    }

    private func arc(from start: Double, to end: Double) -> Path {
        Path { p in
            let r = (size - size * 0.22) / 2
            p.addArc(center: CGPoint(x: size / 2, y: size / 2),
                     radius: r,
                     startAngle: .degrees(start),
                     endAngle: .degrees(end),
                     clockwise: false)
        }
    }
}

/// Success / failure result card shared by the deep-link landing screens
/// (verify-email, Google callback errors).
struct AuthResultCard: View {
    let success: Bool
    let title: String
    let message: String
    let ctaTitle: String
    let action: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            AuthIconHero(
                icon: success ? "checkmark.circle.fill" : "exclamationmark.triangle.fill",
                gradient: success
                    ? LinearGradient(colors: [Color.green.opacity(0.85), Color.green], startPoint: .top, endPoint: .bottom)
                    : AuthPalette.primaryGradient,
                size: 96
            )
            Text(title)
                .font(.system(size: 26, weight: .black))
                .multilineTextAlignment(.center)
            Text(message)
                .font(.system(size: 15))
                .foregroundStyle(AuthPalette.warm)
                .multilineTextAlignment(.center)
            AuthPrimaryButton(title: ctaTitle, icon: nil, action: action)
                .padding(.top, 8)
        }
        .padding(24)
    }
}

/// Bouncing-cat stand-in for the RN `BouncingCat` loader — a pulsing
/// paw used on the verify / Google idle states.
struct AuthBouncingCat: View {
    var size: CGFloat = 96
    @State private var up = false
    var body: some View {
        Image(systemName: "cat.fill")
            .font(.system(size: size * 0.6))
            .foregroundStyle(AuthPalette.coral)
            .offset(y: up ? -10 : 10)
            .animation(.easeInOut(duration: 0.55).repeatForever(autoreverses: true), value: up)
            .onAppear { up = true }
    }
}
