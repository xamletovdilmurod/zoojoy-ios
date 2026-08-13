import SwiftUI
import UIKit

/// Shared editorial primitives for the home surface: the palette the whole
/// screen reads from, the section index line, the numbers strip under the
/// hero, the closing call-to-action, and the two motion modifiers (entrance
/// stagger + scroll depth). Every one of them honours Reduce Motion.

// MARK: - Palette

enum HomePalette {
    private static func ui(_ hex: UInt32) -> UIColor {
        UIColor(red: CGFloat((hex >> 16) & 0xFF) / 255,
                green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
    private static func dynamic(dark: UInt32, light: UInt32) -> Color {
        Color(UIColor { $0.userInterfaceStyle == .dark ? ui(dark) : ui(light) })
    }

    static let coral = homeCoral
    static let ember = Color(hex: 0xFF8C61)
    static let violet = Color(hex: 0x7C5CFC)
    static let mint = Color(hex: 0x10B981)
    static let amber = Color(hex: 0xF59E0B)
    static let flame = Color(hex: 0xF97316)
    static let crimson = Color(hex: 0xDC2626)

    /// Headline / body ink, readable on both the Telegram-night navy and white.
    static let ink = dynamic(dark: 0xF2F4F7, light: 0x1A1A1A)
    /// Secondary type: folio lines, labels, inactive tabs.
    static let muted = dynamic(dark: 0x7C899B, light: 0x8A8A8E)
    /// Hairline rules — the manuscript grid the type sits on.
    static let rule = dynamic(dark: 0x2A3140, light: 0xE3E0DA)
}

// MARK: - Motion

/// Staggered entrance: each block fades up into place one beat after the
/// previous, so the eye is walked down the page on first paint. Inert once
/// `appeared` settles, and skipped entirely under Reduce Motion.
struct HomeRise: ViewModifier {
    let index: Int
    let appeared: Bool
    let reduceMotion: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if reduceMotion {
            content
        } else {
            content
                .opacity(appeared ? 1 : 0)
                .offset(y: appeared ? 0 : 24)
                .scaleEffect(appeared ? 1 : 0.985, anchor: .top)
                .animation(.spring(response: 0.62, dampingFraction: 0.87)
                    .delay(Double(index) * 0.07), value: appeared)
        }
    }
}

/// Vertical parallax for a decorative layer inside a scrolling page: the
/// layer drifts against the page as the card crosses the viewport, which is
/// what makes a flat card read as having a back plane. Render-side only
/// (`visualEffect`) so it never triggers layout.
struct HomeParallax: ViewModifier {
    var active: Bool
    /// Peak drift in points across a full viewport traversal.
    var amount: CGFloat = 26

    @ViewBuilder
    func body(content: Content) -> some View {
        if active {
            content.visualEffect { view, proxy in
                let height = max(proxy.bounds(of: .scrollView)?.height ?? 800, 1)
                let y = proxy.frame(in: .scrollView).minY
                let p = max(-1, min(1, (y - height / 2) / height))
                return view.offset(y: -p * amount)
            }
        } else {
            content
        }
    }
}

extension View {
    func homeRise(_ index: Int, _ appeared: Bool, _ reduceMotion: Bool) -> some View {
        modifier(HomeRise(index: index, appeared: appeared, reduceMotion: reduceMotion))
    }

    func homeParallax(_ active: Bool, amount: CGFloat = 26) -> some View {
        modifier(HomeParallax(active: active, amount: amount))
    }

    /// Depth for the hero deck: the off-centre card sits back — smaller,
    /// dimmer and turned a few degrees away — so the focused pet is
    /// unmistakably the subject.
    @ViewBuilder
    func homeHeroDepth(_ reduceMotion: Bool) -> some View {
        if reduceMotion {
            self
        } else {
            scrollTransition(.interactive, axis: .horizontal) { view, phase in
                view
                    .scaleEffect(phase.isIdentity ? 1 : 0.9, anchor: .center)
                    .opacity(phase.isIdentity ? 1 : 0.45)
                    .rotation3DEffect(.degrees(phase.value * -9),
                                      axis: (x: 0, y: 1, z: 0), perspective: 0.5)
            }
        }
    }

    /// Lighter version of the same idea for the horizontal card rails.
    @ViewBuilder
    func homeRailDepth(_ reduceMotion: Bool) -> some View {
        if reduceMotion {
            self
        } else {
            scrollTransition(.interactive, axis: .horizontal) { view, phase in
                view
                    .scaleEffect(phase.isIdentity ? 1 : 0.94, anchor: .bottom)
                    .opacity(phase.isIdentity ? 1 : 0.7)
            }
        }
    }
}

// MARK: - Section index line

/// The index line that opens every section: an uppercase kicker, an optional
/// count set in coral, a hairline rule running to the edge, and an optional
/// text action. No icon tile, no card — the rule IS the chrome.
struct HomeSectionHeader: View {
    let kicker: String
    var ctaLabel: String? = nil
    var onCta: (() -> Void)? = nil

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Text(kicker.uppercased())
                .font(.system(size: 11.5, weight: .heavy))
                .tracking(1.8)
                .foregroundStyle(HomePalette.ink)
                .lineLimit(1)

            Rectangle()
                .fill(HomePalette.rule)
                .frame(height: 1)
                .frame(maxWidth: .infinity)

            if let ctaLabel, let onCta {
                Button(action: onCta) {
                    HStack(spacing: 3) {
                        Text(ctaLabel)
                            .font(.system(size: 12, weight: .heavy))
                        Image(systemName: "arrow.right")
                            .font(.system(size: 10, weight: .black))
                    }
                    .foregroundStyle(HomePalette.coral)
                }
                .pressable(scale: 0.9)
            }
        }
        .padding(.horizontal, 20)
    }
}

// MARK: - Numbers strip

/// The line of live numbers directly under the hero: how many pets are
/// waiting, how many volunteer tasks are open, and where. It is the reason
/// to keep scrolling — the scale of the need, stated plainly.
struct HomePulseStrip: View {
    let seeking: Int
    let tasks: Int?
    let city: String

    var body: some View {
        VStack(spacing: 0) {
            Rectangle()
                .fill(HomePalette.rule)
                .frame(height: 1)

            HStack(alignment: .center, spacing: 0) {
                stat(value: "\(seeking)", label: t("home.statSeeking", "ищут дом"))

                if let tasks, tasks > 0 {
                    Rectangle()
                        .fill(HomePalette.rule)
                        .frame(width: 1, height: 26)
                        .padding(.horizontal, 16)
                        .transition(.opacity.combined(with: .scale(scale: 0.85, anchor: .leading)))
                    stat(value: "\(tasks)", label: t("home.statTasks", "задач волонтёрам"))
                        .transition(.opacity.combined(with: .move(edge: .leading)))
                }

                Spacer(minLength: 10)

                if !city.isEmpty {
                    HStack(spacing: 4) {
                        Image(systemName: "mappin.and.ellipse")
                            .font(.system(size: 9.5, weight: .bold))
                        Text(city)
                            .font(.system(size: 11, weight: .heavy))
                            .lineLimit(1)
                    }
                    .foregroundStyle(HomePalette.muted)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .overlay(Capsule().stroke(HomePalette.rule, lineWidth: 1))
                }
            }
            .padding(.vertical, 13)
            .animation(.spring(response: 0.55, dampingFraction: 0.9), value: tasks)
        }
        .padding(.horizontal, 20)
    }

    private func stat(value: String, label: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value)
                .font(.system(size: 25, weight: .black, design: .rounded))
                .foregroundStyle(HomePalette.ink)
                .contentTransition(.numericText())
                .animation(.smooth(duration: 0.5), value: value)
            Text(label.uppercased())
                .font(.system(size: 9, weight: .heavy))
                .tracking(1.1)
                .foregroundStyle(HomePalette.muted)
                .lineLimit(1)
        }
        .fixedSize(horizontal: true, vertical: false)
    }
}

// MARK: - Closing call to action

/// The last block on the page: a full-width ghost row into the catalog and a
/// warm sign-off, so the feed ends on an invitation rather than a cut edge.
struct HomeClosing: View {
    let onAll: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            Button(action: onAll) {
                HStack(spacing: 8) {
                    Text(t("home.allPets", "Смотреть всех питомцев"))
                        .font(.system(size: 14, weight: .heavy))
                        .foregroundStyle(HomePalette.ink)
                    Image(systemName: "arrow.right")
                        .font(.system(size: 12, weight: .black))
                        .foregroundStyle(HomePalette.coral)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 52)
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .stroke(HomePalette.rule, lineWidth: 1)
                )
            }
            .pressable(scale: 0.97)

            HStack(spacing: 6) {
                Image(systemName: "pawprint.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(HomePalette.coral.opacity(0.8))
                Text(t("home.footerLove", "Сделано с любовью для питомцев Узбекистана"))
                    .font(.system(size: 11))
                    .foregroundStyle(HomePalette.muted)
            }
        }
        .padding(.horizontal, 20)
    }
}
