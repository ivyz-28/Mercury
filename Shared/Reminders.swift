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
    /// macOS keeps up to 64 pending notifications per app; leave room.
    static let limit = 50

    struct Plan: Equatable {
        let id: String       // "deadline.<Deadline.id>": stable, so rescheduling replaces rather than adds
        let fireDate: Date
        let title: String
        let body: String
    }

    /// The reminders to have pending: unsubmitted deadlines whose reminder time is still ahead, soonest first.
    static func plan(_ deadlines: [Deadline], submitted: Set<String>, lead: Int, now: Date) -> [Plan] {
        guard lead > 0 else { return [] }
        let due = choices.first { $0.seconds == lead }?.due ?? "soon"
        return deadlines
            .filter { !submitted.contains($0.id) && $0.isDeadline }
            .map { d in Plan(id: prefix + d.id, fireDate: d.date.addingTimeInterval(-Double(lead)),
                             title: "Due \(due): \(d.displayTitle)",
                             body: [d.course, dateText(d.date, weekday: true, time: !d.allDay, now: now)].compactMap { $0 }.joined(separator: " · ")) }
            .filter { $0.fireDate > now }
            .sorted { $0.fireDate < $1.fireDate }
            .prefix(limit).map { $0 }
    }

    /// Replaces every pending deadline reminder with `plan(...)`. Asks for permission the first time.
    static func schedule(_ deadlines: [Deadline], submitted: Set<String>, lead: Int) async {
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(prefix) }
        center.removePendingNotificationRequests(withIdentifiers: pending)
        let plans = plan(deadlines, submitted: submitted, lead: lead, now: .now)
        guard !plans.isEmpty, (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return }
        for p in plans {
            let content = UNMutableNotificationContent()
            content.title = p.title
            content.body = p.body
            content.sound = .default
            let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: p.fireDate)
            try? await center.add(UNNotificationRequest(identifier: p.id, content: content,
                                                        trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)))
        }
    }
}
