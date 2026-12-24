import Foundation
import UserNotifications

/// Notifications before coursework is due. The app reschedules them after every load and every submitted tick,
/// so a moved due date replaces its reminder and a submitted one is cancelled.
enum Reminders {
    static let key = "reminderLead"   // seconds before the deadline; 0 = off. In the shared store, set in Settings.
    static let choices: [(name: String, seconds: Int, due: String)] = [
        ("Off", 0, ""), ("1 hour before", 3600, "in 1 hour"), ("3 hours before", 3 * 3600, "in 3 hours"),
        ("1 day before", 86400, "tomorrow"),
    ]
    private static let prefix = "deadline."
    /// Reminders already scheduled or shown (see Plan.record), so a late one is sent once, not at every reload.
    private static let sentKey = "reminders.sent"
    /// macOS keeps up to 64 pending notifications per app; leave room.
    static let limit = 50

    struct Plan: Equatable {
        let id: String       // "deadline.<Deadline.id>": stable, so rescheduling replaces rather than adds
        let fireDate: Date
        let title: String
        let body: String
        let record: String   // id + lead + due date: a moved due date or a new lead time counts as a new reminder
    }

    /// The reminders to have pending: unsubmitted deadlines still ahead, soonest first. One whose reminder time has
    /// already passed (added or moved inside the reminder window) fires now, unless `sent` says it already went out.
    static func plan(_ deadlines: [Deadline], submitted: Set<String>, lead: Int, now: Date, sent: Set<String> = []) -> [Plan] {
        guard lead > 0 else { return [] }
        let due = choices.first { $0.seconds == lead }?.due ?? "soon"
        return deadlines
            .filter { !submitted.contains($0.id) && $0.isDeadline && $0.date > now }
            .compactMap { d -> Plan? in
                // An all-day deadline is due by the end of its day: count back from 9:00 that day, not from 23:59.
                let at = d.allDay ? Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: d.date)! : d.date
                let record = "\(prefix)\(d.id)|\(lead)|\(Int(d.date.timeIntervalSince1970))"
                var fire = at.addingTimeInterval(-Double(lead))
                let late = fire <= now
                if late {
                    guard !sent.contains(record) else { return nil }
                    fire = now
                }
                let when = d.allDay ? [0: "today", 1: "tomorrow"][daysUntil(d.date, now: fire)] ?? dateText(d.date, weekday: true)
                    : late ? RelativeDateTimeFormatter().localizedString(for: d.date, relativeTo: now) : due
                return Plan(id: prefix + d.id, fireDate: fire, title: "Due \(when): \(d.displayTitle)",
                            body: [d.course, dateText(d.date, weekday: true, time: !d.allDay, now: now)].compactMap { $0 }.joined(separator: " · "),
                            record: record)
            }
            .sorted { $0.fireDate < $1.fireDate }
            .prefix(limit).map { $0 }
    }

    /// Records of reminders whose time has come and that were already handed to macOS. One may still be waiting to show
    /// (the Mac just woke up, or it was set a second ago), and `plan` won't add it again, so it must not be removed.
    static func due(_ deadlines: [Deadline], submitted: Set<String>, lead: Int, now: Date, sent: Set<String>) -> Set<String> {
        Set(plan(deadlines, submitted: submitted, lead: lead, now: now).filter { $0.fireDate == now }.map(\.record)).intersection(sent)
    }

    /// Runs one at a time: a reload and a submitted tick both reschedule, and an older run finishing last could
    /// otherwise bring back a reminder the newer one removed.
    @MainActor private static var last: Task<Void, Never>?

    /// Replaces every pending deadline reminder with `plan(...)`. Asks for permission the first time.
    @MainActor static func schedule(_ deadlines: [Deadline], submitted: Set<String>, lead: Int) async {
        let previous = last
        let run = Task { @MainActor in
            await previous?.value
            await replace(deadlines, submitted: submitted, lead: lead)
        }
        last = run
        await run.value
    }

    @MainActor private static func replace(_ deadlines: [Deadline], submitted: Set<String>, lead: Int) async {
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests().filter { $0.identifier.hasPrefix(prefix) }
        let now = Date.now
        let defaults = SharedStore.defaults
        // Forget reminders for deadlines that have passed (the record ends in the due time).
        var sent = Set((defaults.stringArray(forKey: sentKey) ?? []).filter {
            $0.split(separator: "|").last.flatMap { Double($0) }.map { Date(timeIntervalSince1970: $0) > now } ?? false
        })
        let due = Self.due(deadlines, submitted: submitted, lead: lead, now: now, sent: sent)
        center.removePendingNotificationRequests(withIdentifiers: pending
            .filter { !due.contains($0.content.userInfo["record"] as? String ?? "") }.map(\.identifier))
        var plans = plan(deadlines, submitted: submitted, lead: lead, now: now, sent: sent)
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
            content.userInfo = ["record": p.record]
            // A time from now, not a wall-clock time: it doesn't move when the Mac changes time zone or the clocks go back.
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, p.fireDate.timeIntervalSince(now)), repeats: false)
            if (try? await center.add(UNNotificationRequest(identifier: p.id, content: content, trigger: trigger))) != nil {
                sent.insert(p.record)
            }
        }
    }
}
