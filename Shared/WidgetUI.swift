// WidgetUI.swift
// The widgets' views, shared with the app so its Debug test gallery draws exactly what the widgets draw.
// Widgets can't scroll (WidgetKit draws still snapshots), so buttons do the job: up/down page through
// the list and the filter capsule steps through role types. Each tap runs an intent that saves the new
// state; WidgetKit then redraws the widget.

import AppIntents
import SwiftUI
import WidgetKit

// MARK: - Style

/// Shared look for both widgets (Apple HIG: text 11 pt or larger, keep content off the edges).
enum WidgetStyle {
    static let small = Font.system(size: 11, weight: .medium)        // dates, tags, course, role
    static let rowTitle = Font.system(size: 13, weight: .semibold)
    static let header = Font.system(size: 13, weight: .bold)
    static let message = Font.system(size: 12, weight: .medium)     // setup and error text
    /// Mac desktop widgets get tighter system margins; nudge content off the top edge.
    static var topInset: CGFloat {
        #if os(macOS)
        4
        #else
        0
        #endif
    }
}

// MARK: - Scrolling

struct ScrollListIntent: AppIntent {
    static let title: LocalizedStringResource = "Scroll widget list"
    static let isDiscoverable = false

    @Parameter(title: "Widget") var kind: String
    @Parameter(title: "First row") var offset: Int

    init() {}
    init(kind: String, offset: Int) {
        self.kind = kind
        self.offset = offset
    }

    func perform() async throws -> some IntentResult {
        UserDefaults.standard.set(offset, forKey: "scroll.\(kind)")
        return .result()
    }
}

/// First visible row: `override` (test gallery) or the stored position, snapped to a page start.
/// Pages never overlap; the last one may be partly empty.
func scrollOffset(kind: String, count: Int, limit: Int, override: Int? = nil) -> Int {
    let stored = override ?? UserDefaults.standard.integer(forKey: "scroll.\(kind)")
    let lastPage = max(0, (count - 1) / limit)
    return min(max(0, stored) / limit, lastPage) * limit
}

/// Where the single arrow goes: the next page, or from the last page back to the first.
func nextPage(offset: Int, count: Int, limit: Int) -> Int { offset + limit >= count ? 0 : offset + limit }

/// Up / down buttons that move one page at a time. They sit in the widget's header row.
struct ScrollButtons: View {
    let kind: String
    let offset: Int
    let count: Int
    let limit: Int
    var size: CGFloat = 26
    var single = false   // one arrow that goes round, where two don't fit

    var body: some View {
        HStack(spacing: 6) {
            if single {
                let next = nextPage(offset: offset, count: count, limit: limit)
                Button(intent: ScrollListIntent(kind: kind, offset: next)) {
                    next == 0 ? arrow("arrow.up.to.line", label: "Back to first page") : arrow("chevron.down", label: "Next page")
                }
            } else {
                Button(intent: ScrollListIntent(kind: kind, offset: max(0, offset - limit))) {
                    arrow("chevron.up", label: "Scroll up")
                }
                .disabled(offset == 0)
                Button(intent: ScrollListIntent(kind: kind, offset: offset + limit)) {
                    arrow("chevron.down", label: "Scroll down")
                }
                .disabled(offset + limit >= count)
            }
        }
        .buttonStyle(.plain)
        .fixedSize()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Showing \(offset + 1) to \(min(offset + limit, count)) of \(count)")
    }

    private func arrow(_ symbol: String, label: String) -> some View {
        Label(label, systemImage: symbol)
            .labelStyle(.iconOnly)
            .font(.system(size: size * 0.5, weight: .bold))
            .frame(width: size, height: size)
            .background(Circle().fill(.quaternary))
            .contentShape(Circle())
    }
}

/// "3–4 of 34": the rows shown now and how many there are.
struct PageCounter: View {
    let offset: Int
    let count: Int
    let limit: Int

    var body: some View {
        let last = min(offset + limit, count), one = last == offset + 1
        Text("\(one ? "" : "\(offset + 1)–")\(last) of \(count)")
            .font(WidgetStyle.small)
            .foregroundStyle(.secondary)
            .fixedSize()
            .accessibilityHidden(true)   // the arrows' label already says it
    }
}

// MARK: - Warning

/// Why the list below may be out of date, in one line: the key fact first, and as much more as fits.
/// VoiceOver reads the whole message.
struct WarningLine: View {
    let message: String
    let line: [String]   // see `warningLine`

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "exclamationmark.triangle")
            ViewThatFits(in: .horizontal) {
                let texts = line.isEmpty ? [message] : line
                ForEach(texts.indices, id: \.self) { Text(texts[$0]).lineLimit(1) }
            }
        }
        .font(WidgetStyle.small)
        .foregroundStyle(.secondary)   // not orange: that means "closes this week"
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(message)
    }
}

// MARK: - Internships filter

struct OpeningFilterIntent: AppIntent {
    static let title: LocalizedStringResource = "Change internship filter"
    static let isDiscoverable = false

    @Parameter(title: "Filter") var filter: String   // an ItemKind raw value, or "" for all
    @Parameter(title: "Widget") var widget: String   // widgetStateKey

    init() {}
    init(filter: String, widget: String) { self.filter = filter; self.widget = widget }

    func perform() async throws -> some IntentResult {
        UserDefaults.standard.set(filter, forKey: "filter.\(widget)")
        UserDefaults.standard.set(0, forKey: "scroll.\(widget)")   // start the new list at the top
        return .result()
    }
}

/// Scroll position, filter and starred-only are saved per widget kind and size. WidgetKit doesn't say which copy of
/// a widget was tapped, so two copies of the same size still move together.
/// shortcut: shared by same-size copies; give each copy its own state if WidgetKit ever exposes an instance ID.
/// (These live in the widget's own settings: the app never reads them, and they never change stars or hides.)
func widgetStateKey(_ kind: String, _ family: WidgetFamily) -> String { "\(kind).\(family)" }

func currentOpeningFilter(_ widget: String) -> ItemKind? {
    ItemKind(rawValue: UserDefaults.standard.string(forKey: "filter.\(widget)") ?? "")
}

/// Capsule showing the current filter; each tap moves to the next one (All → Spring weeks → Quant → …).
struct FilterButton: View {
    let current: ItemKind?
    let widget: String
    var compact = false   // small widget: short names and no dot, so the header fits

    var body: some View {
        let filters = ItemKind.openingFilters
        let next = filters[((filters.firstIndex(of: current) ?? 0) + 1) % filters.count]
        let name = compact ? (current?.shortName ?? "All") : (current?.rawValue ?? "All roles")
        Button(intent: OpeningFilterIntent(filter: next?.rawValue ?? "", widget: widget)) {
            HStack(spacing: 4) {
                if !compact, let current { Circle().fill(current.color).frame(width: 7, height: 7) }
                Text(name)
                if !compact { Image(systemName: "chevron.right").foregroundStyle(.secondary) }
            }
            .font(.system(size: 12, weight: .semibold))
            .lineLimit(1)
            .fixedSize()
            .foregroundStyle(.primary)
            .padding(.horizontal, compact ? 7 : 9)
            .padding(.vertical, 4)
            .frame(minHeight: 22)
            .background(Capsule().fill((current?.color ?? .gray).opacity(0.25)))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Filter: \(current?.rawValue ?? "All roles"). Tap to show \(next?.rawValue ?? "all roles").")
    }
}

/// Small pin + place name with tight spacing.

// MARK: - All / Starred tab

struct StarredOnlyIntent: AppIntent {
    static let title: LocalizedStringResource = "Show starred roles only"
    static let isDiscoverable = false

    @Parameter(title: "Starred only") var on: Bool
    @Parameter(title: "Widget") var widget: String   // widgetStateKey

    init() {}
    init(on: Bool, widget: String) { self.on = on; self.widget = widget }

    func perform() async throws -> some IntentResult {
        UserDefaults.standard.set(on, forKey: "starredOnly.\(widget)")
        UserDefaults.standard.set(0, forKey: "scroll.\(widget)")   // start the new list at the top
        return .result()
    }
}

func currentStarredOnly(_ widget: String) -> Bool {
    UserDefaults.standard.bool(forKey: "starredOnly.\(widget)")
}

/// Star in the widget's top-right corner: filled = starred roles only, empty = all roles.
struct StarredToggle: View {
    let starredOnly: Bool
    let widget: String
    var size: CGFloat = 22

    var body: some View {
        Button(intent: StarredOnlyIntent(on: !starredOnly, widget: widget)) {
            Label(starredOnly ? "Showing starred roles only" : "Show starred roles only",
                  systemImage: starredOnly ? "star.fill" : "star")
                .labelStyle(.iconOnly)
                .font(.system(size: size * 0.5, weight: .bold))
                .foregroundStyle(starredOnly ? Color.yellow : .secondary)
                .frame(width: size, height: size)
                .background(Circle().fill(.quaternary))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
    }
}

/// How many rows fit in the widget's real height, so lists never overflow the top or leave an empty band.
/// Heights as drawn: header and its gap 31 pt (34 on Large), rows 32 pt (2 lines) or 48 (3 lines), 6 pt apart.
/// Don't round them up: with macOS's 18 pt margins, two rows and a warning fit the medium widget with 2 pt to spare.
/// Small uses 3-line rows if two of them fit. A warning costs one line (15 + 6 pt), not a whole row.
/// Pages step by `limit` too, so it must not depend on the rows' content.
func rowFit(height: CGFloat, family: WidgetFamily, warning: Bool) -> (limit: Int, threeLine: Bool) {
    let small = family == .systemSmall
    let available = height - (family == .systemLarge ? 34 : 31) - (warning ? 21 : 0)
    let threeLine = small && available >= 2 * 49 + 6
    let row: CGFloat = threeLine ? 49 : 32
    return (max(1, Int((available + 6) / (row + 6))), threeLine)
}

/// Arrow size; also the header row's height.
private func headerButtonSize(_ family: WidgetFamily) -> CGFloat {
    family == .systemLarge ? 26 : 22
}

// MARK: - Deadlines widget (Moodle and Canvas)

struct DeadlinesEntry: TimelineEntry {
    let date: Date
    let events: [Deadline]
    let message: String?
    var line: [String] = []   // the message for one line: see `warningLine`
}

struct DeadlinesView: View {
    @Environment(\.widgetFamily) private var envFamily
    let entry: DeadlinesEntry
    var familyOverride: WidgetFamily? = nil   // test gallery: draw a given size
    var pageOverride: Int? = nil              // test gallery: show a given page (999 = last)

    private var family: WidgetFamily { familyOverride ?? envFamily }
    private var small: Bool { family == .systemSmall }
    var roles = RoleStore()   // submitted assignments drop off the widget; tests pass an empty one
    private var upcoming: [Deadline] { entry.events.filter { $0.date > entry.date && !roles.submitted.contains($0.id) } }

    var body: some View {
        GeometryReader { geo in
            let fit = rowFit(height: geo.size.height, family: family, warning: entry.message != nil)
            content(limit: fit.limit, threeLine: fit.threeLine)
        }
        .padding(.top, WidgetStyle.topInset)
    }

    private func content(limit: Int, threeLine: Bool) -> some View {
        let upcoming = self.upcoming   // filtered once per draw
        let offset = scrollOffset(kind: widgetStateKey("MoodleDeadlines", family), count: upcoming.count, limit: limit,
                                  override: pageOverride.map { $0 * limit })
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Label("Due", systemImage: "graduationcap.fill")
                    .font(WidgetStyle.header)
                    .foregroundStyle(.indigo)
                Spacer(minLength: 4)
                if upcoming.count > limit {
                    ScrollButtons(kind: widgetStateKey("MoodleDeadlines", family), offset: offset, count: upcoming.count, limit: limit,
                                  size: headerButtonSize(family))
                }
            }
            .padding(.bottom, 2)
            // One bad link shouldn't hide the deadlines the other links did load: show its message above them.
            if let message = entry.message {
                if upcoming.isEmpty {
                    Text(message).font(WidgetStyle.message).foregroundStyle(.secondary).layoutPriority(1)
                } else {
                    WarningLine(message: message, line: entry.line)
                }
            } else if upcoming.isEmpty {
                Text("Nothing due").font(WidgetStyle.rowTitle).foregroundStyle(.secondary)
            }
            if !upcoming.isEmpty {
                ForEach(upcoming.dropFirst(offset).prefix(limit)) { d in
                    // Medium/Large: tapping opens it in Moodle or Canvas (small widgets open the app).
                    if !small, let url = d.pageURL {
                        Link(destination: url) { row(d, threeLine: threeLine) }.buttonStyle(.plain)
                    } else {
                        row(d, threeLine: threeLine)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // Colour key: bar and course = Moodle (indigo) or Canvas (brown), date colour = how soon it is due.
    private func row(_ d: Deadline, threeLine: Bool) -> some View {
        HStack(alignment: .top, spacing: 7) {
            RoundedRectangle(cornerRadius: 1.5).fill(d.site.kind.color).frame(width: 3)
            VStack(alignment: .leading, spacing: 2) {
                Text(d.displayTitle).font(WidgetStyle.rowTitle).lineLimit(1)
                HStack(spacing: 4) {
                    Text(dateText(d.date, weekday: !small, time: !d.allDay, now: entry.date))
                        .foregroundStyle(dateColor(d.date, now: entry.date))
                        .lineLimit(1)
                        .layoutPriority(1)
                    if !small, let course = d.course {
                        Text("·").foregroundStyle(.tertiary)
                        Text(course).foregroundStyle(d.site.kind.color).lineLimit(1)
                    }
                }
                if threeLine {
                    // Small has room for the course on its own line.
                    Text(d.course ?? d.date.formatted(.relative(presentation: .named)))
                        .foregroundStyle(d.course == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(d.site.kind.color))
                        .lineLimit(1)
                }
            }
            .font(WidgetStyle.small)
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Internship openings widget

struct OpeningsEntry: TimelineEntry {
    let date: Date
    let openings: [Opening]
    let message: String?
    var line: [String] = []   // the message for one line: see `warningLine`
    var keyword: String? = nil   // the widget's own filter, for starred roles that have left the list
}

struct OpeningsView: View {
    @Environment(\.widgetFamily) private var envFamily
    var interestsOverride: Set<ItemKind>? = nil    // test gallery: every role type, whatever Settings says (first, for init order)
    let entry: OpeningsEntry
    var familyOverride: WidgetFamily? = nil   // test gallery: draw a given size
    var pageOverride: Int? = nil              // test gallery: show a given page (999 = last)
    var filterOverride: ItemKind?? = nil      // test gallery: .some(nil) = "All roles"
    var starredOnlyOverride: Bool? = nil      // test gallery: force the All / Starred tab

    private var family: WidgetFamily { familyOverride ?? envFamily }
    private var small: Bool { family == .systemSmall }
    var roles = RoleStore()   // the app's starred / hidden / applied roles (shared store); tests pass an empty one

    private var interests: Set<ItemKind> { interestsOverride ?? Interests.selected }
    /// A filter left on a type you've since switched off in Settings falls back to all roles.
    private var filter: ItemKind? {
        let f = filterOverride ?? currentOpeningFilter(stateKey)
        return f.flatMap { interests.contains($0) ? $0 : nil }
    }
    private var starredOnly: Bool { starredOnlyOverride ?? currentStarredOnly(stateKey) }
    private var stateKey: String { widgetStateKey("InternshipOpenings", family) }
    /// Hidden and applied roles left out; newest first, roles with no posting date at the end. Starred only: roles that
    /// have left the list come last. Not private: the tests check the order.
    var shown: [Opening] {
        let interests = interests   // read the shared setting once, not per role
        func visible(_ o: Opening) -> Bool {
            guard !roles.hidden.contains(o.id), roles.applied[o.id] == nil, !starredOnly || roles.starred.contains(o.id) else { return false }
            let kind = o.kind   // worked out from the role's words each time it's asked for
            return interests.contains(kind)   // only the role types chosen in the app's Settings
                && (filter == nil || kind == filter)
                // Only roles posted in the last week (starred: all). Spring weeks open months ahead, so every open one shows.
                && (starredOnly || kind == .spring || o.isRecent(now: entry.date))
        }
        let departed = starredOnly ? roles.departedStars(from: entry.openings).filter { $0.matches(keyword: entry.keyword) && visible($0) } : []
        let today = Calendar.current.startOfDay(for: entry.date)
        return entry.openings.filter(visible).enumerated()
            .sorted { a, b in
                let (pa, pb) = (a.element.postedDay(today: today) ?? .distantPast, b.element.postedDay(today: today) ?? .distantPast)
                return pa != pb ? pa > pb : a.offset < b.offset
            }
            .map(\.element) + departed
    }

    var body: some View {
        GeometryReader { geo in
            let fit = rowFit(height: geo.size.height, family: family, warning: entry.message != nil)
            content(limit: fit.limit, threeLine: fit.threeLine)
        }
        .padding(.top, WidgetStyle.topInset)
    }

    private func content(limit: Int, threeLine: Bool) -> some View {
        let shown = self.shown   // filtered and sorted once per draw, not at each of its uses below
        let offset = scrollOffset(kind: stateKey, count: shown.count, limit: limit,
                                  override: pageOverride.map { $0 * limit })
        return VStack(alignment: .leading, spacing: 6) {
            if let message = entry.message, entry.openings.isEmpty {
                Label("Openings", systemImage: "briefcase.fill").font(WidgetStyle.header)
                Text(message).font(WidgetStyle.message).foregroundStyle(.secondary)
            } else {
                ViewThatFits(in: .horizontal) {
                    if !small && !shown.isEmpty { header(offset: offset, count: shown.count, limit: limit, counter: true) }
                    header(offset: offset, count: shown.count, limit: limit, counter: false)
                }
                .padding(.bottom, 2)
                // Offline: the saved copy is listed below, with how old it is.
                if let message = entry.message {
                    WarningLine(message: message, line: entry.line)
                }
                if shown.isEmpty {
                    Text(starredOnly ? "No starred roles\(filter.map { " in \($0.rawValue)" } ?? "")"
                         : interests.isEmpty ? "Choose role types in Mercury's Settings" : filter == nil ? "No roles posted this week"
                         : filter == .spring ? "No open spring weeks" : "No new roles in \(filter!.rawValue) this week")
                        .font(WidgetStyle.rowTitle).foregroundStyle(.secondary)
                }
                ForEach(shown.dropFirst(offset).prefix(limit), id: \.rowID) { o in
                    // Medium/Large: tapping a role opens its application page (small widgets open the app).
                    if !small, let url = o.applyURL {
                        Link(destination: url) { row(o, threeLine: threeLine) }
                            .buttonStyle(.plain)   // keep the row's own colours instead of link blue
                    } else {
                        row(o, threeLine: threeLine)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    func header(offset: Int, count: Int, limit: Int, counter: Bool) -> some View {
        HStack(spacing: small ? 4 : 6) {
            FilterButton(current: filter, widget: stateKey, compact: small)
                .frame(maxWidth: small ? .infinity : nil, alignment: .leading)   // no Spacer: its gap would leave "Hardware" no room to spare
            if !small { Spacer(minLength: 4) }
            if counter { PageCounter(offset: offset, count: count, limit: limit) }
            if count > limit {
                ScrollButtons(kind: stateKey, offset: offset, count: count, limit: limit,
                              size: headerButtonSize(family), single: small)
            }
            StarredToggle(starredOnly: starredOnly, widget: stateKey, size: headerButtonSize(family))
        }
    }

    /// Right-hand end of a row's first line: the type or, when the filter already says that, the posting date
    /// (unless the second line has it). Not private: tested.
    func tag(_ o: Opening) -> String? {
        if filter == nil { return o.kind.rawValue }
        guard o.closes != nil else { return nil }
        return o.postedDay(today: Calendar.current.startOfDay(for: entry.date)).map { "Posted " + dateText($0, now: entry.date) }
    }

    // Colour key: side bar + tag = type of role, date colour = how soon it closes. Not private: tested.
    func row(_ o: Opening, threeLine: Bool) -> some View {
        HStack(alignment: .top, spacing: 7) {
            RoundedRectangle(cornerRadius: 1.5).fill(o.kind.color).frame(width: 3)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    if roles.starred.contains(o.id) {
                        Image(systemName: "star.fill").font(.system(size: 10)).foregroundStyle(.yellow)
                            .accessibilityLabel("Starred")
                    }
                    if o.isNew(now: entry.date) { NewBadge(size: 8) }
                    Text(o.displayFirm).font(WidgetStyle.rowTitle).lineLimit(1).layoutPriority(1)
                    if !small || threeLine, let place = o.shortLocation {   // Small's two-line rows leave the room to the company name
                        Text("| \(place)").foregroundStyle(.secondary).lineLimit(1)   // location gives way first
                            .accessibilityLabel(place)
                    }
                    if !small {
                        Spacer(minLength: 4)   // also without a tag: it keeps the whole row clickable
                        if let tag = tag(o) { Text(tag).foregroundStyle(.secondary).fixedSize() }   // never squeezed by a long firm name; the bar carries the colour; pale type colours were unreadable as text
                    }
                }
                if threeLine {
                    if hasRole(o) { roleText(o) }
                    dateLabel(o)
                } else if small {
                    ViewThatFits(in: .horizontal) {
                        if hasRole(o) {
                            HStack(spacing: 4) {
                                dateLabel(o, short: true).fixedSize()   // the role name gives way, never the date
                                Text("·").foregroundStyle(.tertiary)
                                roleText(o).frame(idealWidth: 20, maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        dateLabel(o, short: true)   // under 20 pt left for the role name: only half a letter would show
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(spoken(o))
                } else {
                    HStack(spacing: 4) {
                        if hasRole(o) {
                            roleText(o)
                            Text("·").foregroundStyle(.tertiary)
                        }
                        dateLabel(o).layoutPriority(1)
                    }
                }
            }
            .font(WidgetStyle.small)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func hasRole(_ o: Opening) -> Bool { !o.role.trimmingCharacters(in: .whitespaces).isEmpty }

    private func roleText(_ o: Opening) -> some View {
        Text(o.role).foregroundStyle(.secondary).lineLimit(1)
    }

    /// What VoiceOver reads for the second line of Small's two-line rows, which leave some of it out. Not private: tested.
    func spoken(_ o: Opening) -> String {
        [o.shortLocation, hasRole(o) ? o.role : nil, o.kind.rawValue, dateWords(o)].compactMap { $0 }.joined(separator: ", ")
    }

    /// "Closes 19 Feb 2027"; `short`: "By 19 Feb", with the year only from 11 months away, as for "Posted 30 Dec". Not private: tested.
    func dateWords(_ o: Opening, short: Bool = false) -> String {
        let now = entry.date, cal = Calendar.current
        if short, let closes = o.closes, daysUntil(closes, now: now) >= 0 {
            let near = closes < cal.date(byAdding: .month, value: 11, to: cal.startOfDay(for: now))!
            return "By " + dateText(closes, now: near ? closes : now)   // seen from its own year, a date has no year
        }
        return o.closes.map { (daysUntil($0, now: now) < 0 ? "Closed " : "Closes ") + dateText($0, now: now) }
            ?? o.posted.map { posted in
                let near = posted > cal.date(byAdding: .month, value: -11, to: cal.startOfDay(for: now))!
                return "Posted " + dateText(posted, now: short && near ? posted : now)
            }
            ?? "Rolling"
    }

    private func dateLabel(_ o: Opening, short: Bool = false) -> some View {
        Text(dateWords(o, short: short))
            .foregroundStyle(o.closes.map { dateColor($0, now: entry.date, dateOnly: true) } ?? .secondary)
            .lineLimit(1)
    }
}

/// Green "NEW" capsule on roles posted today or yesterday (`Opening.isNew`), in the widget and the app.
struct NewBadge: View {
    let size: CGFloat
    var body: some View {
        Text("NEW")
            .font(.system(size: size, weight: .heavy))
            .foregroundStyle(.white)
            .padding(.horizontal, size * 0.4).padding(.vertical, 1)
            .background(Capsule().fill(Color(hex: 0x15803D)))   // dark enough for white text
            .fixedSize()
            .accessibilityLabel("Posted today or yesterday")
    }
}
