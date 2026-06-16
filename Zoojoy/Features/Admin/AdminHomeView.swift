import SwiftUI

@MainActor
final class AdminHomeViewModel: ObservableObject {
    @Published var stats: AdminStats?
    @Published var error: String?

    private let cacheKey = "admin.stats"

    func load() async {
        if stats == nil, let cached: AdminStats = ResponseCache.shared.object(for: cacheKey) {
            stats = cached
        }
        do { stats = try await AdminAPI.stats(cacheKey: cacheKey) }
        catch { if stats == nil { self.error = zjErrorMessage(error) } }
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

    /// Dynamic menu subtitles driven by the live stats, mirroring the RN
    /// tiles' `sub` (e.g. "3 ожидает" / "Все обработаны").
    @MainActor private var reportsSubtitle: String {
        let n = model.stats?.pendingReports ?? 0
        return n > 0 ? "\(n) \(t("admin.home.pending", "ожидает"))" : t("admin.home.allHandled", "Все обработаны")
    }
    @MainActor private var chatSubtitle: String {
        let n = model.stats?.spamConvos ?? 0
        return n > 0 ? "\(n) \(t("admin.home.markedSpam", "помечено спамом"))" : t("admin.home.conversations", "Переписки")
    }
    @MainActor private var usersSubtitle: String {
        let n = model.stats?.bannedUsers ?? 0
        return n > 0 ? "\(n) \(t("admin.home.banned", "забанено"))" : t("admin.home.manageAccounts", "Управление аккаунтами")
    }

    var body: some View {
        NavigationStack {
            Group {
                if isStaff {
                    panel
                } else {
                    AdmEmpty(
                        title: t("admin.home.noAccessTitle", "Доступ только для модераторов"),
                        systemImage: "lock.fill",
                        subtitle: t("admin.home.noAccessSubtitle", "Этот раздел доступен только сотрудникам.")
                    )
                }
            }
            .navigationTitle(t("admin.home.title", "Админ-панель"))
        }
        .task {
            guard isStaff else { return }
            await model.load()
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 30 * 1_000_000_000)
                if Task.isCancelled { break }
                await model.load()
            }
        }
    }

    private var panel: some View {
        List {
            Section {
                AdmRoleBanner(user: me)
                    .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
            }

            if let s = model.stats {
                Section {
                    HStack(spacing: 10) {
                        AdmStatChip(label: t("admin.home.reports", "Жалобы"), value: s.pendingReports, total: s.totalReports, color: .red, icon: "exclamationmark.circle.fill")
                        AdmStatChip(label: t("admin.home.spam", "Спам"), value: s.spamConvos, color: .orange, icon: "shield.slash.fill")
                        AdmStatChip(label: t("admin.home.bans", "Баны"), value: s.bannedUsers, color: .purple, icon: "person.fill.xmark")
                    }
                    .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
                }
            }

            Section(t("profile.moderation", "Модерация")) {
                AdmMenuRow(t("admin.home.reports", "Жалобы"), systemImage: "flag.fill", tint: .red,
                           subtitle: reportsSubtitle,
                           badge: model.stats?.pendingReports ?? 0) { AdminReportsView() }
                AdmMenuRow(t("admin.home.aiFlags", "AI-флаги"), systemImage: "shield.lefthalf.filled", tint: .orange,
                           subtitle: t("admin.home.aiFlagsSub", "Автоматические срабатывания фильтра")) { AdminFlagsView() }
                AdmMenuRow(t("admin.home.chatMonitor", "Монитор чатов"), systemImage: "message.fill", tint: .green,
                           subtitle: chatSubtitle,
                           badge: model.stats?.spamConvos ?? 0) { AdminChatMonitorView() }
                AdmMenuRow(t("admin.home.users", "Пользователи"), systemImage: "person.2.fill", tint: .indigo,
                           subtitle: usersSubtitle) {
                    AdminUsersView(meId: me?.id ?? -1)
                }
            }

            Section(t("admin.home.supportSection", "Поддержка и запросы")) {
                AdmMenuRow(t("profile.supportLabel", "Поддержка"), systemImage: "lifepreserver.fill", tint: .pink,
                           subtitle: t("admin.home.supportSub", "Обращения пользователей")) {
                    AdminSupportListView(meId: me?.id ?? -1)
                }
                AdmMenuRow(t("publicProfile.premiumTitle", "Premium"), systemImage: "rosette", tint: .yellow,
                           subtitle: t("admin.home.premiumSub", "Запросы на одобрение")) { AdminPremiumView() }
            }

            Section(t("admin.home.contentSection", "Контент")) {
                AdmMenuRow(t("admin.home.stickerPacks", "Стикерпаки"), systemImage: "face.smiling.inverse", tint: .teal,
                           subtitle: t("admin.home.stickerPacksSub", "Загрузка и управление")) { AdminStickersView() }
                AdmMenuRow(t("admin.home.animatedEmoji", "Анимированные эмодзи"), systemImage: "sparkles", tint: .mint,
                           subtitle: t("admin.home.animatedEmojiSub", "Эмодзи, загруженные модераторами")) { AdminEmojiView() }
                AdmMenuRow(t("admin.home.broadcast", "Рассылка"), systemImage: "paperplane.fill", tint: .cyan,
                           subtitle: t("admin.home.broadcastSub", "Push всем пользователям")) { AdminBroadcastView() }
            }

            Section(t("admin.home.platformSection", "Платформа")) {
                AdmMenuRow(t("admin.home.siteSettings", "Настройки сайта"), systemImage: "gearshape.fill", tint: .gray,
                           subtitle: t("admin.home.siteSettingsSub", "Баннер · регламент · версия")) { AdminSettingsView() }
                AdmMenuRow(t("admin.home.handbook", "Руководство"), systemImage: "book.fill", tint: .purple,
                           subtitle: t("admin.home.handbookSub", "Памятка модератора")) { AdminHandbookView() }
            }
        }
        .refreshable { await model.load() }
    }
}

/// Role banner at the top of the panel — mirrors the RN admin home's
/// "Администратор / Модератор + email" card. The shared `User` carries
/// no `is_superuser`, so the role label is staff-generic.
private struct AdmRoleBanner: View {
    let user: User?

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "shield.fill")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 48, height: 48)
                .background(
                    LinearGradient(colors: [.orange, .red], startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(t("admin.home.moderatorRole", "Модератор")).font(.body.weight(.bold))
                if let email = user?.email, !email.isEmpty {
                    Text(email).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 6)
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
            if let total { Text("\(t("admin.home.outOf", "из")) \(total)").font(.system(size: 9)).foregroundStyle(.tertiary) }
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
