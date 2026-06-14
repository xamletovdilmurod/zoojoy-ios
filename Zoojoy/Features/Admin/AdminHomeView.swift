import SwiftUI

@MainActor
final class AdminHomeViewModel: ObservableObject {
    @Published var stats: AdminStats?
    @Published var error: String?

    func load() async {
        do { stats = try await AdminAPI.stats() }
        catch { self.error = zjErrorMessage(error) }
    }
}

/// Public entry point for the staff Admin panel — a menu linking to
/// every admin sub-screen, with a live stats header. Gated on the
/// signed-in user's `isStaff == true`; non-staff see a "no access" note.
struct AdminHomeView: View {
    @EnvironmentObject private var auth: AuthStore
    @StateObject private var model = AdminHomeViewModel()

    private var me: User? {
        if case let .signedIn(user) = auth.phase { return user }
        return nil
    }
    private var isStaff: Bool { me?.isStaff == true }

    var body: some View {
        NavigationStack {
            Group {
                if isStaff {
                    panel
                } else {
                    AdmEmpty(
                        title: "Доступ только для модераторов",
                        systemImage: "lock.fill",
                        subtitle: "Этот раздел доступен только сотрудникам."
                    )
                }
            }
            .navigationTitle("Админ-панель")
        }
        .task { if isStaff, model.stats == nil { await model.load() } }
    }

    private var panel: some View {
        List {
            if let s = model.stats {
                Section {
                    HStack(spacing: 10) {
                        AdmStatChip(label: "Жалобы", value: s.pendingReports, total: s.totalReports, color: .red, icon: "exclamationmark.circle.fill")
                        AdmStatChip(label: "Спам", value: s.spamConvos, color: .orange, icon: "shield.slash.fill")
                        AdmStatChip(label: "Баны", value: s.bannedUsers, color: .purple, icon: "person.fill.xmark")
                    }
                    .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
                }
            }

            Section("Модерация") {
                AdmMenuRow("Жалобы", systemImage: "flag.fill", tint: .red,
                           badge: model.stats?.pendingReports ?? 0) { AdminReportsView() }
                AdmMenuRow("AI-флаги", systemImage: "shield.lefthalf.filled", tint: .orange,
                           subtitle: "Автоматические срабатывания фильтра") { AdminFlagsView() }
                AdmMenuRow("Монитор чатов", systemImage: "message.fill", tint: .green,
                           badge: model.stats?.spamConvos ?? 0) { AdminChatMonitorView() }
                AdmMenuRow("Пользователи", systemImage: "person.2.fill", tint: .indigo,
                           subtitle: "Управление аккаунтами") {
                    AdminUsersView(meId: me?.id ?? -1)
                }
            }

            Section("Поддержка и запросы") {
                AdmMenuRow("Поддержка", systemImage: "lifepreserver.fill", tint: .pink,
                           subtitle: "Обращения пользователей") {
                    AdminSupportListView(meId: me?.id ?? -1)
                }
                AdmMenuRow("Premium", systemImage: "rosette", tint: .yellow,
                           subtitle: "Запросы на одобрение") { AdminPremiumView() }
            }

            Section("Контент") {
                AdmMenuRow("Стикерпаки", systemImage: "face.smiling.inverse", tint: .teal,
                           subtitle: "Загрузка и управление") { AdminStickersView() }
                AdmMenuRow("Анимированные эмодзи", systemImage: "sparkles", tint: .mint,
                           subtitle: "Эмодзи, загруженные модераторами") { AdminEmojiView() }
                AdmMenuRow("Рассылка", systemImage: "paperplane.fill", tint: .cyan,
                           subtitle: "Push всем пользователям") { AdminBroadcastView() }
            }

            Section("Платформа") {
                AdmMenuRow("Настройки сайта", systemImage: "gearshape.fill", tint: .gray,
                           subtitle: "Баннер · регламент · версия") { AdminSettingsView() }
                AdmMenuRow("Руководство", systemImage: "book.fill", tint: .purple,
                           subtitle: "Памятка модератора") { AdminHandbookView() }
            }
        }
        .refreshable { await model.load() }
    }
}

/// One stat tile in the dashboard header.
private struct AdmStatChip: View {
    let label: String
    let value: Int
    var total: Int? = nil
    let color: Color
    let icon: String

    var body: some View {
        VStack(spacing: 3) {
            Image(systemName: icon)
                .font(.caption)
                .foregroundStyle(color)
                .frame(width: 28, height: 28)
                .background(color.opacity(0.16), in: RoundedRectangle(cornerRadius: 8))
            Text("\(value)").font(.title3.bold()).foregroundStyle(color)
            Text(label.uppercased()).font(.caption2.bold()).foregroundStyle(.secondary)
            if let total { Text("из \(total)").font(.system(size: 9)).foregroundStyle(.tertiary) }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
    }
}

/// A NavigationLink menu row with icon, optional subtitle, and badge.
private struct AdmMenuRow<Destination: View>: View {
    let title: String
    let systemImage: String
    let tint: Color
    var subtitle: String? = nil
    var badge: Int = 0
    @ViewBuilder let destination: () -> Destination

    init(_ title: String, systemImage: String, tint: Color, subtitle: String? = nil, badge: Int = 0, @ViewBuilder destination: @escaping () -> Destination) {
        self.title = title
        self.systemImage = systemImage
        self.tint = tint
        self.subtitle = subtitle
        self.badge = badge
        self.destination = destination
    }

    var body: some View {
        NavigationLink {
            destination()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: systemImage)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 34)
                    .background(tint, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.body.weight(.semibold))
                    if let subtitle {
                        Text(subtitle).font(.caption).foregroundStyle(.secondary)
                    }
                }
                if badge > 0 {
                    Spacer()
                    Text(badge > 99 ? "99+" : "\(badge)")
                        .font(.caption2.bold())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .background(.red, in: Capsule())
                }
            }
        }
    }
}
