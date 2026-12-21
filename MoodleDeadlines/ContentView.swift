import SwiftUI
import WidgetKit

/// One row in the app: a Moodle or Canvas deadline or an internship / spring week, coloured by kind.
struct Item: Identifiable {
    let id: String
    let kind: ItemKind
    let title: String
    let detail: String?
    let date: Date?          // deadline / closing date; nil = rolling
    let dateOnly: Bool       // openings have a day but no time
    let note: String?        // e.g. "Posted 18 Dec" or "Applied 19 Dec"
    var location: String? = nil
    var prepLinks: [OALinks.PrepLink] = []  // company's interview-prep pages, in priority order
    var opening: Opening?    // set for roles from the feed (they can be starred, hidden, applied)
    var appliedID: String?   // set for Applied-tab rows (the role may have left the feed)
    var deadline: Deadline?  // set for coursework rows (link + submitted tick)
}

/// Which list the app shows.
enum Tab: String, CaseIterable, Identifiable {
    case open = "Open", starred = "Starred", applied = "Applied", hidden = "Hidden"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .open: "tray.full"
        case .starred: "star"
        case .applied: "checkmark.circle"
        case .hidden: "eye.slash"
        }
    }
}

/// Smallest text used in the app (Apple HIG: 11 pt or larger).
private let smallFont = Font.system(size: 11, weight: .medium)

struct ContentView: View {
    @AppStorage("moodleURL") private var moodleURL = ""   // all course calendar links, one per line (key kept from v1)
    @AppStorage("feedURL") private var feedURL = ""
    @AppStorage(Interests.key, store: SharedStore.defaults) private var interestsRaw = Interests.defaultRaw
    @State private var search = ""

    @State private var store = RoleStore()
    @State private var deadlines: [Deadline] = []
    @State private var openings: [Opening] = []
    @State private var problems: [String] = []
    @State private var loading = false
    @State private var month = Calendar.current.dateInterval(of: .month, for: .now)!.start
    @State private var selectedDay: Date?
    @State private var filter: ItemKind?
    @State private var tab = Tab.open
    @State private var showSettings = false
    @State private var oaCompanies = OALinks.cached
    @State private var width: CGFloat = 1000
    @AppStorage("appearance") private var appearance = "system"
    #if DEBUG
    @State private var useTestData = false
    @State private var showGallery = false
    #endif

    var body: some View {
        NavigationStack {
            Group {
                if width > 700 {
                    wide(width: width)
                } else {
                    // Narrow: one scrolling list with the calendar on top, so the list is always reachable.
                    list(top: VStack(alignment: .leading, spacing: 12) {
                        calendar(cellHeight: 40, large: false)
                        Legend(filter: $filter, kinds: legendKinds, names: legendNames)
                        tabPicker
                    }.padding(.bottom, 8))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onGeometryChange(for: CGFloat.self) { $0.size.width.rounded() } action: { width = $0 }
            .navigationTitle("Mercury")
            .searchable(text: $search, prompt: "Search roles and coursework")
            .toolbar {
                ToolbarItem { FilterMenu(filter: $filter, kinds: legendKinds, names: legendNames) }
                ToolbarItem {
                    Button { Task { await reload() } } label: { Label("Refresh", systemImage: "arrow.clockwise") }
                        .disabled(loading)
                }
                ToolbarItem {
                    Button { showSettings = true } label: { Label("Settings", systemImage: "gearshape") }
                }
                #if DEBUG
                ToolbarItem {
                    Menu {
                        Button("Widget test gallery…") { showGallery = true }
                        Toggle("Use test data", isOn: $useTestData)
                    } label: { Label("Debug", systemImage: "ladybug") }
                }
                #endif
            }
            .sheet(isPresented: $showSettings) { SettingsView(moodleURL: $moodleURL, feedURL: $feedURL, interestsRaw: $interestsRaw) }
            .onChange(of: interestsRaw) { WidgetCenter.shared.reloadAllTimelines() }   // widgets follow the role types too
            #if DEBUG
            .sheet(isPresented: $showGallery) { WidgetGallery() }
            .task(id: "\(moodleURL)\n\(feedURL)\n\(useTestData)") { await reloadSoon() }
            #else
            .task(id: "\(moodleURL)\n\(feedURL)") { await reloadSoon() }
            #endif
            // A filter on a type the colour key no longer shows would leave an empty list with nothing to click.
            .onChange(of: legendKinds) { _, kinds in if let f = filter, !kinds.contains(f) { filter = nil } }
        }
        .environment(store)
        #if os(macOS)
        // App-wide (covers sheets too, and "Match system" reliably switches back).
        .onChange(of: appearance, initial: true) { old, value in
            guard old != value else { Self.applyAppearance(value); return }
            // Let the picker's pill finish sliding (0.4 s), then cross-fade every window into the new look.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                guard value == appearance else { return }   // a newer choice replaced this one
                for window in NSApp.windows {
                    guard let layer = window.contentView?.superview?.layer ?? window.contentView?.layer else { continue }
                    let fade = CATransition()
                    fade.type = .fade
                    fade.duration = 0.45
                    fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                    layer.add(fade, forKey: "appearance")
                }
                Self.applyAppearance(value)
            }
        }
        #endif
    }

    #if os(macOS)
    private static func applyAppearance(_ value: String) {
        NSApp.appearance = switch value {
        case "light": NSAppearance(named: .aqua)
        case "dark": NSAppearance(named: .darkAqua)
        default: nil   // follow the system
        }
    }
    #endif

    /// Wide and full screen: the calendar column grows with the window (up to 560 pt) so it fills the space.
    private func wide(width: CGFloat) -> some View {
        let column = min(max(320, width * 0.36), 560)
        let roomy = width > 1200
        return HStack(alignment: .top, spacing: roomy ? 32 : 24) {
            ScrollView {
                VStack(alignment: .leading, spacing: roomy ? 22 : 14) {
                    calendar(cellHeight: max(40, column / 7 * 0.82), large: column > 420)
                    Legend(filter: $filter, kinds: legendKinds, names: legendNames)
                    SummaryCards(items: openItems, store: store, starredCount: count(.starred), large: roomy)
                }
            }
            .frame(width: column)
            VStack(alignment: .leading, spacing: 12) {
                tabPicker
                list(top: EmptyView())
            }
        }
        .padding(roomy ? 28 : 16)
        .frame(maxWidth: 1600)
        .frame(maxWidth: .infinity)
    }

    private func calendar(cellHeight: CGFloat, large: Bool) -> some View {
        MonthCalendar(month: $month, selectedDay: $selectedDay, items: visible, cellHeight: cellHeight, large: large)
    }

    private var tabPicker: some View {
        GlassTabBar(options: Tab.allCases.map { .init(value: $0, title: "\($0.rawValue) (\(count($0)))", icon: $0.icon) },
                    selection: $tab)
    }

    private func list<Top: View>(top: Top) -> some View {
        ItemList(items: visible, tab: tab, selectedDay: $selectedDay, problems: problems, filter: filter,
                 filterName: filter.map { legendNames[$0] ?? $0.rawValue }, search: search,
                 noInterests: Interests.decode(interestsRaw).isEmpty, top: top)
    }

    // MARK: Items per tab

    private var allItems: [Item] {
        deadlines.map {
            Item(id: "m-\($0.id)", kind: $0.site.kind, title: $0.displayTitle, detail: $0.course, date: $0.date,
                 dateOnly: $0.allDay, note: nil, deadline: $0)
        } + shownOpenings.map(item)
    }

    /// Roles of the types chosen in Settings (Applied still lists everything, so no application is lost).
    private var shownOpenings: [Opening] {
        let interests = Interests.decode(interestsRaw)
        return openings.filter { interests.contains($0.kind) }
    }

    private func item(_ o: Opening) -> Item {
        Item(id: "o-\(o.id)", kind: o.kind, title: o.displayFirm,
             detail: o.role.trimmingCharacters(in: .whitespaces).isEmpty ? nil : o.role, date: o.closes, dateOnly: true,
             note: o.posted.map { "Posted " + dateText($0) } ?? "Rolling",
             location: o.location, prepLinks: OALinks.links(firm: o.firm, kind: o.kind, companies: oaCompanies), opening: o)
    }

    /// Open tab: coursework plus roles you haven't hidden or applied for.
    private var openItems: [Item] {
        allItems.filter { i in i.opening.map { !store.hidden.contains($0.id) && store.applied[$0.id] == nil } ?? true }
    }

    private func items(for t: Tab) -> [Item] {
        switch t {
        case .open:
            return openItems
        case .starred:
            return shownOpenings.filter { store.starred.contains($0.id) && !store.hidden.contains($0.id) }.map(item)
        case .hidden:
            return shownOpenings.filter { store.hidden.contains($0.id) }.map(item)
        case .applied:
            // From the saved snapshots, newest first, so roles stay listed after they leave the feed.
            return store.applied.values.sorted { $0.appliedOn > $1.appliedOn }.map { a in
                var i = Item(id: "a-\(a.id)", kind: ItemKind(rawValue: a.kind) ?? .other, title: a.firm, detail: a.role,
                             date: nil, dateOnly: true,
                             note: "Applied " + a.appliedOn.formatted(.dateTime.day().month(.abbreviated).year()),
                             location: a.location,
                             prepLinks: OALinks.links(firm: a.firm, kind: ItemKind(rawValue: a.kind) ?? .other, companies: oaCompanies))
                i.appliedID = a.id
                i.opening = openings.first { $0.id == a.id }
                return i
            }
        }
    }

    private func count(_ t: Tab) -> Int { items(for: t).filter { matches($0.kind) && matchesSearch($0) }.count }

    /// Every word typed must appear somewhere in the row (name, role, course, place, type or note).
    private func matchesSearch(_ i: Item) -> Bool {
        let words = search.split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return true }
        let text = [i.title, i.detail, i.location, i.kind.rawValue, i.note, i.opening?.type,
                    i.kind.isCoursework ? "Coursework" : nil].compactMap { $0 }.joined(separator: " ")
        // Match the start of words, so "ai" finds AI roles but not "trainee", and "lon" finds London.
        let fold = { (s: Substring) in s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
        let tokens = text.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(fold)
        return words.allSatisfy { w in let q = fold(w); return tokens.contains { $0.hasPrefix(q) } }
    }

    /// The "Coursework" slot (shown before any calendar loads) covers Moodle and Canvas alike.
    private func matches(_ kind: ItemKind) -> Bool {
        guard let filter else { return true }
        return filter == .moodle && legendNames[.moodle] != nil ? kind.isCoursework : kind == filter
    }

    /// Coursework shows in the colour key as "Coursework" until a calendar has loaded, then as Moodle and/or Canvas,
    /// whichever your links come from.
    private var legendKinds: [ItemKind] {
        let sites = Set(deadlines.map(\.site.kind))
        let coursework = [ItemKind.moodle, .canvas].filter { sites.isEmpty ? $0 == .moodle : sites.contains($0) }
        return coursework + ItemKind.roleKinds.filter(Interests.decode(interestsRaw).contains)
    }
    private var legendNames: [ItemKind: String] { deadlines.isEmpty ? [.moodle: "Coursework"] : [:] }

    private var visible: [Item] { items(for: tab).filter { matches($0.kind) && matchesSearch($0) } }

    // MARK: Loading

    /// While Settings is open, wait for typing to pause before reloading, so half-typed links don't flash errors.
    private func reloadSoon() async {
        if showSettings {
            guard (try? await Task.sleep(for: .seconds(1))) != nil else { return }   // cancelled: another key was pressed
        }
        await reload()
    }

    private func reload() async {
        loading = true
        defer { loading = false }
        await OALinks.refreshIfStale()
        oaCompanies = OALinks.cached
        let d: (events: [Deadline], message: String?)
        let o: (openings: [Opening], message: String?)
        var moodleMissing = calendarLinks(moodleURL).isEmpty, feedMissing = feedURL.isEmpty
        #if DEBUG
        if useTestData {
            (d, o) = (TestFixtures.appDeadlines, TestFixtures.appOpenings)
            oaCompanies = TestFixtures.prepCompanies
            (moodleMissing, feedMissing) = (false, false)
        } else {
            async let dl = loadDeadlines(urlString: moodleURL, deadlinesOnly: true)
            async let ol = loadOpenings(urlString: feedURL, keyword: nil)
            (d, o) = await (dl, ol)
        }
        #else
        async let dl = loadDeadlines(urlString: moodleURL, deadlinesOnly: true)
        async let ol = loadOpenings(urlString: feedURL, keyword: nil)
        (d, o) = await (dl, ol)
        #endif
        deadlines = d.events
        openings = o.openings
        problems = [
            moodleMissing ? "Add your Moodle or Canvas calendar link in Settings." : d.message,
            feedMissing ? "Add your openings feed URL in Settings." : o.message.map { "Openings: \($0)" },
        ].compactMap { $0 }
    }
}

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
                .disabled(cal.isDate(month, equalTo: .now, toGranularity: .month))
                Button { shift(1) } label: { Label("Next month", systemImage: "chevron.right").labelStyle(.iconOnly) }
            }
            .glassButton()
            .font(large ? .title3 : .body)

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 7), spacing: large ? 6 : 4) {
                ForEach(Array(weekdaySymbols.enumerated()), id: \.offset) { _, s in
                    Text(s).font(large ? .callout.weight(.medium) : smallFont).foregroundStyle(.secondary)
                }
                // Group items by day once, not once per cell (42 cells x every role was slow).
                let byDay = Dictionary(grouping: items.filter { $0.date != nil }) { cal.startOfDay(for: $0.date!) }
                ForEach(Array(gridDays.enumerated()), id: \.offset) { _, day in
                    if let day { dayCell(day, dayItems: byDay[cal.startOfDay(for: day)] ?? []) } else { Color.clear.frame(height: cellHeight) }
                }
            }
        }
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
        .accessibilityLabel("\(day.formatted(date: .complete, time: .omitted)), \(dayItems.count) items")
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
                    Label { Text(names[k] ?? k.rawValue) } icon: { Circle().fill(color(k)).frame(width: 8, height: 8) }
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
        .animation(.smooth(duration: 0.2), value: filter)   // the highlight still glides; the list below doesn't animate
    }

    /// The renamed "Coursework" slot is indigo (like the Coursework card), not Moodle red.
    private func color(_ k: ItemKind) -> Color { names[k] == nil ? k.color : .indigo }

    @ViewBuilder private func pill(_ k: ItemKind) -> some View {
        if #available(macOS 26, iOS 26, *) {
            Capsule().fill(.clear).glassEffect(.regular.tint(color(k).opacity(0.35)).interactive(), in: .capsule)
        } else {
            Capsule().fill(color(k).opacity(0.2))
        }
    }
}

/// At-a-glance counts under the calendar in wide windows.
struct SummaryCards: View {
    let items: [Item]
    let store: RoleStore
    var starredCount = 0   // same number as the Starred tab (hidden roles and switched-off types left out)
    var large = false

    var body: some View {
        let week = Date.now.addingTimeInterval(7 * 86400)
        let dueSoon = items.filter { i in
            i.kind.isCoursework && (i.date ?? .distantFuture) < week && !(i.deadline.map { store.submitted.contains($0.id) } ?? false)
        }.count
        let closingSoon = items.filter { !$0.kind.isCoursework && ($0.date ?? .distantFuture) < week }.count
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
            card("\(dueSoon)", "Coursework due this week", .indigo)
            card("\(closingSoon)", "Roles closing this week", .orange)
            card("\(starredCount)", "Starred", .yellow)
            card("\(store.applied.count)", "Applied", .green)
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
    }
}

// MARK: - List

struct ItemList<Top: View>: View {
    let items: [Item]
    let tab: Tab
    @Binding var selectedDay: Date?
    let problems: [String]
    let filter: ItemKind?
    var filterName: String? = nil   // the filter's label as the colour key shows it ("Coursework", "Moodle", …)
    var search = ""
    var noInterests = false
    let top: Top

    @Environment(RoleStore.self) private var store
    @AppStorage("collapsedSections") private var collapsed = ""   // section titles, one per line
    private let cal = Calendar.current

    var body: some View {
        List {
            if !(top is EmptyView) {
                Section { top }
            }
            if tab == .open {
                ForEach(problems, id: \.self) { Label($0, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
            }

            if let day = selectedDay {
                let dayItems = sorted(items.filter { $0.date.map { cal.isDate($0, inSameDayAs: day) } ?? false })
                Section {
                    if dayItems.isEmpty { Text("Nothing on this day").foregroundStyle(.secondary) }
                    ForEach(dayItems) { ItemRow(item: $0, tab: tab) }
                } header: {
                    HStack {
                        Text(day, format: .dateTime.weekday(.wide).day().month(.wide))
                        Spacer()
                        Button("Show all") { withAnimation(.smooth) { selectedDay = nil } }.glassButton().controlSize(.small)
                    }
                }
            } else if items.isEmpty {
                Text(emptyText).foregroundStyle(.secondary)
            } else {
                switch tab {
                case .open, .starred:
                    // Anything due in under 72 hours is pinned above the normal sections (not repeated below).
                    let urgent = items.filter(urgentItem)
                    let rest = items.filter { !urgentItem($0) }
                    if !urgent.isEmpty {
                        Section {
                            ForEach(sorted(urgent)) { ItemRow(item: $0, tab: tab) }
                        } header: {
                            Label("Urgent: due in under 72 hours (\(urgent.count))", systemImage: "exclamationmark.triangle.fill")
                                .foregroundStyle(.red)
                        }
                    }
                    section("Coursework", rest.filter { $0.kind.isCoursework })
                    section("Spring weeks", rest.filter { $0.kind == .spring })
                    section("Internships", rest.filter { !$0.kind.isCoursework && $0.kind != .spring })
                case .applied:
                    Section("Completed applications (\(items.count))") { ForEach(items) { ItemRow(item: $0, tab: tab) } }
                case .hidden:
                    Section("Hidden roles (\(items.count))") { ForEach(sorted(items)) { ItemRow(item: $0, tab: tab) } }
                }
            }
        }
    }

    private var emptyText: String {
        if !search.trimmingCharacters(in: .whitespaces).isEmpty {
            return "No matches for \u{201C}\(search.trimmingCharacters(in: .whitespaces))\u{201D}" + (filter == nil ? "." : " in \(filterName ?? filter!.rawValue).")
        }
        if let filter { return "Nothing in \(filterName ?? filter.rawValue) here." }
        switch tab {
        case .open: return noInterests ? "No role types chosen. Pick some under Settings → Roles to show." : "Nothing to show yet."
        case .starred: return "No starred roles. Click ☆ on a role to star it."
        case .applied: return "No applications yet. Tick ○ on a role when you've applied."
        case .hidden: return "No hidden roles."
        }
    }

    /// A section whose header collapses it; which ones are collapsed is remembered.
    @ViewBuilder private func section(_ title: String, _ rows: [Item]) -> some View {
        if !rows.isEmpty {
            let open = !collapsed.split(separator: "\n").contains(Substring(title))
            Section {
                if open { ForEach(sorted(rows)) { ItemRow(item: $0, tab: tab) } }
            } header: {
                Button {
                    var set = Set(collapsed.split(separator: "\n").map(String.init))
                    if open { set.insert(title) } else { set.remove(title) }
                    withAnimation(.smooth(duration: 0.3)) { collapsed = set.sorted().joined(separator: "\n") }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.right")
                            .rotationEffect(.degrees(open ? 90 : 0))
                            .font(.caption.weight(.bold))
                        Text("\(title) (\(rows.count))")
                        Spacer()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(title), \(rows.count) items, \(open ? "expanded" : "collapsed")")
                .accessibilityHint(open ? "Collapse section" : "Expand section")
            }
        }
    }

    private func urgentItem(_ i: Item) -> Bool {
        if let d = i.deadline, store.submitted.contains(d.id) { return false }
        return i.date.map { isUrgent($0, now: .now, dateOnly: i.dateOnly) } ?? false
    }

    /// Starred roles first, then dated items soonest first, then undated ones in feed order.
    private func sorted(_ rows: [Item]) -> [Item] {
        func starred(_ i: Item) -> Bool { i.opening.map { store.starred.contains($0.id) } ?? false }
        return rows.enumerated().sorted { a, b in
            let (x, y) = (a.element, b.element)
            if starred(x) != starred(y) { return starred(x) }
            switch (x.date, y.date) {
            case let (dx?, dy?) where dx != dy: return dx < dy
            case (_?, nil): return true
            case (nil, _?): return false
            default: return a.offset < b.offset   // keep feed order for ties
            }
        }.map(\.element)
    }
}

struct ItemRow: View {
    let item: Item
    let tab: Tab
    @Environment(RoleStore.self) private var store

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            RoundedRectangle(cornerRadius: 2).fill(item.kind.color).frame(width: 4)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    title.layoutPriority(1)
                    if let location = item.location, !location.isEmpty {
                        Text("| \(location)").foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                if let detail = item.detail {
                    Text(detail).font(.subheadline)
                        .foregroundStyle(item.kind.isCoursework ? AnyShapeStyle(.indigo) : AnyShapeStyle(.secondary))
                }
                HStack(spacing: 8) {
                    HStack(spacing: 4) {
                        Circle().fill(item.kind.color).frame(width: 6, height: 6)
                        Text(item.kind.rawValue)
                    }
                    .font(smallFont)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Capsule().fill(item.kind.color.opacity(0.18)))
                    if !submitted, let date = item.date, isUrgent(date, now: .now, dateOnly: item.dateOnly) {
                        Label("Urgent", systemImage: "exclamationmark.triangle.fill")
                            .font(smallFont)
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Capsule().fill(.red))
                    }
                    if let date = item.date {
                        Text(dateText(date, weekday: true, time: !item.dateOnly))
                            .font(smallFont)
                            .foregroundStyle(dateColor(date, now: .now))
                    } else if let note = item.note {
                        Text(note).font(smallFont).foregroundStyle(.secondary)
                    }
                    if let d = item.deadline, let url = d.pageURL {
                        Link(destination: url) { Label("Open in \(d.site.rawValue)", systemImage: "arrow.up.forward.square") }
                            .glassButton()
                            .controlSize(.small)
                            .font(smallFont)
                            .help(d.link == nil ? "Moodle's calendar for that day; click \"Go to activity\" to reach the submission page"
                                                : "Open this in \(d.site.rawValue)")
                    }
                }
            }
            Spacer(minLength: 0)
            actions
        }
        .padding(.vertical, 2)
        .contextMenu { contextActions }
    }

    private var applyURL: URL? { item.opening?.applyURL }

    /// Company name. For roles with somewhere to go, it's a menu: the application page, then OA and interview questions.
    @ViewBuilder private var title: some View {
        let text = Text(item.title).font(.body.weight(.semibold))
        if applyURL == nil && item.prepLinks.isEmpty {
            text.strikethrough(submitted).foregroundStyle(submitted ? .secondary : .primary)
        } else {
            Menu {
                if let applyURL {
                    Link(destination: applyURL) { Label("Apply on company site", systemImage: "arrow.up.forward.app") }
                }
                if applyURL != nil && !item.prepLinks.isEmpty { Divider() }
                ForEach(item.prepLinks, id: \.self) { link in
                    Link(destination: link.url) { Label(link.name, systemImage: link.icon) }
                }
            } label: {
                HStack(spacing: 3) {
                    text
                    Image(systemName: "chevron.down").font(.caption2.weight(.bold)).foregroundStyle(.secondary)
                }
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Apply, OA questions or interview questions for \(item.title)")
            .accessibilityHint("Shows links for this company")
        }
    }

    private var submitted: Bool { item.deadline.map { store.submitted.contains($0.id) } ?? false }

    /// Star / applied / hide buttons for roles; a submitted tick for coursework.
    @ViewBuilder private var actions: some View {
        if let d = item.deadline {
            Button { withAnimation(.bouncy) { store.toggleSubmitted(d.id) } } label: {
                Label(submitted ? "Submitted" : "Mark as submitted",
                      systemImage: submitted ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(submitted ? Color.green : .secondary)
            }
            .labelStyle(.iconOnly)
            .font(.title3)
            .contentTransition(.symbolEffect(.replace))
            .glassIconButton()
            .help(submitted ? "Submitted — click to undo" : "Mark as submitted")
        } else if let o = item.opening, tab != .applied {
            HStack(spacing: 8) {
                if tab == .hidden {
                    Button("Unhide") { withAnimation(.smooth) { store.setHidden(o.id, false) } }.glassButton()
                } else {
                    let starred = store.starred.contains(o.id)
                    Button { withAnimation(.bouncy) { store.toggleStar(o.id) } } label: {
                        Label(starred ? "Unstar" : "Star", systemImage: starred ? "star.fill" : "star")
                            .foregroundStyle(starred ? Color.yellow : .secondary)
                    }
                    let applied = store.applied[o.id] != nil
                    Button { withAnimation(.smooth) { store.toggleApplied(o) } } label: {
                        Label(applied ? "Applied" : "Mark as applied",
                              systemImage: applied ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(applied ? Color.green : .secondary)
                    }
                    Button { withAnimation(.smooth) { store.setHidden(o.id, true) } } label: {
                        Label("Hide", systemImage: "eye.slash").foregroundStyle(.secondary)
                    }
                }
            }
            .labelStyle(.iconOnly)
            .font(.title3)
            .contentTransition(.symbolEffect(.replace))
            .glassIconButton()
        } else if let id = item.appliedID {
            Button { withAnimation(.smooth) { store.removeApplied(id) } } label: {
                Label("Applied — click to undo", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            }
            .labelStyle(.iconOnly)
            .font(.title3)
            .contentTransition(.symbolEffect(.replace))
            .glassIconButton()
        }
    }

    /// Right-click menu with the same actions.
    @ViewBuilder private var contextActions: some View {
        if let d = item.deadline {
            Button(submitted ? "Mark as not submitted" : "Mark as submitted") { store.toggleSubmitted(d.id) }
            if let url = d.pageURL { Link("Open in \(d.site.rawValue)", destination: url) }
        } else if let o = item.opening {
            Button(store.starred.contains(o.id) ? "Unstar" : "Star") { store.toggleStar(o.id) }
            Button(store.applied[o.id] != nil ? "Mark as not applied" : "Mark as applied") { store.toggleApplied(o) }
            Button(store.hidden.contains(o.id) ? "Unhide" : "Hide") { store.setHidden(o.id, !store.hidden.contains(o.id)) }
        } else if let id = item.appliedID {
            Button("Mark as not applied") { store.removeApplied(id) }
        }
    }
}

// MARK: - Toolbar pieces

struct FilterMenu: View {
    @Binding var filter: ItemKind?
    var kinds = ItemKind.allCases
    var names: [ItemKind: String] = [:]   // same labels as the colour key

    var body: some View {
        Menu {
            // A Picker inside a Menu shows a checkmark next to the active choice.
            Picker("Show", selection: $filter) {
                Text("Everything").tag(ItemKind?.none)
                ForEach(kinds) { k in Text(names[k] ?? k.rawValue).tag(Optional(k)) }
            }
            .pickerStyle(.inline)
        } label: {
            Label(filter.map { names[$0] ?? $0.rawValue } ?? "Everything",
                  systemImage: filter == nil ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                .foregroundStyle(filter.map { names[$0] == nil ? $0.color : .indigo } ?? .secondary)
        }
        .help(filter.map { "Showing only \(names[$0] ?? $0.rawValue)" } ?? "Show everything")
    }
}

struct SettingsView: View {
    @Binding var moodleURL: String
    @Binding var feedURL: String
    @Binding var interestsRaw: String
    @AppStorage("appearance") private var appearance = "system"
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    GlassTabBar(options: [.init(value: "system", title: "Match system", icon: "circle.lefthalf.filled"),
                                          .init(value: "light", title: "Light", icon: "sun.max"),
                                          .init(value: "dark", title: "Dark", icon: "moon")],
                                selection: $appearance)
                } header: { Text("Appearance") }
                Section {
                    TextField("https://…/calendar/export_execute.php?…", text: $moodleURL, axis: .vertical)
                        .lineLimit(2...6)
                } header: { Text("Course calendar links") } footer: {
                    Text("One link per line (or separated by spaces), from Moodle, Canvas or both. Keep them private.\n"
                         + "Moodle: Calendar → Export calendar → Get calendar URL.\n"
                         + "Canvas: Calendar → Calendar Feed → copy the link.")
                }
                Section {
                    TextField("https://gist.githubusercontent.com/…/raw/openings.json", text: $feedURL)
                } header: { Text("Openings feed URL") } footer: { Text("The raw URL of your openings.json gist. Add spring weeks to it with \"type\": \"Spring week\".") }
                Section {
                    kindToggles([.spring, .other])
                } header: { Text("Roles to show") } footer: {
                    Text("Only these types appear in your lists, the colour key and the internships widget. Roles you've applied for always stay under Applied; hidden or starred roles of a type you switch off come back when you switch it on again.")
                }
                Section { kindToggles(ItemKind.stem) } header: { allNone("STEM", ItemKind.stem) }
                Section { kindToggles(ItemKind.nonSTEM) } header: { allNone("Non-STEM", ItemKind.nonSTEM) }
            }
            .formStyle(.grouped)
            .navigationTitle("Settings")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.glassButton(prominent: true) } }
        }
        .frame(minWidth: 460, minHeight: 560)
    }

    private var interests: Set<ItemKind> { Interests.decode(interestsRaw) }

    private func binding(_ k: ItemKind) -> Binding<Bool> {
        Binding(get: { interests.contains(k) }, set: { on in
            var s = interests
            if on { s.insert(k) } else { s.remove(k) }
            interestsRaw = Interests.encode(s)
        })
    }

    /// Two columns of checkboxes, each with its colour dot.
    private func kindToggles(_ kinds: [ItemKind]) -> some View {
        LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)], spacing: 8) {
            ForEach(kinds) { k in
                Toggle(isOn: binding(k)) {
                    Label { Text(k.rawValue) } icon: { Circle().fill(k.color).frame(width: 8, height: 8) }
                }
                #if os(macOS)
                .toggleStyle(.checkbox)
                #endif
            }
        }
    }

    /// Section title with a quick "All" / "None" switch for the whole group.
    private func allNone(_ title: String, _ kinds: [ItemKind]) -> some View {
        let all = Set(kinds).isSubset(of: interests)
        return HStack {
            Text(title)
            Spacer()
            Button(all ? "None" : "All") {
                interestsRaw = Interests.encode(all ? interests.subtracting(kinds) : interests.union(kinds))
            }
            .buttonStyle(.borderless)
            .font(.caption)
        }
    }
}

#Preview {
    ContentView()
}
