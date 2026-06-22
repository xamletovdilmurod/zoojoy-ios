import SwiftUI

@MainActor
final class AdminPremiumViewModel: ObservableObject {
    @Published var requests: [AdminPremiumRequest] = []
    @Published var loading = false
    @Published var error: String?
    @Published var filter: AdminPremiumStatus = .pending
    @Published var busy = false

    private var cacheKey: String { "admin.premium.\(filter.rawValue)" }

    func load() async {
        loading = true; error = nil
        let key = cacheKey
        if requests.isEmpty, let cached: [AdminPremiumRequest] = ResponseCache.shared.list(for: key) {
            requests = cached
        }
        do { requests = try await AdminAPI.listPremiumRequests(status: filter, cacheKey: key) }
        catch { if requests.isEmpty { self.error = zjErrorMessage(error) } }
        loading = false
    }

    func approve(_ r: AdminPremiumRequest) async {
        busy = true; defer { busy = false }
        do { try await AdminAPI.approvePremium(r.id); await load() }
        catch { self.error = zjErrorMessage(error) }
    }

    func reject(_ r: AdminPremiumRequest, note: String) async {
        busy = true; defer { busy = false }
        do { try await AdminAPI.rejectPremium(r.id, note: note); await load() }
        catch { self.error = zjErrorMessage(error) }
    }
}

/// Premium-request approvals — staff approve or reject (with note).
struct AdminPremiumView: View {
    @StateObject private var model = AdminPremiumViewModel()
    @State private var rejectFor: AdminPremiumRequest?

    var body: some View {
        VStack(spacing: 0) {
            AdmChips(values: AdminPremiumStatus.allCases,
                     label: { $0.chipLabel },
                     selection: $model.filter,
                     color: { statusColor($0) })
                .onChange(of: model.filter) {
                    model.requests = []
                    Task { await model.load() }
                }

            Group {
                if model.loading && model.requests.isEmpty {
                    ScrollView { SkeletonList(count: 4, style: .card).padding(.top, 8) }
                } else if let error = model.error, model.requests.isEmpty {
                    LoadFailureView(message: error) { Task { await model.load() } }
                } else if model.requests.isEmpty {
                    AdmEmpty(title: t("admin.empty.generic", "Здесь пока пусто"), systemImage: "rosette")
                } else {
                    List(model.requests) { r in
                        PremiumCard(request: r,
                                    onApprove: { Task { await model.approve(r) } },
                                    onReject: { rejectFor = r })
                            .listRowSeparator(.hidden)
                            .disabled(model.busy)
                            .zjRow()
                    }
                    .listStyle(.plain)
                    .refreshable { await model.load() }
                }
            }
            .zjScreen()
        }
        .navigationTitle(t("admin.premium.title", "Premium"))
        .navigationBarTitleDisplayMode(.inline)
        .task { if model.requests.isEmpty { await model.load() } }
        .sheet(item: $rejectFor) { r in
            RejectNoteSheet(request: r) { note in
                Task { await model.reject(r, note: note); rejectFor = nil }
            } onCancel: { rejectFor = nil }
        }
    }
}

private func statusColor(_ s: AdminPremiumStatus) -> Color {
    switch s {
    case .approved: return .green
    case .rejected: return .red
    case .pending: return .orange
    }
}

private struct PremiumCard: View {
    let request: AdminPremiumRequest
    let onApprove: () -> Void
    let onReject: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                AdmAvatar(url: request.user.avatarURL, initial: request.user.initial, size: 48)
                VStack(alignment: .leading, spacing: 2) {
                    Text(request.user.name).font(.subheadline.bold()).lineLimit(1)
                    Text("@\(request.user.username ?? "")").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                AdmStatusPill(text: request.status.badge, color: statusColor(request.status))
            }

            if !request.reason.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text(t("admin.premium.reason", "ПРИЧИНА")).font(.caption2.bold()).foregroundStyle(.secondary)
                    Text(request.reason).font(.subheadline)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(Color.zjElevated, in: RoundedRectangle(cornerRadius: 12))
            }

            if !request.decisionNote.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text(t("admin.premium.moderatorReply", "ОТВЕТ МОДЕРАТОРА")).font(.caption2.bold()).foregroundStyle(.pink)
                    Text(request.decisionNote).font(.subheadline)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(Color.pink.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
            }

            if let date = request.createdAt {
                Text(date.ruDateTime).font(.caption2).foregroundStyle(.tertiary)
            }

            if request.status == .pending {
                HStack(spacing: 8) {
                    Button(role: .destructive) { onReject() } label: {
                        Text(t("admin.premium.reject", "Отклонить")).font(.subheadline.bold()).frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered).tint(.red)
                    Button { onApprove() } label: {
                        Text(t("admin.premium.approve", "Одобрить")).font(.subheadline.bold()).frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent).tint(.green)
                }
            }
        }
        .padding(.vertical, 6)
    }
}

private struct RejectNoteSheet: View {
    let request: AdminPremiumRequest
    let onReject: (String) -> Void
    let onCancel: () -> Void
    @State private var note = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("\(request.user.name) \(t("admin.premium.willSeeReply", "увидит ваш ответ."))")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section(t("admin.premium.rejectReason", "Причина отклонения")) {
                    TextField(t("admin.premium.rejectPlaceholder", "Например: Заполните профиль и попробуйте снова."), text: $note, axis: .vertical)
                        .lineLimit(3...8)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .dismissKeyboardOnTap()
            .navigationTitle(t("admin.premium.rejectRequest", "Отклонить запрос"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(t("common.cancel", "Отмена")) { onCancel() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(t("admin.premium.reject", "Отклонить"), role: .destructive) {
                        onReject(note.trimmingCharacters(in: .whitespacesAndNewlines))
                    }
                }
            }
        }
    }
}
