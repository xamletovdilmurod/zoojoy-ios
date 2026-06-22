import SwiftUI

@MainActor
final class AdminFlagsViewModel: ObservableObject {
    @Published var flags: [ContentFlag] = []
    @Published var loading = false
    @Published var error: String?
    @Published var showReviewed = false
    @Published var busyId: Int?

    private var cacheKey: String { "admin.flags.\(showReviewed ? "reviewed" : "new")" }

    func load() async {
        loading = true; error = nil
        let key = cacheKey
        if flags.isEmpty, let cached: [ContentFlag] = ResponseCache.shared.list(for: key) {
            flags = cached
        }
        do { flags = try await AdminAPI.listContentFlags(reviewed: showReviewed, cacheKey: key) }
        catch { if flags.isEmpty { self.error = zjErrorMessage(error) } }
        loading = false
    }

    /// Plain "mark reviewed" — no training verdict.
    func review(_ flag: ContentFlag) async {
        busyId = flag.id; defer { busyId = nil }
        do { try await AdminAPI.reviewFlag(flag.id); await load() }
        catch { self.error = zjErrorMessage(error) }
    }

    /// "Блок верный" / "Не блокировать" — records the moderator verdict
    /// into the AI-feedback training loop and marks the flag reviewed.
    func verdict(_ flag: ContentFlag, _ verdict: FlagVerdict) async {
        busyId = flag.id; defer { busyId = nil }
        do { try await AdminAPI.reviewFlag(flag.id, verdict: verdict); await load() }
        catch { self.error = zjErrorMessage(error) }
    }
}

/// Staff triage of automatic moderation hits (text filter + image
/// classifier). Each row carries the attempted-content snapshot and,
/// for unreviewed flags, the AI-feedback verdict buttons.
struct AdminFlagsView: View {
    @StateObject private var model = AdminFlagsViewModel()

    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $model.showReviewed) {
                Text(t("admin.flags.tab.new", "Новые")).tag(false)
                Text(t("admin.flags.tab.reviewed", "Просмотренные")).tag(true)
            }
            .pickerStyle(.segmented)
            .padding()
            .onChange(of: model.showReviewed) {
                model.flags = []
                Task { await model.load() }
            }

            Group {
                if model.loading && model.flags.isEmpty {
                    ScrollView { SkeletonList(count: 5, style: .card).padding(.top, 8) }
                } else if let error = model.error, model.flags.isEmpty {
                    LoadFailureView(message: error) { Task { await model.load() } }
                } else if model.flags.isEmpty {
                    AdmEmpty(title: t("admin.flags.empty", "Нет флагов в этой категории"), systemImage: "checkmark.circle.fill")
                } else {
                    List(model.flags) { flag in
                        FlagCard(flag: flag, busy: model.busyId == flag.id,
                                 onReview: { Task { await model.review(flag) } },
                                 onVerdict: { v in Task { await model.verdict(flag, v) } })
                            .listRowSeparator(.hidden)
                            .zjRow()
                    }
                    .listStyle(.plain)
                    .refreshable { await model.load() }
                }
            }
        }
        .zjScreen()
        .navigationTitle(t("admin.flags.title", "AI-флаги"))
        .navigationBarTitleDisplayMode(.inline)
        .task { if model.flags.isEmpty { await model.load() } }
    }
}

private struct FlagCard: View {
    let flag: ContentFlag
    let busy: Bool
    let onReview: () -> Void
    let onVerdict: (FlagVerdict) -> Void

    /// The offending user's row. Taps through to their public profile —
    /// mirrors the RN flags screen routing to `/u/{username}`.
    @ViewBuilder private var flaggedUserRow: some View {
        let username = flag.user.username ?? ""
        let inner = HStack(spacing: 6) {
            AdmAvatar(url: flag.user.avatarURL, initial: flag.user.initial, size: 18)
            Text("@\(username)").font(.caption2.bold())
            if let date = flag.createdAt {
                Text("·").foregroundStyle(.tertiary)
                Text(date.ruShort).font(.caption2).foregroundStyle(.tertiary)
            }
        }
        if username.isEmpty {
            inner
        } else {
            NavigationLink { UserProfileView(username: username) } label: { inner }
                .buttonStyle(.plain)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                ZStack {
                    Color(.tertiarySystemFill)
                    if let url = flag.attemptedImageURL {
                        AsyncImage(url: url) { $0.resizable().scaledToFill() } placeholder: {
                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        }
                    } else {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    }
                }
                .frame(width: 56, height: 56)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(flag.matchedRuleLabel.isEmpty ? flag.matchedRule : flag.matchedRuleLabel)
                            .font(.caption.bold())
                        AdmStatusPill(text: flag.wasBlocked ? t("admin.flags.status.blocked", "ЗАБЛОКИРОВАНО") : t("admin.flags.status.passed", "ПРОПУЩЕНО"),
                                      color: flag.wasBlocked ? .red : .orange)
                    }
                    if !flag.matchedTerm.isEmpty {
                        Text("\(t("admin.flags.match", "Совпадение")): «\(flag.matchedTerm)»")
                            .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                    }
                    flaggedUserRow
                        .padding(.top, 2)
                }
                Spacer(minLength: 0)
            }

            if !flag.attemptedText.isEmpty {
                Text(flag.attemptedText)
                    .font(.caption)
                    .foregroundStyle(.primary)
                    .lineLimit(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                    .background(Color.zjElevated, in: RoundedRectangle(cornerRadius: 8))
            }

            if !flag.reviewed {
                HStack(spacing: 8) {
                    Button { onVerdict(.confirmBlock) } label: {
                        Label(FlagVerdict.confirmBlock.label, systemImage: "checkmark.shield.fill")
                            .font(.caption.bold()).frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent).tint(.red)
                    Button { onVerdict(.falsePositive) } label: {
                        Label(FlagVerdict.falsePositive.label, systemImage: "xmark.shield.fill")
                            .font(.caption.bold()).frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered).tint(.green)
                }
                Button { onReview() } label: {
                    Text(t("admin.flags.justReviewed", "Просто просмотрено")).font(.caption.bold()).frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered).tint(.secondary)
                .disabled(busy)
            }
        }
        .padding(.vertical, 6)
        .disabled(busy)
        .opacity(busy ? 0.6 : 1)
    }
}
