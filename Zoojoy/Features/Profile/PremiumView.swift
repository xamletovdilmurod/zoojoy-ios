import SwiftUI

@MainActor
final class PremiumViewModel: ObservableObject {
    @Published var request: PremiumRequest?
    @Published var reason = ""
    @Published var loading = false
    @Published var submitting = false
    @Published var alert: AlertItem?

    struct AlertItem: Identifiable { let id = UUID(); let title: String; let message: String }

    func load() async {
        loading = true; defer { loading = false }
        if request == nil, let cached: PremiumRequest = ResponseCache.shared.object(for: ProfileCacheKey.premiumRequest) {
            request = cached
        }
        if let fresh = try? await ProfileAPI.fetchPremiumRequest() { request = fresh }
        if let existing = request?.reason, !existing.isEmpty, reason.isEmpty { reason = existing }
    }

    func submit() async {
        let trimmed = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        let snapshot = request
        let reasonSnapshot = reason
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
            request = (request ?? PremiumRequest()).withPending(reason: trimmed)
            reason = ""
        }
        do {
            request = try await ProfileAPI.submitPremiumRequest(reason: trimmed)
            alert = .init(title: "Запрос отправлен",
                          message: "Модераторы рассмотрят заявку в течение нескольких дней.")
        } catch {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                request = snapshot
                reason = reasonSnapshot
            }
            alert = .init(title: "Не удалось отправить", message: zjErrorMessage(error))
        }
    }
}

private extension PremiumRequest {
    init() {}

    func withPending(reason: String) -> PremiumRequest {
        var copy = self
        copy.status = .pending
        copy.reason = reason
        copy.decisionNote = nil
        copy.reviewedAt = nil
        return copy
    }
}

/// Premium status / request screen. Approval flips `verified_tier` to
/// "premium", unlocking decorations. Apple 2.1(b) restricts the request
/// form to staff; everyone else sees status + benefits only. Mirrors RN
/// `app/profile/premium.tsx`.
struct PremiumView: View {
    @EnvironmentObject private var store: ProfileStore
    @StateObject private var model = PremiumViewModel()

    private var me: MeDetail? { store.me }
    private var canRequest: Bool { me?.isStaff == true || me?.isSuperuser == true }
    private var status: PremiumRequestStatus? { model.request?.status }

    private let benefits: [(emoji: String, title: String, sub: String)] = [
        ("🎨", "Рамка вокруг аватара", "9 цветовых решений"),
        ("🐾", "Эмодзи рядом с именем", "Виден всем пользователям"),
        ("✨", "Острая Premium-галочка", "Особый стиль значка"),
        ("🎟", "Доступ к ранним функциям", "Стикеры, реакции, темы чатов"),
    ]

    var body: some View {
        ScrollView {
            if model.loading && model.request == nil {
                PremiumSkeleton()
            } else {
                VStack(spacing: 16) {
                    hero
                    if let status { statusPill(status) }
                    benefitsCard
                    if canRequest, status != .pending, status != .approved { requestForm }
                }
                .padding()
            }
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("Premium-доступ")
        .navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.interactively)
        .dismissKeyboardOnTap()
        .task { await model.load() }
        .alert(item: $model.alert) { item in
            Alert(title: Text(item.title), message: Text(item.message), dismissButton: .default(Text("OK")))
        }
    }

    private var hero: some View {
        VStack(spacing: 12) {
            Circle().fill(profileGold).frame(width: 88, height: 88)
                .overlay(Text("✨").font(.system(size: 44)))
            Text("Premium-доступ").font(.title2.weight(.bold))
            Text("Откройте рамку аватара, эмодзи-статус и ранние функции.")
                .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .padding(.vertical, 18)
    }

    @ViewBuilder private func statusPill(_ status: PremiumRequestStatus) -> some View {
        switch status {
        case .pending:
            pill(color: .orange, title: "⏳ На рассмотрении",
                 body: "Заявка отправлена. Мы свяжемся с вами после проверки.")
        case .approved:
            pill(color: .green, title: "✓ Premium активирован" + remainingSuffix,
                 body: "Откройте настройки, чтобы выбрать рамку и эмодзи рядом с именем.")
        case .rejected:
            pill(color: .red, title: "✗ Заявка отклонена",
                 body: model.request?.decisionNote ?? "Можно подать заявку повторно позже.")
        }
    }

    private var remainingSuffix: String {
        guard let until = me?.premiumUntil else { return me?.isPremiumActive == true ? "  ·  бессрочно" : "" }
        let ms = until.timeIntervalSinceNow
        if ms <= 0 { return "" }
        let days = Int(ms / 86_400)
        if days >= 30 { return "  ·  осталось \(days / 30) мес." }
        if days >= 1 { return "  ·  осталось \(days) дн." }
        return "  ·  осталось <1 ч."
    }

    private func pill(color: Color, title: String, body: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.subheadline.weight(.bold)).foregroundStyle(color)
            Text(body).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(color.opacity(0.45), lineWidth: 1))
    }

    private var benefitsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("ЧТО ВХОДИТ").font(.caption2.weight(.bold)).foregroundStyle(.secondary)
            VStack(spacing: 0) {
                ForEach(benefits, id: \.title) { b in
                    HStack(spacing: 12) {
                        Text(b.emoji).font(.title2)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(b.title).font(.subheadline.weight(.semibold))
                            Text(b.sub).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    .padding(.vertical, 10)
                }
            }
            .padding(.horizontal, 12)
            .background(Color(.secondarySystemGroupedBackground),
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }

    private var requestForm: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Зачем вам Premium? (минимум 20 символов)")
                .font(.subheadline).foregroundStyle(.secondary)
            TextEditor(text: $model.reason)
                .frame(minHeight: 140)
                .padding(8)
                .background(Color(.secondarySystemGroupedBackground),
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            Text("\(model.reason.count) / 2000")
                .font(.caption2).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .trailing)
            Button {
                Task { await model.submit() }
            } label: {
                Group {
                    if model.submitting { ProgressView() }
                    else { Text(status == .rejected ? "Подать снова" : "Отправить заявку").fontWeight(.bold) }
                }
                .frame(maxWidth: .infinity).padding(.vertical, 14)
                .foregroundStyle(.black)
                .background(profileGold, in: Capsule())
            }
            .disabled(model.submitting || model.reason.trimmingCharacters(in: .whitespaces).count < 20)
            .opacity(model.reason.trimmingCharacters(in: .whitespaces).count < 20 ? 0.5 : 1)
        }
    }
}

/// Cold-load placeholder for the Premium screen — hero badge, title,
/// subtitle, status pill, benefits card, and form, mirroring RN's
/// skeleton so the screen doesn't pop.
private struct PremiumSkeleton: View {
    var body: some View {
        VStack(spacing: 16) {
            VStack(spacing: 12) {
                Circle().fill(profileSkeletonFill).frame(width: 88, height: 88)
                SkeletonBar(width: 170, height: 22)
                SkeletonBar(width: 220, height: 13)
                SkeletonBar(width: 160, height: 13)
            }
            .padding(.vertical, 18)

            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(profileSkeletonFill).frame(height: 72)

            VStack(alignment: .leading, spacing: 8) {
                SkeletonBar(width: 90, height: 11)
                VStack(spacing: 0) {
                    ForEach(0..<4, id: \.self) { _ in SkeletonRow(avatar: true, lines: 2) }
                }
                .padding(.horizontal, 12)
                .background(Color(.secondarySystemGroupedBackground),
                            in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }

            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(profileSkeletonFill).frame(height: 140)
            RoundedRectangle(cornerRadius: 999, style: .continuous)
                .fill(profileSkeletonFill).frame(height: 48)
        }
        .padding()
        .shimmering()
        .accessibilityHidden(true)
    }
}
