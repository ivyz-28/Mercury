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
    var appointments: [Date] = []   // Applied-tab rows: interviews and online tests
    var deadline: Deadline?  // set for coursework rows (link + submitted tick)

    /// The application page, or the coursework in Moodle or Canvas.
    var page: URL? { opening?.applyURL ?? deadline?.pageURL }

    /// Every day it's on the calendar.
    var dates: [Date] { (date.map { [$0] } ?? []) + appointments }
}

/// Which list the app shows.
enum Tab: String, CaseIterable, Identifiable {
    case open = "Open", starred = "Starred", applied = "Applied", hidden = "Hidden"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .open: "tray.full"
        case .starred: "star"
        case .applied: "paperplane"
        case .hidden: "eye.slash"
        }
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
    @Binding var roleFilters: RoleFilters
    var filteredOut = 0             // rows the role filters leave out
    var noInterests = false
    var loading = false
    let top: Top

    @Environment(RoleStore.self) private var store
    @Environment(\.openURL) private var openURL
    @AppStorage("collapsedSections") private var collapsed = ""   // section titles, one per line
    @State private var unapplying: Item?   // the row whose application you asked to remove
    /// The row the arrow keys are on. A plain object, not @State of its own: that sorted all 300 or so rows again at each
    /// key press, and the list highlights the row by itself.
    private final class Selection { var id: Item.ID? }
    @State private var selection = Selection()
    private let cal = Calendar.current

    var body: some View {
        List(selection: Binding(get: { selection.id }, set: { selection.id = $0 })) {
            if !(top is EmptyView) {
                Section { top }
            }
            if tab == .open {
                ForEach(problems, id: \.self) { Label($0, systemImage: "exclamationmark.triangle").foregroundStyle(RowColor(weekColor)) }
            }

            if tab != .applied, roleFilters.isActive {
                HStack {
                    Label("Showing \(roleFilters.summary)\(roleFilters.hideUnknown ? "" : ", and roles that don't say"). "
                          + (filteredOut == 1 ? "1 role is hidden" : "\(filteredOut) roles are hidden")
                          + (roleFilters.hideUnknown ? ", counting any that don't say." : "."),
                          systemImage: "line.3.horizontal.decrease.circle.fill")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Clear filters") { roleFilters = .init() }.glassButton().controlSize(.small)
                }
            }

            if let day = selectedDay {
                let dayItems = sorted(items.filter { $0.dates.contains { cal.isDate($0, inSameDayAs: day) } })
                Section {
                    if dayItems.isEmpty { Text("Nothing on this day").foregroundStyle(.secondary) }
                    ForEach(dayItems) { ItemRow(item: $0, tab: tab, unapplying: $unapplying) }
                } header: {
                    HStack {
                        Text(day, format: .dateTime.weekday(.wide).day().month(.wide))
                        Spacer()
                        Button("Show all") { withAnimation(motion(.smooth)) { selectedDay = nil } }.glassButton().controlSize(.small)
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
                    // The header already says urgent, so its rows don't repeat the red badge.
                    section("Urgent: due in under 72 hours", urgent, icon: "exclamationmark.triangle.fill", urgent: true)
                    section("Coursework", rest.filter { $0.kind.isCoursework })
                    section("Spring weeks", rest.filter { $0.kind == .spring })
                    section("Internships", rest.filter { !$0.kind.isCoursework && $0.kind != .spring })
                case .applied:
                    ForEach(AppliedRole.Stage.listOrder) { stage in
                        let rows = items.filter { i in i.appliedID.flatMap { store.applied[$0]?.currentStage } == stage }
                        if !rows.isEmpty {
                            Section {
                                ForEach(rows) { ItemRow(item: $0, tab: tab, unapplying: $unapplying) }
                            } header: { Label("\(stage.rawValue) (\(rows.count))", systemImage: stage.icon) }
                        }
                    }
                case .hidden:
                    Section("Hidden roles (\(items.count))") { ForEach(sorted(items)) { ItemRow(item: $0, tab: tab, unapplying: $unapplying) } }
                }
            }
        }
        .onKeyPress(.return) { selection.id.map(open) == true ? .handled : .ignored }
        // SwiftUI keeps the selection when its row leaves the list, and Return would open a page you can't see.
        .onChange(of: [tab.rawValue, search, filter?.rawValue, roleFilters.summary, "\(roleFilters.hideUnknown)", "\(selectedDay as Any)", collapsed]) {
            if selection.id != nil { selection = Selection() }
        }
        // Taking an application back deletes its stage, dates and notes, so it's never one click. Here, not on the row:
        // a dialog attached to a List row never shows on macOS.
        .confirmationDialog("Remove this application?", isPresented: Binding(get: { unapplying != nil }, set: { if !$0 { unapplying = nil } }),
                            presenting: unapplying) { item in
            Button("Remove application", role: .destructive) {
                withAnimation(motion(.smooth)) { store.removeApplied(item.appliedID ?? item.opening?.id ?? "") }
            }
        } message: { item in
            Text("\(item.title) moves back to your lists. Its stage, its interview and test dates, and your notes are deleted. You can't undo this.")
        }
    }

    /// Return on a row: its application page, or the coursework in Moodle or Canvas.
    private func open(_ id: Item.ID) -> Bool {
        guard let page = items.first(where: { $0.id == id })?.page else { return false }
        openURL(page)
        return true
    }

    private var emptyText: String {
        if !search.trimmingCharacters(in: .whitespaces).isEmpty {
            return "No matches for \u{201C}\(search.trimmingCharacters(in: .whitespaces))\u{201D}" + (filter == nil ? "." : " in \(filterName ?? filter!.rawValue).")
        }
        if let filter { return "Nothing in \(filterName ?? filter.rawValue) here." }
        if loading { return "Loading your deadlines and roles…" }
        if filteredOut > 0 { return "Your filters hide every role here." }
        switch tab {
        case .open: return noInterests ? "No role types chosen. Pick some under Settings → Roles to show." : "Nothing to show yet."
        case .starred: return "No starred roles. Click the star on a role to keep it here."
        case .applied: return "No applications yet. Click the paper plane on a role when you've applied."
        case .hidden: return "No hidden roles."
        }
    }

    /// A section whose header collapses it; which ones are collapsed is remembered for each tab.
    @ViewBuilder private func section(_ title: String, _ rows: [Item], icon: String? = nil, urgent: Bool = false) -> some View {
        if !rows.isEmpty {
            let key = "\(tab.rawValue)/\(title)"
            let open = !collapsed.split(separator: "\n").contains(Substring(key))
            Section {
                if open { ForEach(sorted(rows)) { ItemRow(item: $0, tab: tab, unapplying: $unapplying, showUrgent: !urgent) } }
            } header: {
                Button {
                    var set = Set(collapsed.split(separator: "\n").map(String.init))
                    if open { set.insert(key) } else { set.remove(key) }
                    withAnimation(motion(.smooth(duration: 0.3))) { collapsed = set.sorted().joined(separator: "\n") }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.right")
                            .rotationEffect(.degrees(open ? 90 : 0))
                            .font(.caption.weight(.bold))
                        if let icon { Image(systemName: icon) }
                        Text("\(title) (\(rows.count))")
                        Spacer()
                    }
                    .foregroundStyle(urgent ? AnyShapeStyle(urgentColor) : AnyShapeStyle(.primary))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(title), \(itemCount(rows.count)), \(open ? "expanded" : "collapsed")")
                .accessibilityHint(open ? "Collapse section" : "Expand section")
            }
        }
    }

    private func itemCount(_ n: Int) -> String { n == 1 ? "1 item" : "\(n) items" }

    private func urgentItem(_ i: Item) -> Bool {
        if let d = i.deadline, store.submitted.contains(d.id) { return false }
        return i.date.map { isUrgent($0, now: .now, dateOnly: i.dateOnly) } ?? false
    }

    /// Dated items soonest first, then undated ones in feed order. Not starred first: a row that jumped to the top
    /// when starred put the next click on a different role.
    private func sorted(_ rows: [Item]) -> [Item] {
        rows.enumerated().sorted { a, b in
            let (x, y) = (a.element, b.element)
            switch (x.date, y.date) {
            case let (dx?, dy?) where dx != dy: return dx < dy
            case (_?, nil): return true
            case (nil, _?): return false
            default: return a.offset < b.offset   // keep feed order for ties
            }
        }.map(\.element)
    }
}

/// A row's own colour, or white on the solid blue of a selected row, where it couldn't be read. A style, because macOS
/// tells only what's drawn inside a row that it's selected, not ItemRow itself (and so no row is worked out again).
private struct RowColor: ShapeStyle {
    let color: Color
    init(_ color: Color) { self.color = color }
    func resolve(in environment: EnvironmentValues) -> Color { environment.backgroundProminence == .increased ? .white : color }
}

struct ItemRow: View {
    let item: Item
    let tab: Tab
    @Binding var unapplying: Item?   // set to ask the list to confirm removing this row's application
    var showUrgent = true
    @Environment(RoleStore.self) private var store
    private var color: RowColor { RowColor(item.kind.color) }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 4)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    // Not on the Applied tab: once you've applied, how new the listing is no longer matters.
                    if tab != .applied, item.opening?.isNew(now: .now) == true { NewBadge(size: 10) }
                    title.layoutPriority(1)
                    if let location = item.location, !location.isEmpty {
                        Text("| \(location)").foregroundStyle(.secondary).lineLimit(1).accessibilityLabel(location)
                    }
                }
                if let detail = item.detail {
                    Text(detail).font(.subheadline)
                        .foregroundStyle(item.kind.isCoursework ? AnyShapeStyle(color) : AnyShapeStyle(.secondary))
                }
                if let a = application {
                    ForEach(a.appointments ?? []) { appointment($0, closed: a.currentStage.isClosed) }
                    if let notes = a.notes { Text(notes).font(.subheadline).foregroundStyle(.secondary).lineLimit(2) }
                }
                HStack(spacing: 8) {
                    HStack(spacing: 4) {
                        Circle().fill(color).frame(width: 6, height: 6)
                        Text(item.kind.rawValue)
                    }
                    .font(smallFont)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Capsule().fill(color.opacity(0.18)))
                    if showUrgent, !submitted, let date = item.date, isUrgent(date, now: .now, dateOnly: item.dateOnly) {
                        Label("Urgent", systemImage: "exclamationmark.triangle.fill")
                            .font(smallFont)
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Capsule().fill(Color(light: 0xB91C1C, dark: 0xDC2626)))   // white text readable on it
                    }
                    if let date = item.date {
                        Text(dateText(date, weekday: true, time: !item.dateOnly))
                            .font(smallFont)
                            .foregroundStyle(RowColor(dateColor(date, now: .now, dateOnly: item.dateOnly)))
                    } else if let note = item.note {
                        Text(note).font(smallFont).foregroundStyle(.secondary)
                    }
                    if item.deadline == nil, let applyURL {
                        Link(destination: applyURL) { Label("Apply", systemImage: "arrow.up.forward.app") }
                            .glassButton()
                            .controlSize(.small)
                            .font(smallFont)
                            .help("Open the application page")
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
                if let a = application {   // its own line: with the buttons above it wouldn't fit a narrow window
                    HStack(spacing: 8) {
                        StageMenu(id: a.id, stage: a.currentStage)
                        if let since = a.stageSince {
                            Text("since \(dateText(since))").font(smallFont).foregroundStyle(.secondary).help(stageHistory(a))
                        }
                        AppointmentsButton(id: a.id, appointments: a.appointments ?? [])
                        NotesButton(id: a.id, notes: a.notes ?? "")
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
    private var application: AppliedRole? { item.appliedID.flatMap { store.applied[$0] } }

    /// "Interview Fri 9 Jan, 14:00", coloured by how soon it is; grey once it's past or the application is closed.
    private func appointment(_ e: AppliedRole.Appointment, closed: Bool) -> some View {
        let past = e.date < .now
        return Label("\(e.kind) \(dateText(e.date, weekday: true, time: true))\(past ? " (past)" : "")", systemImage: e.icon)
            .font(.subheadline)
            .foregroundStyle(past || closed ? AnyShapeStyle(.secondary) : AnyShapeStyle(RowColor(dateColor(e.date, now: .now))))
    }

    /// "Applied 1 Dec / Online test 9 Dec / Interview 4 Jan", one per line.
    private func stageHistory(_ a: AppliedRole) -> String {
        (["Applied \(dateText(a.appliedOn))"] + (a.stageChanges ?? []).map { "\($0.to) \(dateText($0.date))" }).joined(separator: "\n")
    }

    /// Company name. For roles with somewhere to go, it's a menu: the application page, then OA and interview questions.
    @ViewBuilder private var title: some View {
        let text = Text(item.title).font(.body.weight(.semibold)).lineLimit(1)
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
            .fixedSize(horizontal: false, vertical: true)   // long names cut short instead of pushing into the buttons
            .help("Apply, online test questions or interview questions for \(item.title)")
            .accessibilityHint("Shows links for this company")
        }
    }

    private var submitted: Bool { item.deadline.map { store.submitted.contains($0.id) } ?? false }

    /// Star / applied / hide buttons for roles; a submitted tick for coursework.
    @ViewBuilder private var actions: some View {
        if let d = item.deadline {
            Button { withAnimation(motion(.bouncy)) { store.toggleSubmitted(d.id) } } label: {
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
                    Button("Unhide") { withAnimation(motion(.smooth)) { store.setHidden(o.id, false) } }
                        .glassButton()
                        .buttonBorderShape(.capsule)   // the circle set below for icon buttons is too small for a word
                        .controlSize(.small)
                        .font(smallFont)
                } else {
                    let starred = store.starred.contains(o.id)
                    Button { withAnimation(motion(.bouncy)) { store.toggleStar(o) } } label: {
                        Label(starred ? "Unstar" : "Star", systemImage: starred ? "star.fill" : "star")
                            .foregroundStyle(starred ? Color.yellow : .secondary)
                    }
                    .help(starred ? "Starred: click to unstar" : "Star this role to keep it in the Starred tab")
                    let applied = store.applied[o.id] != nil
                    Button { if applied { unapplying = item } else { withAnimation(motion(.smooth)) { store.toggleApplied(o) } } } label: {
                        Label(applied ? "Applied" : "Mark as applied",
                              systemImage: applied ? "paperplane.fill" : "paperplane")
                            .foregroundStyle(applied ? Color.green : .secondary)
                    }
                    .help(applied ? "Applied: click to undo" : "I've applied: move this role to the Applied tab")
                    Button { withAnimation(motion(.smooth)) { store.setHidden(o.id, true) } } label: {
                        Label("Hide", systemImage: "eye.slash").foregroundStyle(.secondary)
                    }
                    .help("Hide this role (find it again in the Hidden tab)")
                }
            }
            .labelStyle(.iconOnly)
            .font(.title3)
            .contentTransition(.symbolEffect(.replace))
            .glassIconButton()
        } else if item.appliedID != nil {
            Button { unapplying = item } label: {
                Label("Applied: click to remove the application", systemImage: "paperplane.fill").foregroundStyle(.green)
            }
            .help("Applied: click to remove this application")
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
        } else if item.appliedID != nil {   // before `opening`: Applied rows have one too
            Button("Remove application…") { unapplying = item }
        } else if let o = item.opening {
            Button(store.starred.contains(o.id) ? "Unstar" : "Star") { store.toggleStar(o) }
            if store.applied[o.id] != nil {
                Button("Remove application…") { unapplying = item }
            } else {
                Button("Mark as applied") { store.toggleApplied(o) }
            }
            Button(store.hidden.contains(o.id) ? "Unhide" : "Hide") { store.setHidden(o.id, !store.hidden.contains(o.id)) }
        }
    }
}

// MARK: - Application stage and notes (Applied tab)

/// Capsule showing an application's stage; click to change it (Applied → Online test → Interview → Offer, or Rejected / Withdrawn).
struct StageMenu: View {
    let id: String
    let stage: AppliedRole.Stage
    @Environment(RoleStore.self) private var store

    var body: some View {
        Menu {
            Picker("Stage", selection: Binding(get: { stage }, set: { s in withAnimation(motion(.smooth)) { store.setStage(id, s) } })) {
                ForEach(AppliedRole.Stage.allCases) { Label($0.rawValue, systemImage: $0.icon).tag($0) }
            }
            .pickerStyle(.inline)
        } label: {
            Label(stage.rawValue, systemImage: stage.icon).font(smallFont)
        }
        .menuStyle(.button)
        .controlSize(.small)
        .fixedSize()
        .glassButton()
        .help("Where this application has got to: click to change")
    }
}

/// Opens a box to add, change and remove an application's interview and online test dates.
struct AppointmentsButton: View {
    let id: String
    let appointments: [AppliedRole.Appointment]
    @Environment(RoleStore.self) private var store
    @AppStorage(Reminders.key, store: SharedStore.defaults) private var reminderLead = 0
    @State private var editing = false
    @State private var draft: [AppliedRole.Appointment] = []

    var body: some View {
        Button {
            draft = appointments
            editing = true
        } label: {
            Label(appointments.isEmpty ? "Add dates" : "Dates", systemImage: "calendar.badge.clock").font(smallFont)
        }
        .controlSize(.small)
        .glassButton()
        .help("Interview and online test dates")
        .popover(isPresented: $editing) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Interviews and online tests").font(.headline)
                ForEach($draft) { $e in
                    HStack {
                        Label(e.kind, systemImage: e.icon)
                        Spacer()
                        DatePicker("\(e.kind) date and time", selection: $e.date).labelsHidden()
                        Button { draft.removeAll { $0.id == e.id } } label: { Label("Remove", systemImage: "trash").labelStyle(.iconOnly) }
                            .help("Remove this date")
                    }
                }
                HStack {
                    ForEach(AppliedRole.Appointment.kinds) { kind in
                        Button("Add \(kind.rawValue.lowercased())") { draft.append(.init(kind: kind.rawValue, date: tomorrowAt10)) }
                    }
                }
                Text(note).font(smallFont).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Spacer()
                    Button("Cancel") { draft = appointments; editing = false }
                    Button("Save") { editing = false }.keyboardShortcut(.defaultAction)
                }
            }
            .padding()
            .frame(width: 380)
            // Clicking outside the box saves too, like the notes box.
            .onDisappear { if draft != appointments { store.setAppointments(id, draft) } }
        }
    }

    private var tomorrowAt10: Date {
        let cal = Calendar.current
        return cal.date(bySettingHour: 10, minute: 0, second: 0, of: cal.date(byAdding: .day, value: 1, to: .now)!)!
    }

    private var note: String {
        let lead = Reminders.choices.first { $0.seconds == reminderLead && $0.seconds > 0 }?.name
        return "Times are in this device's time zone. "
            + (lead.map { "You get a reminder \($0), not for dates in the past." } ?? "Reminders are off: turn them on in Settings.")
    }
}

/// Opens a box for your own notes on an application (contacts, questions asked).
struct NotesButton: View {
    let id: String
    let notes: String
    @Environment(RoleStore.self) private var store
    @State private var editing = false
    @State private var draft = ""

    var body: some View {
        Button {
            draft = notes
            editing = true
        } label: {
            Label(notes.isEmpty ? "Add notes" : "Notes", systemImage: "note.text").font(smallFont)
        }
        .controlSize(.small)
        .glassButton()
        .help("Your own notes on this application")
        .popover(isPresented: $editing) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Notes").font(.headline)
                // A text editor, not a text field: in a field Return ends the edit instead of starting a new line.
                TextEditor(text: $draft)
                    .font(.body)
                    .scrollContentBackground(.hidden)
                    .padding(4)
                    .frame(height: 140)
                    .background(RoundedRectangle(cornerRadius: 6).fill(.quaternary.opacity(0.5)))
                    .overlay(alignment: .topLeading) {
                        if draft.isEmpty {
                            Text("Who you spoke to, questions they asked…")
                                .foregroundStyle(.tertiary).padding(.horizontal, 9).padding(.vertical, 4).allowsHitTesting(false)
                        }
                    }
                HStack {
                    Text("⌘↩ saves").font(smallFont).foregroundStyle(.secondary)
                    Spacer()
                    Button("Cancel") { draft = notes; editing = false }
                    Button("Save") { editing = false }
                        .keyboardShortcut(.return, modifiers: .command)   // plain Return starts a new line
                }
            }
            .padding()
            .frame(width: 340)
            // Clicking outside the box closes it too: keep what was typed (only Cancel throws it away).
            .onDisappear {
                let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
                if text != notes { store.setNotes(id, text) }
            }
        }
    }
}
