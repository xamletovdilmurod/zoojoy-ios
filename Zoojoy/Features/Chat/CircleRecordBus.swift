import SwiftUI

/// Shared signal channel between the composer's record gesture — which lives on
/// the composer mic/video button — and the round-video recorder cover. A live
/// touch can't be handed to a freshly-presented view, so (exactly like
/// Telegram's input-panel button driving `VideoMessageCameraScreen`) the
/// composer drives recording through this bus and the recorder reflects it:
///
///   • hold the video button → `begin()` presents the cover AND the recorder
///     starts capturing as soon as the camera is live (release-to-send).
///   • slide UP past the lock threshold → `lock()` (hands-free; release is then
///     a no-op and the recorder shows a STOP button).
///   • slide LEFT past the cancel threshold, or release after sliding left →
///     `finish = .cancel` (discard).
///   • release otherwise → `finish = .send` (stop + send immediately, no review).
@MainActor
final class CircleRecordBus: ObservableObject {
    enum Phase { case idle, recording, locked }
    enum Finish { case send, cancel }

    @Published var phase: Phase = .idle
    /// Live finger translation from the composer button (negative y = up = toward
    /// lock, negative x = left = toward cancel) — drives the recorder's hint UI.
    @Published var dragOffset: CGSize = .zero
    /// Set by the composer on release; the recorder consumes it and clears it.
    @Published var finish: Finish?

    var isActive: Bool { phase != .idle }

    /// Present the recorder with the system cover animation suppressed, so the
    /// recorder's own spring is the only motion (matches the open animation).
    func begin() {
        guard phase == .idle else { return }
        dragOffset = .zero
        finish = nil
        var tx = Transaction(); tx.disablesAnimations = true
        withTransaction(tx) { phase = .recording }
    }

    /// Hands-free: used both by the slide-up gesture and by the attachment-menu
    /// entry (a tap, with no held finger to release).
    func beginLocked() {
        begin()
        phase = .locked
    }

    func lock() { if phase == .recording { phase = .locked } }

    func reset() {
        dragOffset = .zero
        finish = nil
        var tx = Transaction(); tx.disablesAnimations = true
        withTransaction(tx) { phase = .idle }
    }
}
