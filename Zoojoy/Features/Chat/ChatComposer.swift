import SwiftUI

/// Telegram-exact chat composer. Mirrors `components/chat/InlineComposer`
/// + `ComposerIcons` + the hold-to-talk mic from the RN conversation
/// screen.
///
/// Layout, left→right:
///   • emoji + paperclip pinned inside the rounded pill's edges; the
///     paperclip opens the Telegram-style attachment panel (photo/video,
///     file, location, live location, contact, circle)
///   • a circle-video button (only while the field is empty)
///   • a right action button that MORPHS mic ⇄ paper-plane:
///       – empty field → mic; press-and-hold records voice, release sends,
///         slide left to cancel, slide up to LOCK for hands-free
///       – non-empty field → paper-plane send (light haptic on tap)
///
/// All recording UX lives here so `ConversationView` only wires the
/// callbacks (send text / voice / open circle recorder / open attachments).
struct ChatComposer: View {
    @Binding var draft: String
    let editing: Bool
    let onSendText: () -> Void
    let onTyping: () -> Void
    /// Fired on every draft text change so the owner can persist the
    /// per-chat draft (Telegram-style). Distinct from `onTyping` (a
    /// throttled presence heartbeat) — this never throttles.
    let onDraftChange: () -> Void
    let onSendVoice: (_ data: Data, _ localURL: URL, _ duration: Int) -> Void
    /// Shared round-video record session. The video-button hold drives it
    /// (begin / lock / cancel / send); the recorder cover reflects it.
    @ObservedObject var circle: CircleRecordBus
    /// Open the Telegram-style attachment panel (paperclip tap).
    let onOpenAttachments: () -> Void
    let onEmoji: (String) -> Void

    @StateObject private var voice = VoiceRecorder()
    /// Telegram-style INLINE emoji keyboard: when true a ~280pt emoji grid
    /// swaps in BELOW the composer in place of the system keyboard. Tapping
    /// the smile toggles it; tapping the abc button or the text field
    /// returns to the system keyboard. Never a modal sheet.
    @State private var showEmojiPanel = false
    @FocusState private var fieldFocused: Bool

    // Hold-to-record gesture state. The tap-vs-hold timing lives in the UIKit
    // touch layer (HoldOrTapButton) — native recognizers, like Telegram's
    // TGModernConversationInputMicButton — so a tap never gets dropped. These
    // only drive the SwiftUI visuals, written from the touch-layer callbacks.
    @State private var holdActive = false
    @State private var dragOffset: CGSize = .zero
    @State private var locked = false
    @State private var micDenied = false

    /// Telegram-style ONE right button: a short TAP toggles voice ⇄ circle (the
    /// glyph cross-fades); PRESS-AND-HOLD records the current mode (voice inline
    /// / circle recorder). One drag recognizer separates tap from hold by time.
    enum ComposerMode { case voice, circle }
    @State private var composerMode: ComposerMode = .voice

    /// Slide thresholds (points) for cancel-left / lock-up, tuned to feel
    /// like Telegram on a 390pt-wide screen.
    private let cancelThreshold: CGFloat = -90
    private let lockThreshold: CGFloat = -80

    private var hasText: Bool {
        !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    private var aboutToCancel: Bool { dragOffset.width < cancelThreshold && !locked }

    var body: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .bottomTrailing) {
                // The composer row stays MOUNTED while recording so the
                // mic button's hold gesture keeps receiving onChanged /
                // onEnded — if it were removed mid-gesture, release-to-send
                // would silently never fire. The tray simply covers it.
                composerRow
                    .opacity(voice.isRecording ? 0 : 1)
                if voice.isRecording {
                    recordingTray
                }
                // While holding (not yet locked), float a lock chip above
                // the mic — slide the finger up onto it to lock hands-free.
                if holdActive && !locked && voice.isRecording { lockedHint }
            }
            // Inline emoji panel, swapped in below the composer in place of
            // the system keyboard (Telegram-style). It animates up from the
            // bottom and pushes nothing else off-screen because the parent
            // already sits on the keyboard's safe-area inset.
            if showEmojiPanel {
                InlineEmojiPanel { onEmoji($0) }
                    .frame(height: 280)
                    .transition(.move(edge: .bottom))
            }
        }
        // The liquid-glass backing is applied ONCE by the composerBar around
        // both this and the reply/edit strips (a single GlassEffect surface,
        // no seam); this view stays background-free.
        .animation(.spring(response: 0.32, dampingFraction: 0.86), value: voice.isRecording)
        .animation(.snappy(duration: 0.18), value: hasText)
        .animation(.spring(response: 0.3, dampingFraction: 0.9), value: showEmojiPanel)
        // Bringing the system keyboard up (tapping the field) must dismiss
        // the emoji panel so the two never fight for the bottom slot.
        .onChange(of: fieldFocused) { _, focused in
            if focused && showEmojiPanel { showEmojiPanel = false }
        }
        .alert(t("composer.micAccessTitle", "Доступ к микрофону"), isPresented: $micDenied) {
            Button(t("common.ok", "OK"), role: .cancel) {}
        } message: {
            Text(t("composer.micAccessBody", "Разрешите доступ к микрофону в Настройках."))
        }
    }

    // MARK: - Composer row (idle)

    /// Telegram iOS layout: a single rounded pill holding [emoji · text ·
    /// attach], with the morphing mic⇄send circle as a separate control to
    /// the right of the pill. A standalone circle-video button sits between
    /// the pill and the mic while the field is empty (this app's extra
    /// feature; it collapses away the moment text is typed so the send
    /// circle slots in cleanly).
    private var composerRow: some View {
        // Three SEPARATE liquid-glass shapes floating over the chat — a
        // paperclip circle, the message capsule (with the round-video glyph
        // inside), and the mic/send circle — no bar background, no borders.
        HStack(alignment: .bottom, spacing: 7) {
            attachButton
            inputPill
            // ONE morphing right button: send (text) ⇄ voice/circle toggle.
            actionButton
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
    }

    /// The message capsule: the text field with the sticker button tucked
    /// inside on the right (opens the sticker/emoji panel). Liquid glass, no
    /// border line.
    private var inputPill: some View {
        HStack(alignment: .bottom, spacing: 2) {
            TextField(editing ? t("chat.editMessage", "Измени сообщение…") : t("chat.message", "Сообщение"),
                      text: $draft, axis: .vertical)
                .textFieldStyle(.plain)
                .focused($fieldFocused)
                .lineLimit(1...6)
                .font(.body)
                .padding(.vertical, 11)
                .padding(.leading, 16)
                .onChange(of: draft) { _, _ in onTyping(); onDraftChange() }
            stickerButton
        }
        .padding(.trailing, 6)
        .liquidGlass(Capsule())
    }

    /// Smile ⇄ keyboard toggle, Telegram-exact: when the inline emoji panel
    /// is open the glyph flips to a keyboard so the same button swaps back
    /// to the system keyboard.
    /// In-capsule sticker/emoji button — opens the inline sticker panel (or
    /// flips back to the keyboard while it's open). Telegram puts it here.
    private var stickerButton: some View {
        Button { toggleEmojiPanel() } label: {
            Image(systemName: showEmojiPanel ? "keyboard" : "face.smiling")
                .font(.system(size: 23))
                .foregroundStyle(.secondary)
                .frame(width: 40, height: 40)
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(.plain)
    }

    /// Smile tapped: if the panel is showing, return to the keyboard;
    /// otherwise resign the keyboard FIRST (so it slides down) and raise the
    /// emoji panel in its place. Matches Telegram's keyboard ⇄ emoji swap.
    private func toggleEmojiPanel() {
        if showEmojiPanel {
            showEmojiPanel = false
            fieldFocused = true
        } else {
            fieldFocused = false
            showEmojiPanel = true
        }
    }

    /// Paperclip → opens the Telegram-style attachment panel (photo/video,
    /// file, location, live location, contact, circle). A light haptic on
    /// tap so the panel entrance feels tactile.
    private var attachButton: some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            fieldFocused = false
            showEmojiPanel = false
            onOpenAttachments()
        } label: {
            Image(systemName: "paperclip")
                .font(.system(size: 21))
                .foregroundStyle(.secondary)
                .rotationEffect(.degrees(-45))
                .frame(width: 48, height: 48)
        }
        .buttonStyle(.plain)
        .liquidGlass(Circle())
    }


    // MARK: - Morphing right action (mic ⇄ send)

    @ViewBuilder
    private var actionButton: some View {
        if hasText {
            Button {
                // Telegram-fast send: a crisp haptic the instant the plane
                // is tapped, in lockstep with the optimistic bubble pop-in.
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                onSendText()
            } label: {
                ZStack {
                    Circle().fill(Color.pink).frame(width: 48, height: 48)
                    // Telegram ships a paper-plane (SendIcon), not an up-arrow.
                    Image(systemName: "paperplane.fill")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(.white)
                        .offset(x: -1)
                }
            }
            .buttonStyle(.plain)
            // mic ⇄ plane morph: the send circle scales+fades in as the mic
            // leaves, animated by the parent's `.animation(value: hasText)`.
            .transition(.scale.combined(with: .opacity))
        } else {
            modeButton
        }
    }

    /// ONE button: a short TAP toggles voice ⇄ circle (the glyph cross-fades);
    /// a PRESS-AND-HOLD records the current mode — voice inline (slide to cancel
    /// / up to lock), or the circle recorder. A single drag recognizer separates
    /// tap from hold by time, so the tap never gets eaten by a rival gesture.
    private var modeButton: some View {
        let isVoice = composerMode == .voice
        return ZStack {
            Image(systemName: "mic")
                .font(.system(size: 22, weight: .regular))
                .opacity(isVoice ? 1 : 0)
                .scaleEffect(isVoice ? 1 : 0.6)
            TelegramVideoIcon(size: 24)
                .opacity(isVoice ? 0 : 1)
                .scaleEffect(isVoice ? 0.6 : 1)
                .rotationEffect(.degrees(isVoice ? -35 : 0))
        }
        .foregroundStyle(.pink)
        .animation(.spring(response: 0.36, dampingFraction: 0.74), value: isVoice)
        .frame(width: 48, height: 48)
        .liquidGlass(Circle())
        .scaleEffect(holdActive ? 1.3 : 1)
        .background(
            Circle().fill(Color.pink.opacity(holdActive ? 0.18 : 0)).frame(width: 60, height: 60)
        )
        .animation(.spring(response: 0.3, dampingFraction: 0.7), value: holdActive)
        // Native UIKit tap/hold (Telegram's model) — no SwiftUI gesture
        // arbitration, so the tap always lands. The layer covers the 48×48
        // button; release-before-threshold = tap, hold past it = record.
        .overlay {
            HoldOrTapButton(
                holdDelay: 0.2,
                onTap: { toggleMode() },
                onHoldBegan: {
                    holdActive = true
                    if composerMode == .voice { beginHold() }
                    else { circle.begin() }   // present recorder + start capture
                },
                onHoldChanged: { translation in
                    if composerMode == .voice {
                        dragOffset = translation
                        if translation.height < lockThreshold && !locked {
                            withAnimation(.spring) { locked = true }
                        }
                    } else {
                        // Round video: feed the live finger offset to the
                        // recorder's lock/cancel hints; slide UP past the
                        // threshold locks it hands-free (Telegram-exact).
                        circle.dragOffset = translation
                        if translation.height < lockThreshold && circle.phase == .recording {
                            UISelectionFeedbackGenerator().selectionChanged()
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { circle.lock() }
                        }
                    }
                },
                onHoldEnded: { translation in
                    if composerMode == .voice { endHold(translation: translation) }
                    else { endHoldCircle(translation) }
                    holdActive = false
                },
                onHoldCancelled: {
                    if composerMode == .voice { endHold(translation: .zero) }
                    else if circle.phase != .locked { circle.finish = .cancel }
                    holdActive = false
                }
            )
        }
    }

    private func toggleMode() {
        UISelectionFeedbackGenerator().selectionChanged()
        withAnimation(.spring(response: 0.34, dampingFraction: 0.7)) {
            composerMode = (composerMode == .voice) ? .circle : .voice
        }
    }

    /// Release of the round-video hold (Telegram): if locked it's a no-op (the
    /// recorder's own STOP drives it); if the finger went left past the cancel
    /// threshold, discard; otherwise stop + send immediately.
    private func endHoldCircle(_ translation: CGSize) {
        guard circle.phase != .locked else { return }
        circle.finish = (translation.width < cancelThreshold) ? .cancel : .send
    }

    // MARK: - Recording tray (in place of the input row)

    private var recordingTray: some View {
        HStack(spacing: 10) {
            if locked {
                // Locked hands-free: trash · dot+timer · waveform · send.
                Button { cancelRecording() } label: {
                    Image(systemName: "trash").font(.system(size: 18)).foregroundStyle(.red)
                }
                .buttonStyle(.plain)
                recDot
                timerLabel
                liveWaveform
                Spacer(minLength: 0)
                Text(t("composer.locked", "Зафиксировано"))
                    .font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                lockedSendButton
            } else {
                // Held (Telegram layout): dot+timer left, slide-to-cancel
                // centre, and the mic stays at the right with a live mic-level
                // ripple pulsing behind it.
                recDot
                timerLabel
                Spacer(minLength: 0)
                slideToCancelRow
                Spacer(minLength: 0)
                micRipple
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .transition(.move(edge: .trailing).combined(with: .opacity))
    }

    private var recDot: some View {
        Circle()
            .fill(Color(red: 0.953, green: 0.239, blue: 0.169))   // Telegram rec red #F33D2B
            .frame(width: 9, height: 9)
            .opacity(holdActive || locked ? 1 : 0.3)
            .modifier(BlinkModifier())
    }

    private var timerLabel: some View {
        Text(VoiceMessageView.fmt(voice.elapsed))
            .font(.subheadline.monospacedDigit().weight(.semibold))
            .foregroundStyle(.primary)
    }

    /// "‹ slide to cancel" that translates left with the finger and flips red
    /// when past the cancel threshold (Telegram's slideToCancel label).
    private var slideToCancelRow: some View {
        HStack(spacing: 6) {
            Image(systemName: "chevron.left").font(.caption.weight(.bold))
            Text(aboutToCancel ? t("composer.releaseToCancel", "Отпустите для отмены")
                               : t("composer.slideToCancel", "Влево — отмена"))
                .font(.caption2.weight(.medium))
        }
        .foregroundStyle(aboutToCancel ? .red : .secondary)
        .offset(x: max(dragOffset.width / 2, -70))
        .opacity(aboutToCancel ? 1 : max(0.3, 1 + dragOffset.width / 120))
    }

    /// The mic held at the right during recording, with a soft circle that
    /// expands with the live mic level (Telegram's 220pt micDecoration, scaled).
    private var micRipple: some View {
        let level = voice.meterLevels.last ?? 0
        return ZStack {
            Circle().fill(Color.pink.opacity(0.16))
                .frame(width: 46 + level * 120, height: 46 + level * 120)
            Image(systemName: "mic.fill").font(.system(size: 22)).foregroundStyle(.pink)
        }
        .frame(width: 48, height: 48)
        .animation(.easeOut(duration: 0.12), value: level)
    }

    private var lockedSendButton: some View {
        Button { finishRecording(send: true) } label: {
            ZStack {
                Circle().fill(Color.pink).frame(width: 40, height: 40)
                Image(systemName: "paperplane.fill")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(.white)
                    .offset(x: -1)
            }
        }
        .buttonStyle(.plain)
    }

    /// Live mic-level bars driven by `VoiceRecorder.meterLevels` so the
    /// user sees their voice while holding to record (Telegram-style).
    private var liveWaveform: some View {
        HStack(spacing: 2) {
            ForEach(Array(voice.meterLevels.suffix(22).enumerated()), id: \.offset) { _, lvl in
                Capsule()
                    .fill(Color.pink.opacity(0.85))
                    .frame(width: 2.5, height: max(3, lvl * 22))
            }
        }
        .frame(height: 22)
        .animation(.linear(duration: 0.05), value: voice.meterLevels)
    }

    /// Telegram-style slide-up lock: a 40×60 vertical pill floating above the
    /// mic. The padlock closes and the chip lifts toward the finger as it slides
    /// up, snapping to locked hands-free at the threshold (mirrors Telegram's
    /// `LockView`).
    private var lockedHint: some View {
        // 0 → 1 as the finger rises from rest to the lock threshold.
        let progress = min(1, max(0, dragOffset.height / lockThreshold))
        return VStack(spacing: 5) {
            Image(systemName: progress > 0.85 ? "lock.fill" : "lock.open.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color.pink)
                .contentTransition(.symbolEffect(.replace))
            Image(systemName: "chevron.up")
                .font(.system(size: 10, weight: .heavy))
                .foregroundStyle(.secondary)
                .opacity(1 - progress)
                .offset(y: -progress * 3)
        }
        .frame(width: 40, height: 60)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(.white.opacity(0.15), lineWidth: 1))
        .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
        .scaleEffect(1 + progress * 0.06)
        .offset(y: -progress * 8)
        .padding(.trailing, 10)
        .padding(.bottom, 66)
        .frame(maxWidth: .infinity, alignment: .trailing)
        .transition(.scale(scale: 0.6).combined(with: .opacity))
    }

    // MARK: - Recording control

    private func beginHold() {
        holdActive = true
        locked = false
        dragOffset = .zero
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        Task {
            if await voice.requestPermission() {
                voice.start()
            } else {
                holdActive = false
                micDenied = true
            }
        }
    }

    private func endHold(translation: CGSize) {
        holdActive = false
        if locked {
            // Locked: ignore the release, the tray's own buttons drive it.
            return
        }
        if translation.width < cancelThreshold {
            cancelRecording()
        } else {
            finishRecording(send: true)
        }
        dragOffset = .zero
    }

    private func finishRecording(send: Bool) {
        locked = false
        holdActive = false
        if send, let (data, url, secs) = voice.finish() {
            onSendVoice(data, url, secs)
        } else {
            voice.cancel()
        }
    }

    private func cancelRecording() {
        locked = false
        holdActive = false
        dragOffset = .zero
        voice.cancel()
        UIImpactFeedbackGenerator(style: .rigid).impactOccurred()
    }
}

// MARK: - Round-video glyph

/// Telegram's video-message glyph: a rounded-square OUTLINE with a centered
/// circle OUTLINE (a round video inside a frame) — matching the icon Telegram
/// ships (`Chat/Input/Text/IconVideo`). Strokes adopt the foreground style.
private struct TelegramVideoIcon: View {
    var size: CGFloat = 24
    private var lineWidth: CGFloat { size * 0.085 }
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.30, style: .continuous)
                .stroke(style: StrokeStyle(lineWidth: lineWidth, lineJoin: .round))
                .frame(width: size - lineWidth, height: size - lineWidth)
            Circle()
                .stroke(lineWidth: lineWidth)
                .frame(width: size * 0.46, height: size * 0.46)
        }
        .frame(width: size, height: size)
    }
}

// MARK: - Native tap/hold touch layer

/// A transparent UIKit touch layer for the mic/video button. A single
/// `UILongPressGestureRecognizer` (minimumPressDuration 0) brackets every touch;
/// a `holdDelay` timer splits a TAP (released first → onTap) from a HOLD (timer
/// fires → onHoldBegan, then onHoldChanged/Ended track the slide). This mirrors
/// Telegram's `TGModernConversationInputMicButton` and, being native, never
/// loses the tap to SwiftUI gesture arbitration the way two SwiftUI gestures did.
private struct HoldOrTapButton: UIViewRepresentable {
    var holdDelay: TimeInterval = 0.2
    var onTap: () -> Void
    var onHoldBegan: () -> Void
    var onHoldChanged: (CGSize) -> Void
    var onHoldEnded: (CGSize) -> Void
    var onHoldCancelled: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UIView {
        let v = UIView()
        v.backgroundColor = .clear
        v.isMultipleTouchEnabled = false
        let lp = UILongPressGestureRecognizer(target: context.coordinator,
                                              action: #selector(Coordinator.handle(_:)))
        lp.minimumPressDuration = 0
        lp.allowableMovement = .greatestFiniteMagnitude   // we handle the slide ourselves
        lp.delegate = context.coordinator
        v.addGestureRecognizer(lp)
        return v
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.parent = self
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: HoldOrTapButton
        private var timer: Timer?
        private var didHold = false
        private var start: CGPoint = .zero
        init(_ parent: HoldOrTapButton) { self.parent = parent }

        @objc func handle(_ g: UILongPressGestureRecognizer) {
            switch g.state {
            case .began:
                didHold = false
                start = g.location(in: g.view)
                timer?.invalidate()
                timer = Timer.scheduledTimer(withTimeInterval: parent.holdDelay, repeats: false) { [weak self] _ in
                    guard let self, !self.didHold else { return }
                    self.didHold = true
                    self.parent.onHoldBegan()
                }
            case .changed:
                guard didHold else { return }
                let p = g.location(in: g.view)
                parent.onHoldChanged(CGSize(width: p.x - start.x, height: p.y - start.y))
            case .ended:
                timer?.invalidate(); timer = nil
                if didHold {
                    let p = g.location(in: g.view)
                    parent.onHoldEnded(CGSize(width: p.x - start.x, height: p.y - start.y))
                } else {
                    parent.onTap()
                }
                didHold = false
            case .cancelled, .failed:
                timer?.invalidate(); timer = nil
                if didHold { parent.onHoldCancelled() }
                didHold = false
            default:
                break
            }
        }

        func gestureRecognizer(_ g: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }
}

// MARK: - Blink modifier

/// Telegram's recording dot pulses; a tiny opacity blink reads as "live".
private struct BlinkModifier: ViewModifier {
    @State private var on = true
    func body(content: Content) -> some View {
        content
            .opacity(on ? 1 : 0.35)
            .onAppear {
                withAnimation(.easeInOut(duration: 0.7).repeatForever(autoreverses: true)) { on = false }
            }
    }
}

// MARK: - Inline emoji keyboard panel

/// Recently-used emoji store — Telegram shows a Recents row first.
enum EmojiRecents {
    private static let key = "composer.emoji.recents"
    static func load() -> [String] { UserDefaults.standard.stringArray(forKey: key) ?? [] }
    static func push(_ e: String) {
        var r = load().filter { $0 != e }
        r.insert(e, at: 0)
        UserDefaults.standard.set(Array(r.prefix(24)), forKey: key)
    }
}

/// Telegram-style INLINE emoji keyboard that swaps in below the composer in
/// place of the system keyboard: a Recents row, a moderator-uploaded ANIMATED
/// section (GIFs that actually play, via /emojis), the unicode groups with
/// floating headers, and a bottom category strip that jumps to a section.
/// Tapping inserts the glyph and remembers it in Recents.
struct InlineEmojiPanel: View {
    let onPick: (String) -> Void

    private struct Group: Identifiable {
        let id: String, icon: String, key: String, ru: String, emojis: [String]
    }
    /// `t(...)` is @MainActor so each group carries its key + Russian fallback.
    private static let groups: [Group] = [
        .init(id: "smileys", icon: "face.smiling", key: "composer.emoji.smileys", ru: "Смайлы",
              emojis: ["😀","😃","😄","😁","😆","😅","😂","🤣","🥲","😊","😇","🙂","🙃","😉","😌","😍","🥰","😘","😗","😙","😚","😋","😛","😝","😜","🤪","🤨","🧐","🤓","😎","🥳","😏","😒","😔","😟","🙁","😣","😖","😫","😩","🥺","😢","😭","😤","😠","😡","🤬","🤯","😳","🥵","🥶","😱","😨","😰","😥","😓","🤗","🤔","🤭","🤫","😶","😐","😴","🤤","😪"]),
        .init(id: "gestures", icon: "hand.raised.fill", key: "composer.emoji.gestures", ru: "Жесты",
              emojis: ["👍","👎","👌","🤌","🤏","✌️","🤞","🫰","🤟","🤘","🤙","👈","👉","👆","👇","☝️","👋","🤚","🖐️","✋","🖖","👏","🙌","🫶","👐","🤲","🙏","✊","👊","🤛","🤜","💪"]),
        .init(id: "hearts", icon: "heart.fill", key: "composer.emoji.hearts", ru: "Сердца",
              emojis: ["❤️","🧡","💛","💚","💙","💜","🖤","🤍","🤎","💕","💞","💓","💗","💖","💘","💝","💔","❣️","💟","♥️","💌"]),
        .init(id: "animals", icon: "pawprint.fill", key: "composer.emoji.animals", ru: "Звери",
              emojis: ["🐶","🐱","🐭","🐹","🐰","🦊","🐻","🐼","🐨","🐯","🦁","🐮","🐷","🐸","🐵","🙈","🙉","🙊","🐔","🐧","🐦","🐤","🦄","🐝","🦋","🐌","🐞","🐢","🐙","🦀","🐠","🐬","🐳","🐾"]),
        .init(id: "food", icon: "fork.knife", key: "composer.emoji.food", ru: "Еда",
              emojis: ["🍏","🍎","🍐","🍊","🍋","🍌","🍉","🍇","🍓","🫐","🍒","🍑","🥭","🍍","🥥","🥝","🍅","🥑","🌽","🌶️","🥕","🍕","🍔","🍟","🌭","🍿","🧀","🍰","🎂","🍩","🍪","☕️","🍵","🧋","🍺"]),
        .init(id: "other", icon: "star.fill", key: "composer.emoji.other", ru: "Прочее",
              emojis: ["🔥","⭐️","🌟","✨","💫","🎉","🎊","🎈","🎁","🏆","🥇","⚡️","💥","💯","✅","❌","❓","❗️","🌈","☀️","🌸","🌹","🌷","🍀","🐾","🎵","🎶","💤","💬","👀"]),
    ]

    @State private var animated: [AnimatedEmoji] = []
    @State private var recents: [String] = EmojiRecents.load()
    @State private var active = "smileys"

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 4), count: 8)

    var body: some View {
        ScrollViewReader { proxy in
            VStack(spacing: 0) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8, pinnedViews: [.sectionHeaders]) {
                        if !recents.isEmpty {
                            sectionView(id: "recent", title: t("composer.emoji.recent", "Недавние")) { emojiGrid(recents) }
                        }
                        if !animated.isEmpty {
                            sectionView(id: "animated", title: t("composer.emoji.animated", "Анимированные")) { animatedGrid }
                        }
                        ForEach(Self.groups) { g in
                            sectionView(id: g.id, title: t(g.key, g.ru)) { emojiGrid(g.emojis) }
                        }
                    }
                    .padding(.horizontal, 10).padding(.top, 6).padding(.bottom, 10)
                }
                Divider().opacity(0.4)
                categoryStrip(proxy)
            }
        }
        .background(.ultraThinMaterial)
        .task { if animated.isEmpty { animated = (try? await ChatAPI.fetchAnimatedEmojis()) ?? [] } }
    }

    @ViewBuilder
    private func sectionView<Content: View>(id: String, title: String, @ViewBuilder content: () -> Content) -> some View {
        Section {
            content()
        } header: {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 4)
                .background(.bar)
        }
        .id(id)
    }

    private func emojiGrid(_ emojis: [String]) -> some View {
        LazyVGrid(columns: columns, spacing: 4) {
            ForEach(emojis, id: \.self) { e in
                Button { pick(e) } label: {
                    Text(e).font(.system(size: 30)).frame(maxWidth: .infinity, minHeight: 40)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var animatedGrid: some View {
        LazyVGrid(columns: columns, spacing: 4) {
            ForEach(animated) { ae in
                Button { pick(ae.emoji) } label: {
                    AnimatedImage(url: ae.gifURL, contentMode: .fit, animated: false)
                        .frame(width: 34, height: 34)
                        .frame(maxWidth: .infinity, minHeight: 40)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func categoryStrip(_ proxy: ScrollViewProxy) -> some View {
        HStack(spacing: 0) {
            stripIcon("recent", "clock", show: !recents.isEmpty, proxy)
            stripIcon("animated", "sparkles", show: !animated.isEmpty, proxy)
            ForEach(Self.groups) { g in stripIcon(g.id, g.icon, show: true, proxy) }
        }
        .padding(.horizontal, 6).padding(.vertical, 5)
        .background(.bar)
    }

    @ViewBuilder
    private func stripIcon(_ id: String, _ icon: String, show: Bool, _ proxy: ScrollViewProxy) -> some View {
        if show {
            Button {
                active = id
                withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(id, anchor: .top) }
            } label: {
                Image(systemName: icon)
                    .font(.system(size: 17))
                    .foregroundStyle(active == id ? Color.pink : Color.secondary)
                    .frame(maxWidth: .infinity, minHeight: 30)
            }
            .buttonStyle(.plain)
        }
    }

    private func pick(_ e: String) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        EmojiRecents.push(e)
        recents = EmojiRecents.load()
        onPick(e)
    }
}
