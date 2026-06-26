import SwiftUI

// Shared palette + components for the Работа (Work) staff mini-app. Matches the
// Telegram-night glass kit (Color.zj* tokens, .glassCard/.glassRow) with a
// coral accent.

enum WorkPalette {
    static let coral  = Color(red: 1.0, green: 0x6B / 255, blue: 0x6B / 255)   // #FF6B6B
    static let violet = Color(red: 0x7C / 255, green: 0x5C / 255, blue: 0xFC / 255)
    static let gold   = Color(red: 1.0, green: 0xD6 / 255, blue: 0.0)

    static func status(_ s: WorkStatus) -> Color {
        switch s {
        case .backlog:    return Color(white: 0.55)
        case .todo:       return Color(red: 0.30, green: 0.66, blue: 0.92)
        case .inProgress: return Color(red: 1.00, green: 0.62, blue: 0.20)
        case .inReview:   return violet
        case .done:       return Color(red: 0.27, green: 0.78, blue: 0.45)
        case .cancelled:  return Color(white: 0.45)
        }
    }
    static func priority(_ p: WorkPriority) -> Color {
        switch p {
        case .low:    return Color(white: 0.55)
        case .medium: return Color(red: 0.30, green: 0.66, blue: 0.92)
        case .high:   return Color(red: 1.00, green: 0.62, blue: 0.20)
        case .urgent: return coral
        }
    }
}

extension Color {
    /// Build a Color from a "#RRGGBB" string — segment colours arrive as hex
    /// strings from the insights API.
    init(workHex: String) {
        let s = workHex.trimmingCharacters(in: CharacterSet(charactersIn: " #"))
        let v = UInt32(s, radix: 16) ?? 0x8E8E93
        self = Color(hex: v)
    }
}

/// Relative due/age label ("через 2 дн", "5 мин назад"), localized to the
/// device language by RelativeDateTimeFormatter.
func workRelativeDate(_ date: Date) -> String {
    let f = RelativeDateTimeFormatter()
    f.unitsStyle = .abbreviated
    return f.localizedString(for: date, relativeTo: Date())
}

/// The Работа mini-app's own icon — an app-style coral rounded-square badge
/// with a checklist glyph. Used in the launcher row and the mini-app header so
/// it reads as a distinct app, not a menu item.
struct WorkAppIcon: View {
    var size: CGFloat = 28
    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
            .fill(LinearGradient(colors: [WorkPalette.coral, Color(red: 1.0, green: 0.55, blue: 0.38)],
                                 startPoint: .topLeading, endPoint: .bottomTrailing))
            .frame(width: size, height: size)
            .overlay(
                Image(systemName: "checklist")
                    .font(.system(size: size * 0.5, weight: .bold))
                    .foregroundStyle(.white)
            )
            .shadow(color: WorkPalette.coral.opacity(0.4), radius: size * 0.12, y: 1)
    }
}

struct WorkAvatar: View {
    let user: WorkUser?
    var size: CGFloat = 32
    /// Show a live green online dot (bottom-right) when the user is online.
    var presence: Bool = false

    var body: some View {
        let initial = (user?.name.first.map { String($0) } ?? "?").uppercased()
        ZStack {
            Circle().fill(WorkPalette.coral.opacity(0.9))
            Text(initial)
                .font(.system(size: size * 0.42, weight: .bold))
                .foregroundStyle(.white)
            if let url = user?.avatarUrl.flatMap({ URL(string: $0) }) {
                AsyncImage(url: url) { img in
                    img.resizable().scaledToFill()
                } placeholder: { Color.clear }
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(alignment: .bottomTrailing) {
            if presence, user?.isOnline == true {
                Circle().fill(Color(red: 0.27, green: 0.82, blue: 0.45))
                    .frame(width: size * 0.3, height: size * 0.3)
                    .overlay(Circle().stroke(Color.zjElevated, lineWidth: size * 0.06))
            }
        }
    }
}

/// Overlapping assignee avatars (Telegram-style face pile), capped with a +N.
struct WorkAvatarStack: View {
    let users: [WorkUser]
    var size: CGFloat = 24
    var max: Int = 3

    var body: some View {
        let shown = Array(users.prefix(max))
        HStack(spacing: -size * 0.34) {
            ForEach(shown) { u in
                WorkAvatar(user: u, size: size)
                    .overlay(Circle().stroke(Color.zjElevated, lineWidth: 1.5))
            }
            if users.count > max {
                Text("+\(users.count - max)")
                    .font(.system(size: size * 0.4, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: size, height: size)
                    .background(Color(white: 0.4), in: Circle())
                    .overlay(Circle().stroke(Color.zjElevated, lineWidth: 1.5))
            }
        }
    }
}

struct WorkStatusPill: View {
    let status: WorkStatus
    var body: some View {
        let c = WorkPalette.status(status)
        Text(status.title)
            .font(.caption2.weight(.bold))
            .foregroundStyle(c)
            .padding(.horizontal, 9).padding(.vertical, 3)
            .background(c.opacity(0.16), in: Capsule())
    }
}

struct WorkPriorityChip: View {
    let priority: WorkPriority
    var body: some View {
        let c = WorkPalette.priority(priority)
        HStack(spacing: 4) {
            Circle().fill(c).frame(width: 7, height: 7)
            Text(priority.title).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
        }
    }
}

/// "2026-06-26" → "26.06" for compact chart axis labels.
func workShortDay(_ iso: String?) -> String {
    guard let iso, iso.count >= 10 else { return "" }
    let p = iso.prefix(10).split(separator: "-")
    return p.count == 3 ? "\(p[2]).\(p[1])" : ""
}

/// Animated vertical bar chart used by the insights + user-detail activity
/// graphs. Bars grow from the baseline when `animate` flips true.
struct WorkBarChart: View {
    let series: [WorkDaily]
    var animate: Bool
    var height: CGFloat = 84
    var body: some View {
        HStack(alignment: .bottom, spacing: 4) {
            ForEach(series) { s in
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(LinearGradient(colors: [WorkPalette.coral, WorkPalette.violet],
                                         startPoint: .top, endPoint: .bottom))
                    .frame(height: max(3, CGFloat(s.bar) / 100 * height) * (animate ? 1 : 0.0001))
                    .frame(maxWidth: .infinity, alignment: .bottom)
            }
        }
        .frame(height: height, alignment: .bottom)
        .animation(.spring(response: 0.6, dampingFraction: 0.82), value: animate)
    }
}

/// One person in an insights cohort list — avatar (tinted by segment) with
/// presence dot, name + segment chip, the AI reason, usage metrics, score.
struct WorkInsightPersonRow: View {
    let person: WorkInsightPerson
    var body: some View {
        let c = Color(workHex: person.segColor)
        HStack(spacing: 12) {
            ZStack {
                Circle().fill(LinearGradient(colors: [c, c.opacity(0.4)],
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                Text(person.name.first.map { String($0).uppercased() } ?? "?")
                    .font(.system(size: 17, weight: .bold)).foregroundStyle(.white)
            }
            .frame(width: 42, height: 42)
            .overlay(alignment: .bottomTrailing) {
                if person.online == true {
                    Circle().fill(Color(red: 0.27, green: 0.82, blue: 0.45))
                        .frame(width: 12, height: 12)
                        .overlay(Circle().stroke(Color.zjBackground, lineWidth: 2))
                }
            }
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(person.name).font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary).lineLimit(1)
                    Text("\(person.segEmoji) \(person.segLabel)")
                        .font(.system(size: 10, weight: .bold)).foregroundStyle(c)
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .background(c.opacity(0.16), in: Capsule())
                }
                Text(person.reason).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                Text("\(person.sessions) сессий · \(person.reqs) действий · " +
                     (person.daysSince == 0 ? "сегодня" : "\(person.daysSince) дн назад"))
                    .font(.system(size: 11)).foregroundStyle(.tertiary)
            }
            Spacer(minLength: 4)
            VStack(spacing: 0) {
                Text("\(person.score)").font(.system(size: 18, weight: .black)).foregroundStyle(c)
                Text(t("work.score", "балл")).font(.system(size: 9)).foregroundStyle(.tertiary)
            }
        }
        .padding(12)
        .glassCard(cornerRadius: 16)
        .contentShape(Rectangle())
    }
}

struct WorkInsightsError: View {
    let message: String
    let retry: () -> Void
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "chart.bar.xaxis").font(.largeTitle).foregroundStyle(.secondary)
            Text(message).font(.subheadline).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button(t("common.retry", "Повторить"), action: retry)
                .buttonStyle(.borderedProminent).tint(WorkPalette.coral)
        }
        .padding(40)
    }
}

struct WorkSectionHeader: View {
    let title: String
    var action: (() -> Void)? = nil
    var actionLabel: String? = nil
    var body: some View {
        HStack {
            Text(title.uppercased())
                .font(.caption.weight(.heavy))
                .foregroundStyle(.secondary)
                .tracking(0.5)
            Spacer()
            if let action, let actionLabel {
                Button(actionLabel, action: action)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(WorkPalette.coral)
            }
        }
    }
}

struct WorkStatTile: View {
    let value: String
    let label: String
    var tint: Color = WorkPalette.coral
    var icon: String? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let icon {
                Image(systemName: icon).font(.system(size: 15, weight: .semibold)).foregroundStyle(tint)
            }
            Text(value).font(.system(size: 26, weight: .black)).foregroundStyle(.primary)
            Text(label).font(.caption2.weight(.semibold)).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .glassCard(cornerRadius: 16)
    }
}

/// One task as a glass card — used on the hub, board, and search results.
struct WorkTaskRow: View {
    let task: WorkTask
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                Circle().fill(WorkPalette.priority(task.priorityKind))
                    .frame(width: 8, height: 8).padding(.top, 5)
                Text(task.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                Spacer(minLength: 4)
                if task.isEscalated == true || task.isOverdue == true {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption2).foregroundStyle(WorkPalette.coral)
                }
            }
            HStack(spacing: 10) {
                WorkStatusPill(status: task.statusKind)
                if let due = task.dueAt {
                    Label(workRelativeDate(due), systemImage: "clock")
                        .font(.caption2)
                        .foregroundStyle(task.isOverdue == true ? WorkPalette.coral : .secondary)
                }
                Spacer()
                if let n = task.commentCount, n > 0 {
                    Label("\(n)", systemImage: "bubble.left")
                        .font(.caption2).foregroundStyle(.secondary)
                }
                if let a = task.assignees, !a.isEmpty {
                    WorkAvatarStack(users: a, size: 22)
                }
            }
        }
        .padding(14)
        .glassCard(cornerRadius: 16)
        .contentShape(Rectangle())
        .contextMenu {
            Button {
                WorkMyDayStore.shared.toggle(task.id)
            } label: {
                Label(WorkMyDayStore.shared.contains(task.id) ? t("work.removeFromDay", "Убрать из дня")
                                                              : t("work.addToDay", "В мой день"),
                      systemImage: "sun.max")
            }
            Button {
                WorkPinStore.shared.toggle(task.id)
            } label: {
                Label(WorkPinStore.shared.isPinned(task.id) ? t("work.unpin", "Открепить")
                                                            : t("work.pin", "Закрепить"),
                      systemImage: "pin")
            }
        }
    }
}
