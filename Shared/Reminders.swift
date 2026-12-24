import Foundation
import UserNotifications

/// Notifications before coursework is due, and before interviews and online tests. The app reschedules them after every
/// load, submitted tick and change to an application, so a moved date replaces its reminder and one that no longer
/// applies is cancelled.
enum Reminders {
    static let key = "reminderLead"   // seconds before the deadline; 0 = off. In the shared store, set in Settings.
    static let choices: [(name: String, seconds: Int, due: String)] = [
        ("Off", 0, ""), ("1 hour before", 3600, "in 1 hour"), ("3 hours before", 3 * 3600, "in 3 hours"),
        ("1 day before", 86400, "tomorrow"),
    ]
    private static let prefix = "deadline.", appointmentPrefix = "application."
    /// Reminders already scheduled or shown (see Plan.record), so a late one is sent once, not at every reload.
    private static let sentKey = "reminders.sent"
    /// macOS keeps up to 64 pending notifications per app; leave room.
    static let limit = 50

    struct Plan: Equatable {
        let id: String       // "deadline.<Deadline.id>" or "application.<Appointment.id>": stable, so rescheduling replaces rather than adds
        let fireDate: Date
        let title: String
        let body: String
        let record: String   // id + lead + due date: a moved due date or a new lead time counts as a new reminder
        var deadline: String? = nil   // Deadline.id, for the "Mark submitted" button
        var page: URL? = nil          // the coursework's own web page (Deadline.pageURL), never the calendar link
        var site: CourseSite? = nil   // names the button that opens `page`

        var category: String { deadline == nil ? "" : Reminders.category(page == nil ? nil : site) }
        /// Everything the buttons need, so they work before Mercury has loaded anything.
        var userInfo: [String: String] {
            var info = ["record": record]
            info["deadline"] = deadline
            info["page"] = page?.absoluteString
            return info
        }
    }

    // MARK: Buttons

    enum Action: Equatable { case markSubmitted(String), open(URL), showApp }
    static let submitButton = "submitted", openButton = "open"

    /// A button's name belongs to its category, so there's one for each site, and one for deadlines without a page.
    fileprivate static func category(_ site: CourseSite?) -> String { "deadline" + (site.map { ".\($0.rawValue)" } ?? "") }

    static var categories: Set<UNNotificationCategory> {
        Set([CourseSite.moodle, .canvas, nil].map { site in
            var actions = [UNNotificationAction(identifier: submitButton, title: "Mark submitted")]
            #if os(macOS)
            let options: UNNotificationActionOptions = []   // the web page opens by itself, without Mercury's window
            #else
            let options: UNNotificationActionOptions = .foreground   // iPhone apps can't open pages from the background
            #endif
            if let site { actions.append(UNNotificationAction(identifier: openButton, title: "Open in \(site.rawValue)", options: options)) }
            return UNNotificationCategory(identifier: category(site), actions: actions, intentIdentifiers: [])
        })
    }

    /// What a click on a notification asks for; nil when it was only dismissed.
    static func action(_ button: String, userInfo: [AnyHashable: Any]) -> Action? {
        switch button {
        case submitButton: (userInfo["deadline"] as? String).map(Action.markSubmitted)
        case openButton: (userInfo["page"] as? String).flatMap(URL.init(string:)).map(Action.open) ?? .showApp
        case UNNotificationDefaultActionIdentifier: .showApp
        default: nil
        }
    }

    /// The reminders to have pending: unsubmitted deadlines, and interviews and tests of open applications, still ahead,
    /// soonest first. One whose reminder time has already passed (added or moved inside the reminder window) fires now,
    /// unless `sent` says it already went out.
    static func plan(_ deadlines: [Deadline], applications: [AppliedRole] = [], submitted: Set<String>, lead: Int, now: Date,
                     sent: Set<String> = []) -> [Plan] {
        guard lead > 0 else { return [] }
        let due = choices.first { $0.seconds == lead }?.due ?? "soon"
        func reminder(_ id: String, _ date: Date, allDay: Bool = false, of deadline: Deadline? = nil, about: String?, title: (String) -> String) -> Plan? {
            guard date > now else { return nil }
            // An all-day deadline is due by the end of its day: count back from 9:00 that day, not from 23:59.
            let at = allDay ? Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: date)! : date
            let record = "\(id)|\(lead)|\(Int(date.timeIntervalSince1970))"
            var fire = at.addingTimeInterval(-Double(lead))
            let late = fire <= now
            if late {
                guard !sent.contains(record) else { return nil }
                fire = now
            }
            let when = allDay ? [0: "today", 1: "tomorrow"][daysUntil(date, now: fire)] ?? dateText(date, weekday: true)
                : late ? RelativeDateTimeFormatter().localizedString(for: date, relativeTo: now) : due
            return Plan(id: id, fireDate: fire, title: title(when),
                        body: [about, dateText(date, weekday: true, time: !allDay, now: now)].compactMap { $0 }.joined(separator: " · "),
                        record: record, deadline: deadline?.id, page: deadline?.pageURL, site: deadline?.site)
        }
        let coursework = deadlines.filter { !submitted.contains($0.id) && $0.isDeadline }.compactMap { d in
            reminder(prefix + d.id, d.date, allDay: d.allDay, of: d, about: d.course) { "Due \($0): \(d.displayTitle)" }
        }
        let appointments = applications.filter { !$0.currentStage.isClosed }.flatMap { a in
            (a.appointments ?? []).compactMap { e in
                reminder(appointmentPrefix + e.id.uuidString, e.date, about: a.role) { "\(e.kind) \($0): \(a.firm)" }
            }
        }
        return (coursework + appointments).sorted { $0.fireDate < $1.fireDate }.prefix(limit).map { $0 }
    }

    /// Records of reminders whose time has come and that were already handed to macOS. One may still be waiting to show
    /// (the Mac just woke up, or it was set a second ago), and `plan` won't add it again, so it must not be removed.
    static func due(_ deadlines: [Deadline], applications: [AppliedRole] = [], submitted: Set<String>, lead: Int, now: Date,
                    sent: Set<String>) -> Set<String> {
        Set(plan(deadlines, applications: applications, submitted: submitted, lead: lead, now: now).filter { $0.fireDate == now }.map(\.record)).intersection(sent)
    }

    /// Runs one at a time: a reload and a submitted tick both reschedule, and an older run finishing last could
    /// otherwise bring back a reminder the newer one removed.
    @MainActor private static var last: Task<Void, Never>?

    /// Replaces every pending reminder with `plan(...)`. Asks for permission the first time.
    @MainActor static func schedule(_ deadlines: [Deadline], applications: [AppliedRole], submitted: Set<String>, lead: Int) async {
        await inTurn { await replace(deadlines, applications: applications, submitted: submitted, lead: lead) }
    }

    /// Takes back one deadline's reminder, waiting or already shown, without needing the other deadlines.
    @MainActor static func cancel(_ deadline: String) async {
        await inTurn {
            UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [prefix + deadline])
            UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [prefix + deadline])
        }
    }

    @MainActor private static func inTurn(_ work: @escaping @MainActor () async -> Void) async {
        let previous = last
        let run = Task { @MainActor in
            await previous?.value
            await work()
        }
        last = run
        await run.value
    }

    @MainActor private static func replace(_ deadlines: [Deadline], applications: [AppliedRole], submitted: Set<String>, lead: Int) async {
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests()
            .filter { $0.identifier.hasPrefix(prefix) || $0.identifier.hasPrefix(appointmentPrefix) }
        let now = Date.now
        let defaults = SharedStore.defaults
        // Forget reminders for dates that have passed (the record ends in the due time).
        var sent = Set((defaults.stringArray(forKey: sentKey) ?? []).filter {
            $0.split(separator: "|").last.flatMap { Double($0) }.map { Date(timeIntervalSince1970: $0) > now } ?? false
        })
        let due = Self.due(deadlines, applications: applications, submitted: submitted, lead: lead, now: now, sent: sent)
        center.removePendingNotificationRequests(withIdentifiers: pending
            .filter { !due.contains($0.content.userInfo["record"] as? String ?? "") }.map(\.identifier))
        var plans = plan(deadlines, applications: applications, submitted: submitted, lead: lead, now: now, sent: sent)
        // No record yet: reminders were on in a build without records. Note the late ones as sent instead of firing
        // them all at once. Trade-off: one that build skipped (added inside the window) is not sent now either.
        if defaults.object(forKey: sentKey) == nil {
            sent.formUnion(plans.filter { $0.fireDate == now }.map(\.record))
            plans.removeAll { $0.fireDate == now }   // late ones fire at exactly `now` (see plan)
        }
        defer { defaults.set(Array(sent), forKey: sentKey) }
        guard !plans.isEmpty, (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return }
        for p in plans {
            let content = UNMutableNotificationContent()
            content.title = p.title
            content.body = p.body
            content.sound = .default
            content.userInfo = p.userInfo
            content.categoryIdentifier = p.category
            // A time from now, not a wall-clock time: it doesn't move when the Mac changes time zone or the clocks go back.
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, p.fireDate.timeIntervalSince(now)), repeats: false)
            if (try? await center.add(UNNotificationRequest(identifier: p.id, content: content, trigger: trigger))) != nil {
                sent.insert(p.record)
            }
        }
    }
}
