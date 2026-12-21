import SwiftUI
import WidgetKit

/// Smallest text used in the app (Apple HIG: 11 pt or larger).
let smallFont = Font.system(size: 11, weight: .medium)

struct ContentView: View {
    // All course calendar links, one per line, and the feed link. In the shared store so widgets left blank use them.
    @AppStorage(SharedStore.calendarKey, store: SharedStore.defaults) private var moodleURL = ""
    @AppStorage(SharedStore.feedKey, store: SharedStore.defaults) private var feedURL = ""
    @AppStorage(Interests.key, store: SharedStore.defaults) private var interestsRaw = Interests.defaultRaw
    @State private var search = ""
    @Environment(\.scenePhase) private var scenePhase

    @State private var store = RoleStore()
    @AppStorage(Reminders.key, store: SharedStore.defaults) private var reminderLead = 0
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
    @AppStorage("debug.useTestData") private var useTestData = false   // Developer menu in the menu bar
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
                        .help("Load the latest deadlines and roles")
                }
                ToolbarItem {
                    Button { showSettings = true } label: { Label("Settings", systemImage: "gearshape") }
                        .labelStyle(.titleAndIcon)
                        .help("Your calendar links, the internships list and which role types to show")
                }
            }
            .sheet(isPresented: $showSettings) { SettingsView(moodleURL: $moodleURL, feedURL: $feedURL, interestsRaw: $interestsRaw) }
            // Widgets follow the role types and links too.
            .onChange(of: "\(interestsRaw)\n\(moodleURL)\n\(feedURL)") { WidgetCenter.shared.reloadAllTimelines() }
            // Reload when the app comes back to the front and every 30 minutes, so urgency never goes stale overnight.
            .onChange(of: scenePhase) { _, phase in if phase == .active { Task { await reload() } } }
            .onChange(of: store.submitted) { Task { await scheduleReminders() } }
            .onChange(of: reminderLead) { Task { await scheduleReminders() } }
            .task {
                while (try? await Task.sleep(for: .seconds(30 * 60))) != nil { await reload() }
            }
            #if DEBUG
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
        Item(id: "o-\(o.rowID)", kind: o.kind, title: o.displayFirm,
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

    private func count(_ t: Tab) -> Int { items(for: t).filter { matches($0.kind) && rowMatchesSearch($0) }.count }

    /// Every word typed must start a word somewhere in the row (name, role, course, place, type or note).
    private func rowMatchesSearch(_ i: Item) -> Bool {
        let text = [i.title, i.detail, i.location, i.kind.rawValue, i.note, i.opening?.type,
                    i.kind.isCoursework ? "Coursework" : nil].compactMap { $0 }.joined(separator: " ")
        return matchesSearch(search, in: text)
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

    private var visible: [Item] { items(for: tab).filter { matches($0.kind) && rowMatchesSearch($0) } }

    // MARK: Loading

    /// Deadline reminders follow the loaded deadlines, the submitted ticks and the Settings choice.
    private func scheduleReminders() async {
        var events = deadlines
        #if DEBUG
        if useTestData { events = [] }   // never remind about test data (and clear any left from it)
        #endif
        await Reminders.schedule(events, submitted: store.submitted, lead: reminderLead)
    }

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
        // The company lists load alongside the feeds, so they never hold up the deadlines.
        async let prep: Void = OALinks.refreshIfStale()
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
        store.migrate(o.openings)
        await scheduleReminders()
        await prep
        #if DEBUG
        if !useTestData { oaCompanies = OALinks.cached }
        #else
        oaCompanies = OALinks.cached
        #endif
        problems = [
            moodleMissing ? "Add your Moodle or Canvas calendar link in Settings." : d.message,
            feedMissing ? "Add the internships list link in Settings." : o.message.map { "Internships: \($0)" },
        ].compactMap { $0 }
    }
}

#Preview {
    ContentView()
}
