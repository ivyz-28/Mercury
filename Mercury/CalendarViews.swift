import SwiftUI

// MARK: - Calendar

struct MonthCalendar: View {
    @Binding var month: Date
    @Binding var selectedDay: Date?
    let items: [Item]
    var cellHeight: CGFloat = 40
    var large = false

    @State private var picking = false
    private let cal = Calendar.current

    var body: some View {
        VStack(spacing: large ? 12 : 8) {
            HStack {
                Button { shift(-1) } label: { Label("Previous month", systemImage: "chevron.left").labelStyle(.iconOnly) }
                Spacer()
                Button { picking = true } label: {
                    HStack(spacing: 4) {
                        Text(month, format: .dateTime.month(.wide).year())
                        Image(systemName: "chevron.down").font(.caption.weight(.semibold))
                    }
                    .font(large ? .title2.weight(.semibold) : .headline)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Choose a month and year")
                .popover(isPresented: $picking) { MonthYearPicker(month: $month).padding() }
                Spacer()
                Button("Today") {
                    month = cal.dateInterval(of: .month, for: .now)!.start
                    selectedDay = nil
                }
                .disabled(cal.isDate(month, equalTo: .now, toGranularity: .month) && selectedDay == nil)
                Button { shift(1) } label: { Label("Next month", systemImage: "chevron.right").labelStyle(.iconOnly) }
            }
            .glassButton()
            .font(large ? .title3 : .body)

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 7), spacing: large ? 6 : 4) {
                ForEach(Array(weekdaySymbols.enumerated()), id: \.offset) { _, s in
                    Text(s).font(large ? .callout.weight(.medium) : smallFont).foregroundStyle(.secondary)
                }
                // Group items by day once, not once per cell (42 cells x every role was slow).
                let byDay = Dictionary(items.flatMap { i in Set(i.dates.map(cal.startOfDay)).map { ($0, [i]) } }, uniquingKeysWith: +)
                ForEach(Array(gridDays.enumerated()), id: \.offset) { _, day in
                    if let day { dayCell(day, dayItems: byDay[cal.startOfDay(for: day)] ?? []) } else { Color.clear.frame(height: cellHeight) }
                }
            }
        }
        // A day picked in another month would keep filtering the list to a day you can't see.
        .onChange(of: month) { selectedDay = nil }
    }

    private func dayCell(_ day: Date, dayItems: [Item]) -> some View {
        let kinds = ItemKind.allCases.filter { k in dayItems.contains { $0.kind == k } }
        let selected = selectedDay.map { cal.isDate($0, inSameDayAs: day) } ?? false
        let today = cal.isDateInToday(day)
        let dot: CGFloat = large ? 8 : 6
        return Button {
            selectedDay = selected ? nil : day
        } label: {
            VStack(spacing: large ? 6 : 3) {
                Text(day, format: .dateTime.day())
                    .font((large ? Font.title3 : .callout).weight(today ? .bold : .regular))
                    .foregroundStyle(today ? Color.accentColor : .primary)
                HStack(spacing: 2) {
                    ForEach(kinds.prefix(4)) { Circle().fill($0.color).frame(width: dot, height: dot) }
                }
                .frame(height: dot)
            }
            .frame(maxWidth: .infinity, minHeight: cellHeight)
            .background(RoundedRectangle(cornerRadius: large ? 12 : 8).fill(selected ? Color.accentColor.opacity(0.2) : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(today ? "Today, " : "")\(day.formatted(date: .complete, time: .omitted)), "
                            + (dayItems.count == 1 ? "1 item" : "\(dayItems.count) items"))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// Weekday initials starting on the locale's first weekday.
    private var weekdaySymbols: [String] {
        let s = cal.veryShortStandaloneWeekdaySymbols
        let first = cal.firstWeekday - 1
        return Array(s[first...] + s[..<first])
    }

    /// Always 6 weeks (42 cells) so the grid, and the legend below it, never jump between months.
    private var gridDays: [Date?] {
        let lead = (cal.component(.weekday, from: month) - cal.firstWeekday + 7) % 7
        let count = cal.range(of: .day, in: .month, for: month)!.count
        let days: [Date?] = (0..<count).map { cal.date(byAdding: .day, value: $0, to: month) }
        let cells = Array(repeating: nil, count: lead) + days
        return cells + Array(repeating: nil, count: 42 - cells.count)
    }

    private func shift(_ months: Int) {
        month = cal.date(byAdding: .month, value: months, to: month)!
    }
}

/// Month and year pickers shown when you tap the calendar's title.
struct MonthYearPicker: View {
    @Binding var month: Date
    private let cal = Calendar.current

    var body: some View {
        let parts = cal.dateComponents([.year, .month], from: month)
        let thisYear = cal.component(.year, from: .now)
        HStack {
            Picker("Month", selection: Binding(get: { parts.month! }, set: { set(month: $0, year: parts.year!) })) {
                ForEach(1...12, id: \.self) { Text(cal.monthSymbols[$0 - 1]).tag($0) }
            }
            Picker("Year", selection: Binding(get: { parts.year! }, set: { set(month: parts.month!, year: $0) })) {
                // Keep the shown year selectable even if it's outside the usual range.
                ForEach(Array(Set((thisYear - 5)...(thisYear + 10)).union([parts.year!])).sorted(), id: \.self) {
                    Text(String($0)).tag($0)
                }
            }
        }
        .frame(minWidth: 300)
    }

    private func set(month m: Int, year y: Int) {
        month = cal.date(from: DateComponents(year: y, month: m, day: 1))!
    }
}

/// Colour key that doubles as a filter: click a type to show only it, click it again to show everything.
struct Legend: View {
    @Binding var filter: ItemKind?
    var kinds = ItemKind.allCases
    var names: [ItemKind: String] = [:]   // label overrides, e.g. Moodle's slot shown as "Coursework"

    var body: some View {
        // Wraps to as many columns as fit, so a narrow window gets short rows, not one tall column.
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), alignment: .leading)], alignment: .leading, spacing: 4) {
            ForEach(kinds) { k in
                let on = filter == k
                Button {
                    filter = on ? nil : k   // not animated: animating a list of hundreds of rows made clicks lag
                } label: {
                    Label { Text(names[k] ?? k.rawValue) } icon: { Circle().fill(k.color).frame(width: 8, height: 8) }
                        .fontWeight(on ? .semibold : .regular)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background { if on { pill(k) } }
                        .contentShape(Capsule())
                        // Dim the others while one type is chosen.
                        .opacity(filter == nil || on ? 1 : 0.45)
                }
                .buttonStyle(.plain)
                .help(on ? "Show everything" : "Show only \(names[k] ?? k.rawValue)")
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .font(smallFont)
        .animation(motion(.smooth(duration: 0.2)), value: filter)   // the highlight still glides; the list below doesn't animate
    }

    @ViewBuilder private func pill(_ k: ItemKind) -> some View {
        if #available(macOS 26, iOS 26, *) {
            Capsule().fill(.clear).glassEffect(.regular.tint(k.color.opacity(0.35)).interactive(), in: .capsule)
        } else {
            Capsule().fill(k.color.opacity(0.2))
        }
    }
}

/// At-a-glance counts under the calendar in wide windows.
struct SummaryCards: View {
    let items: [Item]
    let store: RoleStore
    var starredCount = 0   // same numbers as the Starred and Applied tabs (search and filter applied)
    var appliedCount = 0
    var large = false

    var body: some View {
        let week = Date.now.addingTimeInterval(7 * 86400)
        let dueSoon = items.filter { i in
            i.kind.isCoursework && (i.date ?? .distantFuture) < week && !(i.deadline.map { store.submitted.contains($0.id) } ?? false)
        }.count
        let closingSoon = items.filter { !$0.kind.isCoursework && ($0.date ?? .distantFuture) < week }.count
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
            // Darker in light mode, so the numbers are readable on the pale card.
            card("\(dueSoon)", "Coursework due this week", ItemKind.moodle.color)
            card("\(closingSoon)", "Roles closing this week", weekColor)
            card("\(starredCount)", "Starred", Color(light: 0xA16207, dark: 0xFFD60A))
            card("\(appliedCount)", "Applied", Color(light: 0x15803D, dark: 0x30D158))
        }
    }

    private func card(_ value: String, _ label: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(large ? .title.weight(.bold) : .title2.weight(.bold)).foregroundStyle(color)
            Text(label).font(smallFont).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(large ? 14 : 10)
        .background(RoundedRectangle(cornerRadius: 12).fill(.quaternary.opacity(0.5)))
        .accessibilityElement(children: .combine)   // "3, Starred" as one stop
    }
}
