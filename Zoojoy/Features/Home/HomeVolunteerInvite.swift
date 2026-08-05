import SwiftUI
import UIKit

/// The invitation to help. Not an advert for a programme — it names the four
/// things a volunteer actually does (передержка, перевозка, помощь приюту,
/// поиск потеряшек), shows how many tasks are open right now, and hands the
/// person straight to the Telegram bot that signs them up.
///
/// The secondary action keeps the in-app missions feed one tap away, so the
/// card adds a route without taking one away.
struct HomeVolunteerInvite: View {
    /// Open missions on the server; nil while unknown (the pill stays off).
    let openTasks: Int?
    let reduceMotion: Bool
    /// Opens the in-app missions feed.
    let onTasks: () -> Void

    /// The volunteer sign-up bot.
    static let botLink = "https://t.me/zoojoy_volunteer_bot"

    /// True for the beat between the tap and Telegram taking over — the
    /// paper plane leaves and the label says where you are going.
    @State private var launching = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            headline.padding(.top, 14)
            sentence.padding(.top, 9)
            chips.padding(.top, 16)
            actions.padding(.top, 18)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(field)
        .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 30, style: .continuous)
                .strokeBorder(.white.opacity(0.22), lineWidth: 1)
        )
        .shadow(color: HomePalette.coral.opacity(0.34), radius: 22, y: 12)
        .padding(.horizontal, 20)
        .sensoryFeedback(.success, trigger: launching) { _, now in now }
    }

    // MARK: Backdrop

    /// A warm coral-to-violet field with a paw pressed into it. The paw
    /// drifts against the page as the card crosses the screen, which is what
    /// gives the card a back plane instead of a flat fill.
    private var field: some View {
        ZStack {
            LinearGradient(colors: [HomePalette.ember, HomePalette.coral, HomePalette.violet],
                           startPoint: .topLeading, endPoint: .bottomTrailing)

            RadialGradient(colors: [.white.opacity(0.28), .clear],
                           center: .topLeading, startRadius: 8, endRadius: 260)

            Image(systemName: "pawprint.fill")
                .font(.system(size: 196))
                .foregroundStyle(.white.opacity(0.11))
                .rotationEffect(.degrees(-14))
                .offset(x: 94, y: 28)
                .homeParallax(!reduceMotion, amount: 22)
        }
        .clipped()
    }

    // MARK: Blocks

    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            Text(t("home.volKicker", "ВОЛОНТЁРСТВО"))
                .font(.system(size: 10.5, weight: .black))
                .tracking(2)
                .foregroundStyle(.white.opacity(0.85))

            Spacer(minLength: 8)

            if let openTasks, openTasks > 0 {
                HStack(spacing: 6) {
                    LivePip(active: !reduceMotion)
                    Text(liveLabel(openTasks))
                        .font(.system(size: 10, weight: .black))
                        .tracking(0.8)
                        .foregroundStyle(.white)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(.white.opacity(0.18), in: Capsule())
                .overlay(Capsule().strokeBorder(.white.opacity(0.3), lineWidth: 1))
            }
        }
    }

    private var headline: some View {
        Text(t("home.volTitle", "Станьте тем, кто рядом"))
            .font(.system(size: 27, weight: .black, design: .rounded))
            .foregroundStyle(.white)
            .lineLimit(2)
            .minimumScaleFactor(0.8)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var sentence: some View {
        Text(t("home.volBody",
               "Передержать питомца на пару недель, отвезти в клинику, помочь приюту или искать потеряшек — выберите, что вам по силам."))
            .font(.system(size: 13.5))
            .lineSpacing(2)
            .foregroundStyle(.white.opacity(0.94))
            .fixedSize(horizontal: false, vertical: true)
    }

    private var chips: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                chip("house.fill", t("home.volChipFoster", "Передержка"))
                chip("car.fill", t("home.volChipTransport", "Перевозка"))
            }
            HStack(spacing: 8) {
                chip("building.2.fill", t("home.volChipShelter", "Помощь приюту"))
                chip("binoculars.fill", t("home.volChipSearch", "Поиск потеряшек"))
            }
        }
    }

    private func chip(_ symbol: String, _ label: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .bold))
            Text(label)
                .font(.system(size: 11.5, weight: .heavy))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 9)
        .background(.white.opacity(0.16), in: Capsule())
        .overlay(Capsule().strokeBorder(.white.opacity(0.26), lineWidth: 1))
    }

    private var actions: some View {
        HStack(spacing: 10) {
            Button(action: openBot) {
                HStack(spacing: 8) {
                    Image(systemName: "paperplane.fill")
                        .font(.system(size: 14, weight: .bold))
                        .offset(x: launching ? 26 : 0, y: launching ? -12 : 0)
                        .opacity(launching ? 0 : 1)
                    Text(launching
                         ? t("home.volOpening", "Открываем Telegram…")
                         : t("home.volCta", "Написать в Telegram"))
                        .font(.system(size: 14, weight: .black))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .foregroundStyle(HomePalette.coral)
                .frame(maxWidth: .infinity)
                .frame(height: 48)
                .background(.white, in: Capsule())
                .shadow(color: .black.opacity(0.18), radius: 10, y: 5)
            }
            .pressable(scale: 0.95)
            .accessibilityLabel(t("home.volCta", "Написать в Telegram"))

            Button(action: onTasks) {
                Text(t("home.volTasks", "Задачи"))
                    .font(.system(size: 13.5, weight: .heavy))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 18)
                    .frame(height: 48)
                    .background(.white.opacity(0.16), in: Capsule())
                    .overlay(Capsule().strokeBorder(.white.opacity(0.34), lineWidth: 1))
            }
            .pressable(scale: 0.95)
        }
    }

    // MARK: Actions

    /// Hands off to the volunteer bot. `UIApplication.open` (not the in-app
    /// browser) on purpose: a t.me universal link only lands in Telegram if
    /// the OS gets to route it.
    private func openBot() {
        guard let url = URL(string: Self.botLink) else { return }
        guard !reduceMotion else {
            launching = true
            UIApplication.shared.open(url)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { launching = false }
            return
        }
        withAnimation(.spring(response: 0.34, dampingFraction: 0.62)) { launching = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.24) {
            UIApplication.shared.open(url)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
            withAnimation(.easeOut(duration: 0.3)) { launching = false }
        }
    }

    private func liveLabel(_ n: Int) -> String {
        t("home.volLive", "СЕЙЧАС · {{n}} {{word}}")
            .replacingOccurrences(of: "{{n}}", with: "\(n)")
            .replacingOccurrences(of: "{{word}}",
                                  with: pluralRu(n, "ЗАДАЧА", "ЗАДАЧИ", "ЗАДАЧ"))
    }
}

/// The breathing dot that marks a live number. Static under Reduce Motion.
private struct LivePip: View {
    let active: Bool
    @State private var on = false

    var body: some View {
        Circle()
            .fill(Color(hex: 0x8EF6C4))
            .frame(width: 7, height: 7)
            .overlay(
                Circle()
                    .stroke(Color(hex: 0x8EF6C4).opacity(on ? 0 : 0.7), lineWidth: 2)
                    .scaleEffect(on ? 2.4 : 1)
            )
            .animation(active ? .easeOut(duration: 1.4).repeatForever(autoreverses: false) : nil,
                       value: on)
            .onAppear { if active { on = true } }
    }
}
