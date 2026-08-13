import SwiftUI

/// The "finish your profile" card on the home page. Signup now asks for an
/// address and a password and nothing else, so this is where the name, the
/// photo, the city, the phone and the two lines about yourself are actually
/// asked for — once, warmly, with the progress made visible.
///
/// It reads the percentage straight off `/users/me/`
/// (`accounts/profile_completion.py` owns the arithmetic) and never derives
/// its own. At 100% it takes one victory lap and retires; the host decides
/// it should never appear again.
struct HomeProfileNudge: View {
    let completion: ProfileCompletion
    /// True for the beat right after the fifth item lands — the card swaps to
    /// its finished face and bursts before the host takes it away.
    var celebrating: Bool = false
    let reduceMotion: Bool
    /// Opens the profile editor.
    let onFill: () -> Void
    /// Puts the card away until the next visit.
    let onDismiss: () -> Void

    /// The drawn length of the ring — animated separately from `completion`
    /// so the arc sweeps into place on appear instead of snapping.
    @State private var drawn: CGFloat = 0
    /// Bumped once, a beat after `celebrating` turns on, so the burst overlay
    /// is already mounted when its trigger changes.
    @State private var burst = 0

    private var accent: Color { celebrating ? HomePalette.mint : HomePalette.coral }
    private var missing: [ProfileCompletionItem] { completion.missingItems }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            kickerRow
            summaryRow.padding(.top, 13)

            if !celebrating, !missing.isEmpty {
                missingBlock.padding(.top, 16)
                fillButton.padding(.top, 15)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(field)
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .stroke(accent.opacity(0.3), lineWidth: 1)
        )
        .padding(.horizontal, 20)
        .overlay(CelebrationBurst(trigger: burst,
                                  caption: t("home.profileNudgeDone", "Профиль заполнен!")))
        .animation(reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.86),
                   value: celebrating)
        .onAppear { sweepRing(delay: 0.22) }
        .onChange(of: completion.percent) { _, _ in sweepRing(delay: 0) }
        .task(id: celebrating) {
            guard celebrating else { return }
            try? await Task.sleep(nanoseconds: 160_000_000)
            burst += 1
        }
    }

    // MARK: Backdrop

    /// A faint wash in the accent colour with an oversized profile glyph
    /// pressed into the corner, drifting against the page as the card crosses
    /// the screen so it reads as having a back plane.
    private var field: some View {
        ZStack {
            LinearGradient(colors: [accent.opacity(0.16), HomePalette.violet.opacity(0.09)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)

            Image(systemName: celebrating ? "checkmark.seal.fill" : "person.crop.circle.dashed")
                .font(.system(size: 148))
                .foregroundStyle(accent.opacity(0.09))
                .rotationEffect(.degrees(-10))
                .offset(x: 112, y: 34)
                .homeParallax(!reduceMotion, amount: 18)
        }
        .clipped()
    }

    // MARK: Blocks

    private var kickerRow: some View {
        HStack(alignment: .center, spacing: 8) {
            Text(t("home.profileNudgeKicker", "ВАШ ПРОФИЛЬ"))
                .font(.system(size: 10.5, weight: .black))
                .tracking(1.9)
                .foregroundStyle(accent)

            Spacer(minLength: 8)

            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 10.5, weight: .black))
                    .foregroundStyle(HomePalette.muted)
                    .frame(width: 26, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(t("common.close", "Закрыть"))
        }
    }

    private var summaryRow: some View {
        HStack(alignment: .center, spacing: 16) {
            ring
            VStack(alignment: .leading, spacing: 5) {
                Text(celebrating
                     ? t("home.profileNudgeDone", "Профиль заполнен!")
                     : t("home.profileNudgeTitle", "Заполните профиль"))
                    .font(.system(size: 19, weight: .black, design: .rounded))
                    .foregroundStyle(HomePalette.ink)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                Text(celebrating
                     ? t("home.profileNudgeDoneBody", "Отлично! Теперь вас легко узнать.")
                     : t("home.profileNudgeBody", "Людям спокойнее отдавать питомца тому, о ком они что-то знают."))
                    .font(.system(size: 12.5))
                    .lineSpacing(1.5)
                    .foregroundStyle(HomePalette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
    }

    /// The percentage as an arc: a hairline track, a coral→violet sweep that
    /// turns mint on completion, and the number counting up in the middle.
    private var ring: some View {
        ZStack {
            Circle()
                .stroke(HomePalette.rule, lineWidth: 8)

            Circle()
                .trim(from: 0, to: drawn)
                .stroke(
                    AngularGradient(
                        colors: celebrating
                            ? [HomePalette.mint, HomePalette.mint]
                            : [HomePalette.violet, HomePalette.coral, HomePalette.ember],
                        center: .center, startAngle: .degrees(0), endAngle: .degrees(360)
                    ),
                    style: StrokeStyle(lineWidth: 8, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))

            HStack(alignment: .firstTextBaseline, spacing: 0) {
                Text("\(completion.percent)")
                    .font(.system(size: 21, weight: .black, design: .rounded))
                    .contentTransition(.numericText())
                Text("%")
                    .font(.system(size: 11, weight: .black, design: .rounded))
                    .baselineOffset(1)
            }
            .foregroundStyle(HomePalette.ink)
        }
        .frame(width: 76, height: 76)
        .accessibilityElement()
        .accessibilityLabel(t("home.profileNudgeKicker", "ВАШ ПРОФИЛЬ"))
        .accessibilityValue("\(completion.percent)%")
    }

    private var missingBlock: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(t("home.profileNudgeMissing", "Осталось добавить"))
                .font(.system(size: 10, weight: .heavy))
                .tracking(1.3)
                .foregroundStyle(HomePalette.muted)

            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 106), spacing: 8, alignment: .leading)],
                alignment: .leading, spacing: 8
            ) {
                ForEach(missing) { item in chip(item) }
            }
        }
    }

    private func chip(_ item: ProfileCompletionItem) -> some View {
        HStack(spacing: 6) {
            Image(systemName: item.symbol)
                .font(.system(size: 10.5, weight: .bold))
            Text(item.localizedLabel)
                .font(.system(size: 12, weight: .heavy))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Spacer(minLength: 0)
        }
        .foregroundStyle(HomePalette.ink)
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .background(Color.zjGroupedElevated, in: Capsule())
        .overlay(Capsule().strokeBorder(HomePalette.rule, lineWidth: 1))
    }

    private var fillButton: some View {
        Button(action: onFill) {
            HStack(spacing: 8) {
                Text(t("home.profileNudgeCta", "Заполнить профиль"))
                    .font(.system(size: 14, weight: .black))
                Image(systemName: "arrow.right")
                    .font(.system(size: 12, weight: .black))
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .frame(height: 46)
            .background(
                LinearGradient(colors: [HomePalette.ember, HomePalette.coral],
                               startPoint: .topLeading, endPoint: .bottomTrailing),
                in: Capsule()
            )
            .shadow(color: HomePalette.coral.opacity(0.32), radius: 10, y: 5)
        }
        .pressable(scale: 0.96)
    }

    // MARK: Motion

    private func sweepRing(delay: Double) {
        let target = CGFloat(completion.fraction)
        guard !reduceMotion else { drawn = target; return }
        withAnimation(.spring(response: 0.9, dampingFraction: 0.85).delay(delay)) {
            drawn = target
        }
    }
}

/// Hosts the profile editor for the nudge's call to action.
///
/// `EditProfileView` seeds its fields from `ProfileStore.me` in `onAppear`,
/// so the store must already hold a FRESH profile before the form is built —
/// open it against an empty (or day-old cached) store and the fields render
/// blank, which a save would then write back over the real values.
struct HomeProfileEditorHost: View {
    /// Called when the editor closes, so Home can re-read the completion %.
    var onFinished: () -> Void = {}
    @StateObject private var store = ProfileStore()
    /// Flips once `/users/me/` has answered, so the form is only built with
    /// real values behind it.
    @State private var ready = false

    var body: some View {
        NavigationStack {
            Group {
                if !ready {
                    ProgressView()
                        .controlSize(.large)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .zjScreen()
                } else if store.me == nil {
                    LoadFailureView(message: store.error ?? t("common.error", "Ошибка")) {
                        Task { await reload() }
                    }
                    .zjScreen()
                } else {
                    EditProfileView(onFinished: onFinished).environmentObject(store)
                }
            }
            .task { await reload() }
        }
    }

    private func reload() async {
        ready = false
        await store.load(force: true)
        ready = true
    }
}
