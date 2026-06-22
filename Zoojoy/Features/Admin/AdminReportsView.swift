import SwiftUI

@MainActor
final class AdminReportsViewModel: ObservableObject {
    @Published var reports: [AdminReport] = []
    @Published var loading = false
    @Published var error: String?
    @Published var filter: ReportFilter = .pending
    @Published var acting = false

    enum ReportFilter: String, CaseIterable, Hashable {
        case pending, reviewed, actionTaken, dismissed, all
        var apiStatus: AdminReportStatus? {
            switch self {
            case .pending: return .pending
            case .reviewed: return .reviewed
            case .actionTaken: return .actionTaken
            case .dismissed: return .dismissed
            case .all: return nil
            }
        }
        var label: String {
            switch self {
            case .pending: return "Ожидает"
            case .reviewed: return "Проверено"
            case .actionTaken: return "Бан"
            case .dismissed: return "Отклонено"
            case .all: return "Все"
            }
        }
    }

    private var cacheKey: String { "admin.reports.\(filter.rawValue)" }

    func load() async {
        loading = true; error = nil
        let key = cacheKey
        if reports.isEmpty, let cached: [AdminReport] = ResponseCache.shared.list(for: key) {
            reports = cached
        }
        do {
            reports = try await AdminAPI.listReports(status: filter.apiStatus, all: filter == .all, cacheKey: key)
        } catch { if reports.isEmpty { self.error = zjErrorMessage(error) } }
        loading = false
    }

    func act(_ report: AdminReport, action: AdminReportAction, responseText: String) async -> Bool {
        acting = true; defer { acting = false }
        do {
            try await AdminAPI.actOnReport(report.id, action: action, responseText: responseText.isEmpty ? nil : responseText)
            await load()
            return true
        } catch { self.error = zjErrorMessage(error); return false }
    }
}

/// Moderation report queue. Tap a report to open the action sheet
/// (dismiss / review / ban-for-N).
struct AdminReportsView: View {
    @StateObject private var model = AdminReportsViewModel()
    @State private var selected: AdminReport?

    var body: some View {
        VStack(spacing: 0) {
            AdmChips(values: AdminReportsViewModel.ReportFilter.allCases,
                     label: { filterLabel($0) },
                     selection: $model.filter)
                .onChange(of: model.filter) {
                    model.reports = []
                    Task { await model.load() }
                }

            Group {
                if model.loading && model.reports.isEmpty {
                    ScrollView { SkeletonList(count: 6, style: .card).padding(.top, 8) }
                } else if let error = model.error, model.reports.isEmpty {
                    LoadFailureView(message: error) { Task { await model.load() } }
                } else if model.reports.isEmpty {
                    AdmEmpty(title: t("admin.reports.empty.title", "Нет жалоб"), systemImage: "checkmark.seal.fill",
                             subtitle: model.filter == .pending ? t("admin.reports.empty.allHandled", "Все обработаны") : t("admin.reports.empty.none", "Пусто"))
                } else {
                    List(model.reports) { report in
                        Button { selected = report } label: { ReportRow(report: report) }
                            .buttonStyle(.plain)
                            .zjRow()
                    }
                    .listStyle(.plain)
                    .refreshable { await model.load() }
                }
            }
            .zjScreen()
        }
        .navigationTitle(t("admin.reports.title", "Жалобы"))
        .navigationBarTitleDisplayMode(.inline)
        .task { if model.reports.isEmpty { await model.load() } }
        .sheet(item: $selected) { report in
            ReportActionSheet(report: report, model: model) { selected = nil }
        }
    }

    @MainActor
    private func filterLabel(_ f: AdminReportsViewModel.ReportFilter) -> String {
        switch f {
        case .pending: return t("admin.reports.filter.pending", "Ожидает")
        case .reviewed: return t("admin.reports.filter.reviewed", "Проверено")
        case .actionTaken: return t("admin.reports.filter.ban", "Бан")
        case .dismissed: return t("admin.reports.filter.dismissed", "Отклонено")
        case .all: return t("catalog.all", "Все")
        }
    }
}

private func reportStatusColor(_ s: AdminReportStatus) -> Color {
    switch s {
    case .pending: return .orange
    case .reviewed: return .blue
    case .actionTaken: return .red
    case .dismissed: return .gray
    }
}

private struct ReportRow: View {
    let report: AdminReport
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                AdmAvatar(url: report.reporter.avatarURL, initial: report.reporter.initial, size: 32)
                Text(report.reporter.name).font(.subheadline.bold()).lineLimit(1)
                Spacer()
                AdmStatusPill(text: report.status.label, color: reportStatusColor(report.status))
            }
            Text(report.reason).font(.caption.bold()).foregroundStyle(.pink)
            if !report.description.isEmpty {
                Text(report.description).font(.subheadline).foregroundStyle(.primary).lineLimit(2)
            }
            if let date = report.createdAt {
                Text(date.ruDateTime).font(.caption2).foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 4)
    }
}

private struct ReportActionSheet: View {
    let report: AdminReport
    @ObservedObject var model: AdminReportsViewModel
    let onDone: () -> Void

    @State private var response = ""
    @State private var pendingBan: (hours: Int, label: String)?

    var body: some View {
        NavigationStack {
            Form {
                Section("\(t("admin.reports.reportNumber", "Жалоба")) #\(report.id)") {
                    Text(report.reason).font(.subheadline.bold())
                    if !report.description.isEmpty {
                        Text(report.description).font(.subheadline)
                    }
                }
                Section(t("admin.reports.responseToUser", "Ответ пользователю (необязательно)")) {
                    TextField(t("admin.reports.responsePlaceholder", "Спасибо за сигнал…"), text: $response, axis: .vertical)
                        .lineLimit(3...6)
                }
                Section(t("admin.reports.actionSection", "Действие")) {
                    Button {
                        Task { if await model.act(report, action: .dismiss, responseText: response) { onDone() } }
                    } label: { Label(t("admin.reports.dismiss", "Отклонить"), systemImage: "xmark") }
                    Button {
                        Task { if await model.act(report, action: .review, responseText: response) { onDone() } }
                    } label: { Label(t("admin.reports.filter.reviewed", "Проверено"), systemImage: "eye") }
                }
                Section(t("admin.reports.banSection", "Бан (если жалоба на юзера)")) {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 90))], spacing: 8) {
                        ForEach(AdmBan.options, id: \.hours) { opt in
                            Button(role: .destructive) {
                                pendingBan = opt
                            } label: {
                                Text(opt.label).font(.caption.bold()).frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                            .tint(.red)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .dismissKeyboardOnTap()
            .disabled(model.acting)
            .navigationTitle(t("admin.reports.reportNumber", "Жалоба"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(t("common.close", "Закрыть")) { onDone() } }
            }
            .confirmationDialog(
                t("admin.reports.banConfirmTitle", "Заблокировать пользователя?"),
                isPresented: Binding(get: { pendingBan != nil }, set: { if !$0 { pendingBan = nil } }),
                titleVisibility: .visible
            ) {
                if let ban = pendingBan {
                    Button("\(t("admin.reports.banConfirm", "Забанить")) (\(ban.label))", role: .destructive) {
                        let action = banAction(for: ban.hours)
                        Task { if await model.act(report, action: action, responseText: response) { onDone() } }
                    }
                }
                Button(t("common.cancel", "Отмена"), role: .cancel) { pendingBan = nil }
            }
        }
    }

    private func banAction(for hours: Int) -> AdminReportAction {
        switch hours {
        case 1: return .ban1
        case 6: return .ban6
        case 24: return .ban24
        case 72: return .ban72
        case 168: return .ban168
        default: return .ban720
        }
    }
}
