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
    let onOpenCircle: () -> Void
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

    // Hold-to-record gesture state.
    @State private var holdActive = false
    @State private var dragOffset: CGSize = .zero
    @State private var locked = false
    @State private var micDenied = false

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
            // Circle-video lives OUTSIDE the capsule now, beside the mic; it
            // collapses away the instant text is typed (send takes its slot).
            if !hasText { circleButton }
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

    /// Circle-video — its own glass circle beside the mic (Telegram layout).
    private var circleButton: some View {
        Button { onOpenCircle() } label: {
            CircleRecordGlyph(size: 24, color: .pink)
                .frame(width: 48, height: 48)
        }
        .buttonStyle(.plain)
        .liquidGlass(Circle())
        .transition(.scale.combined(with: .opacity))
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
                    Image(systemName: "arrow.up")
                        .font(.system(size: 19, weight: .bold))
                        .foregroundStyle(.white)
                }
            }
            .buttonStyle(.plain)
            // mic ⇄ plane morph: the send circle scales+fades in as the mic
            // leaves, animated by the parent's `.animation(value: hasText)`.
            .transition(.scale.combined(with: .opacity))
        } else {
            micButton
        }
    }

    /// Press-and-hold to record; release to send; slide left past the
    /// threshold to cancel; slide up to lock for hands-free. Matches the
    /// RN hold-to-talk mic + the slide-to-cancel / lock gestures.
    private var micButton: some View {
        Image(systemName: "mic.fill")
            .font(.system(size: 21))
            .foregroundStyle(.pink)
            .frame(width: 48, height: 48)
            .liquidGlass(Circle())
            .scaleEffect(holdActive ? 1.3 : 1)
            .background(
                Circle()
                    .fill(Color.pink.opacity(holdActive ? 0.18 : 0))
                    .frame(width: 60, height: 60)
            )
            .animation(.spring(response: 0.3, dampingFraction: 0.7), value: holdActive)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        if !holdActive { beginHold() }
                        dragOffset = value.translation
                        // Lock when the finger travels far enough up.
                        if value.translation.height < lockThreshold && !locked {
                            withAnimation(.spring) { locked = true }
                        }
                    }
                    .onEnded { value in
                        endHold(translation: value.translation)
                    }
            )
    }

    // MARK: - Recording tray (in place of the input row)

    private var recordingTray: some View {
        HStack(spacing: 12) {
            if !locked {
                Button { cancelRecording() } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 18))
                        .foregroundStyle(.red)
                }
                .transition(.opacity)
            }

            Circle()
                .fill(.red)
                .frame(width: 9, height: 9)
                .opacity(holdActive || locked ? 1 : 0.3)
                .modifier(BlinkModifier())

            Text(VoiceMessageView.fmt(voice.elapsed))
                .font(.subheadline.monospacedDigit().weight(.semibold))
                .foregroundStyle(.primary)

            liveWaveform

            Spacer(minLength: 0)

            if locked {
                Text(t("composer.locked", "Зафиксировано"))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                Button { finishRecording(send: true) } label: {
                    ZStack {
                        Circle().fill(Color.pink).frame(width: 40, height: 40)
                        Image(systemName: "arrow.up")
                            .font(.system(size: 18, weight: .bold))
                            .foregroundStyle(.white)
                    }
                }
                .buttonStyle(.plain)
            } else {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.left")
                        .font(.caption.weight(.bold))
                    Text(aboutToCancel ? t("composer.releaseToCancel", "Отпустите для отмены") : t("composer.slideToCancel", "Влево — отмена"))
                        .font(.caption2.weight(.medium))
                }
                .foregroundStyle(aboutToCancel ? .red : .secondary)
                .offset(x: max(dragOffset.width / 3, -40))
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .transition(.move(edge: .trailing).combined(with: .opacity))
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

    /// Floating lock chip above the mic while a hold is in progress —
    /// slide the finger up onto it to lock hands-free recording.
    private var lockedHint: some View {
        VStack {
            Image(systemName: "lock.fill")
                .font(.caption)
                .foregroundStyle(.white)
                .padding(8)
                .background(Color.pink, in: Circle())
                .padding(.trailing, 16)
                .padding(.bottom, 70)
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .transition(.scale.combined(with: .opacity))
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

/// Telegram-style INLINE emoji keyboard: a fixed-height grid that swaps in
/// below the composer in place of the system keyboard (NOT a modal sheet).
/// Tapping a glyph inserts it into the draft; the composer's smile/keyboard
/// button raises and dismisses this panel. Mirrors the RN sticker/emoji
/// panel just enough to insert a glyph; full sticker packs stay out of
/// scope for the native composer.
struct InlineEmojiPanel: View {
    let onPick: (String) -> Void

    /// Header text is localized in the section `header:` builder (a
    /// @MainActor view context) — `t(...)` may not run in this stored
    /// `static let`, so each group carries its localization key + the
    /// original Russian fallback alongside its emojis.
    private static let groups: [(key: String, ru: String, emojis: [String])] = [
        ("composer.emoji.smileys", "Смайлы", ["😀","😁","😂","🤣","😊","😍","😘","😉","😎","🥳","😋","🤗","🤔","😴","😭","😢","😡","🥺","😅","😇"]),
        ("composer.emoji.gestures", "Жесты",  ["👍","👎","👏","🙏","💪","✌️","🤝","👌","🤙","👋","🫶","🤞","✊","🖐️"]),
        ("composer.emoji.hearts", "Сердца", ["❤️","🧡","💛","💚","💙","💜","🖤","🤍","💕","💖","💔","❣️"]),
        ("composer.emoji.animals", "Звери",  ["🐶","🐱","🐭","🐹","🐰","🦊","🐻","🐼","🐨","🐯","🦁","🐮","🐷","🐸","🐵","🐔","🐧","🦄","🐝","🦋"]),
        ("composer.emoji.other", "Прочее", ["🔥","⭐️","🌟","✨","🎉","🎂","🍕","☕️","🌸","🌈","⚡️","💯","🐾","🎵"]),
    ]

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 7)

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14, pinnedViews: [.sectionHeaders]) {
                ForEach(Self.groups, id: \.key) { group in
                    Section {
                        LazyVGrid(columns: columns, spacing: 6) {
                            ForEach(group.emojis, id: \.self) { emoji in
                                Button { onPick(emoji) } label: {
                                    Text(emoji).font(.system(size: 30))
                                        .frame(maxWidth: .infinity, minHeight: 38)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    } header: {
                        Text(t(group.key, group.ru))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 4)
                            .background(.bar)
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 8)
            .padding(.bottom, 12)
        }
        // Translucent so the chat scrolls under it (Telegram-style); adapts to
        // light/dark automatically, unlike a hardcoded box.
        .background(.ultraThinMaterial)
    }
}
