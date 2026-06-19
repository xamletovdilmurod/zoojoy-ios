import SwiftUI

/// Telegram-style "jump to date" calendar. A month grid where days that
/// carry messages are bold + tappable (a coral disc); empty / out-of-range
/// days are dimmed and disabled. Picking a day asks the conversation to
/// jump to the first message on (or after) that date.
@MainActor
final class ChatCalendarViewModel: ObservableObject {
    /// First day of the displayed month.
    @Published var month: Date
    @Published private(set) var daysWithMessages: Set<String> = []
    @Published private(set) var firstDate: Date?
    @Published private(set) var lastDate: Date?
    @Published private(set) var loading = false

    let conversationId: Int
    /// Day/month identity must match the SERVER's grouping (it groups by
    /// Asia/Tashkent under USE_TZ), so the dotted days and the tapped jump
    /// date agree regardless of the device's timezone.
    static let serverZone = TimeZone(identifier: "Asia/Tashkent") ?? .current
    let cal: Calendar

    private static func fixedFmt(_ format: String) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = serverZone
        f.dateFormat = format
        return f
    }
    private static let monthFmt = fixedFmt("yyyy-MM")
    private static let dayFmt = fixedFmt("yyyy-MM-dd")

    init(conversationId: Int) {
        self.conversationId = conversationId
        var c = Calendar.current
        c.timeZone = Self.serverZone
        self.cal = c
        let now = Date()
        let comps = c.dateComponents([.year, .month], from: now)
        self.month = c.date(from: comps) ?? now
    }

    func monthString(_ d: Date) -> String { Self.monthFmt.string(from: d) }
    func dayString(_ d: Date) -> String { Self.dayFmt.string(from: d) }

    func load() async {
        loading = true
        defer { loading = false }
        // Clear month-scoped state up front so a failed/slow fetch can't leave
        // the previous month's dots showing for the newly-paged month.
        daysWithMessages = []
        guard let activity = try? await ChatAPI.getCalendar(conversationId, month: monthString(month)) else { return }
        daysWithMessages = Set(activity.days)
        firstDate = activity.firstDate.flatMap { Self.dayFmt.date(from: $0) }
        lastDate = activity.lastDate.flatMap { Self.dayFmt.date(from: $0) }
    }

    func step(_ delta: Int) {
        if let m = cal.date(byAdding: .month, value: delta, to: month) { month = m }
    }

    /// The displayed month, normalised to its first day.
    private func monthStart(_ d: Date) -> Date {
        cal.date(from: cal.dateComponents([.year, .month], from: d)) ?? d
    }

    var canGoPrev: Bool {
        guard let first = firstDate else { return true }
        return monthStart(month) > monthStart(first)
    }

    var canGoNext: Bool {
        // Bound forward paging by the last message (never past today either,
        // since last_date <= today), mirroring the firstDate prev-bound.
        guard let last = lastDate else { return monthStart(month) < monthStart(Date()) }
        return monthStart(month) < monthStart(last)
    }
}

struct ChatCalendarView: View {
    @StateObject private var model: ChatCalendarViewModel
    @Environment(\.dismiss) private var dismiss
    private let onPick: (String) -> Void

    init(conversationId: Int, onPick: @escaping (String) -> Void) {
        _model = StateObject(wrappedValue: ChatCalendarViewModel(conversationId: conversationId))
        self.onPick = onPick
    }

    private var cal: Calendar { model.cal }

    private static let titleFmt: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "LLLL yyyy"
        f.timeZone = ChatCalendarViewModel.serverZone
        return f
    }()

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 0), count: 7)

    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                header
                weekdayRow
                grid
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.top, 8)
            .navigationTitle(t("calendar.title", "Календарь"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(t("common.close", "Закрыть")) { dismiss() }
                }
            }
            .task { await model.load() }
            .onChange(of: model.month) { _, _ in Task { await model.load() } }
        }
        .presentationDetents([.medium, .large])
    }

    private var header: some View {
        HStack {
            Button { model.step(-1) } label: {
                Image(systemName: "chevron.left").font(.headline)
            }
            .disabled(!model.canGoPrev)
            .opacity(model.canGoPrev ? 1 : 0.3)
            Spacer()
            Text(Self.titleFmt.string(from: model.month).capitalized)
                .font(.headline)
            Spacer()
            Button { model.step(1) } label: {
                Image(systemName: "chevron.right").font(.headline)
            }
            .disabled(!model.canGoNext)
            .opacity(model.canGoNext ? 1 : 0.3)
        }
        .padding(.horizontal, 8)
    }

    private var weekdayRow: some View {
        HStack(spacing: 0) {
            ForEach(Array(orderedWeekdaySymbols.enumerated()), id: \.offset) { _, sym in
                Text(sym.uppercased())
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
            }
        }
    }

    private var grid: some View {
        LazyVGrid(columns: columns, spacing: 6) {
            ForEach(Array(monthGrid().enumerated()), id: \.offset) { _, day in
                if let day { dayCell(day) } else { Color.clear.frame(height: 40) }
            }
        }
    }

    private func dayCell(_ date: Date) -> some View {
        let key = model.dayString(date)
        let has = model.daysWithMessages.contains(key)
        let inRange = isInRange(date)
        let tappable = has && inRange
        return Button {
            onPick(key)
            dismiss()
        } label: {
            Text("\(cal.component(.day, from: date))")
                .font(.system(size: 17, weight: tappable ? .bold : .regular))
                .foregroundStyle(foreground(tappable: tappable, inRange: inRange))
                .frame(width: 40, height: 40)
                .background {
                    if tappable {
                        Circle().fill(Color.pink)
                    } else if isToday(date) {
                        Circle().stroke(Color.pink.opacity(0.6), lineWidth: 1)
                    }
                }
        }
        .buttonStyle(.plain)
        .disabled(!tappable)
    }

    private func foreground(tappable: Bool, inRange: Bool) -> Color {
        if tappable { return .white }
        if inRange { return .primary }
        return .secondary.opacity(0.35)
    }

    // MARK: - Date math

    private var orderedWeekdaySymbols: [String] {
        let symbols = cal.shortWeekdaySymbols          // index 0 = Sunday
        let start = cal.firstWeekday - 1               // 0-based offset
        return (0..<7).map { symbols[($0 + start) % 7] }
    }

    private func monthGrid() -> [Date?] {
        let firstOfMonth = cal.date(from: cal.dateComponents([.year, .month], from: model.month)) ?? model.month
        guard let range = cal.range(of: .day, in: .month, for: firstOfMonth) else { return [] }
        let weekdayOfFirst = cal.component(.weekday, from: firstOfMonth)   // 1=Sun..7=Sat
        let lead = (weekdayOfFirst - cal.firstWeekday + 7) % 7
        var cells: [Date?] = Array(repeating: nil, count: lead)
        for day in range {
            if let d = cal.date(byAdding: .day, value: day - 1, to: firstOfMonth) {
                cells.append(d)
            }
        }
        return cells
    }

    private func isToday(_ date: Date) -> Bool { cal.isDateInToday(date) }

    private func isInRange(_ date: Date) -> Bool {
        if date > Date() && !cal.isDateInToday(date) { return false }
        if let first = model.firstDate, cal.startOfDay(for: date) < cal.startOfDay(for: first) { return false }
        if let last = model.lastDate, cal.startOfDay(for: date) > cal.startOfDay(for: last) { return false }
        return true
    }
}
