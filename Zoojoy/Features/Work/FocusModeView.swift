import SwiftUI

/// «Фокус» — a distraction-free, single-task overlay: just the title, the
/// description, and three big status capsules. No board, no feed, no polling.
/// Marking Готово blooms and returns. Presented as a fullScreenCover.
struct FocusModeView: View {
    let task: WorkTask
    var onChanged: (WorkTask) -> Void = { _ in }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var current: WorkTask
    @State private var appear = false
    @State private var busy = false
    @State private var bloom = false

    private let options: [WorkStatus] = [.inProgress, .inReview, .done]

    init(task: WorkTask, onChanged: @escaping (WorkTask) -> Void = { _ in }) {
        self.task = task
        self.onChanged = onChanged
        _current = State(initialValue: task)
    }

    var body: some View {
        ZStack {
            Color.zjBackground.ignoresSafeArea()
            Color.black.opacity(0.45).ignoresSafeArea()

            VStack(spacing: 0) {
                Spacer()
                VStack(spacing: 18) {
                    WorkPriorityChip(priority: current.priorityKind)
                    Text(current.title)
                        .font(.title2.weight(.bold)).foregroundStyle(.primary)
                        .multilineTextAlignment(.center)
                    if let d = current.description, !d.isEmpty {
                        Text(d).font(.body).foregroundStyle(.secondary)
                            .multilineTextAlignment(.center).lineLimit(6)
                    }
                    VStack(spacing: 10) {
                        ForEach(options) { capsule($0) }
                    }
                    .padding(.top, 6)
                }
                .padding(26)
                .glassCard(cornerRadius: 26)
                .padding(.horizontal, 26)
                .scaleEffect(bloom ? 1.04 : (appear ? 1 : 0.9))
                .opacity(appear ? 1 : 0)
                Spacer()
                Button { dismiss() } label: {
                    Text(t("work.exitFocus", "Выйти")).font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.85))
                }
                .padding(.bottom, 34)
                .opacity(appear ? 1 : 0)
            }
        }
        .onAppear {
            if reduceMotion { appear = true }
            else { withAnimation(.spring(response: 0.5, dampingFraction: 0.82)) { appear = true } }
        }
    }

    private func capsule(_ s: WorkStatus) -> some View {
        let active = current.statusKind == s
        return Button { set(s) } label: {
            Text(s.title)
                .font(.headline.weight(.semibold))
                .frame(maxWidth: .infinity).padding(.vertical, 15)
                .background(active ? WorkPalette.status(s) : WorkPalette.status(s).opacity(0.18), in: Capsule())
                .foregroundStyle(active ? .white : WorkPalette.status(s))
        }
        .buttonStyle(.plain)
        .disabled(busy)
    }

    private func set(_ s: WorkStatus) {
        guard !busy, current.statusKind != s else { return }
        busy = true
        let wasDone = current.statusKind == .done
        Task {
            if let updated = try? await WorkAPI.setStatus(current.id, s.rawValue) {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { current = updated }
                onChanged(updated)
                if !wasDone, updated.statusKind == .done {
                    WorkStreakStore.shared.registerCompletion()
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                    withAnimation(.easeOut(duration: 0.4)) { bloom = true }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) { dismiss() }
                }
            }
            busy = false
        }
    }
}
