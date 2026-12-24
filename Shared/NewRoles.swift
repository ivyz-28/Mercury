import Foundation
import UserNotifications

/// Tells you about roles that weren't in the internships list before. The app calls it after every good load.
enum NewRoles {
    static let key = "notifyNewRoles"   // in the shared store, set in Settings; off unless chosen, like the reminders
    private static let seenKey = "roles.seen", feedKey = "roles.seenFeed"
    private static let notificationID = "newroles"

    /// The roles that were never in this list before. Notes every role as seen, whether or not you'd be told about it:
    /// so switching this on, changing role types or filters, or restoring a backup never brings up old ones, and a role that
    /// leaves the list and comes back isn't new again. The first load of a list only notes what's there.
    /// shortcut: seen roles are never forgotten (24 letters each); drop ones unseen for a year if this ever gets big.
    static func take(_ openings: [Opening], feed: String, defaults: UserDefaults = SharedStore.defaults) -> [Opening] {
        guard !openings.isEmpty else { return [] }
        let seen = Set(defaults.stringArray(forKey: seenKey) ?? [])
        var now = seen
        let new = openings.filter { let id = FeedCache.digest($0.id); now.insert(id); return !seen.contains(id) }
        if !new.isEmpty { defaults.set(Array(now), forKey: seenKey) }
        let link = FeedCache.digest(feed.trimmingCharacters(in: .whitespacesAndNewlines))
        guard defaults.string(forKey: feedKey) == link else { defaults.set(link, forKey: feedKey); return [] }
        return new
    }

    /// The ones to tell you about: not hidden, not applied for, of a type chosen in Settings, and let through by your filters.
    /// One per role, picked last: a role in two cities may pass the location filter only in the second.
    static func wanted(_ new: [Opening], store: RoleStore, interests: Set<ItemKind>, filters: RoleFilters) -> [Opening] {
        var once = Set<String>()
        return new.filter { !store.hidden.contains($0.id) && store.applied[$0.id] == nil && interests.contains($0.kind) && filters.allows($0)
            && once.insert($0.id).inserted }
    }

    /// One notification however many roles there are. `earlier`: firms (one per role) of the last one, if it's still unread.
    static func text(_ roles: [Opening], earlier: [String] = []) -> (title: String, body: String, firms: [String]) {
        let firms = roles.map(\.displayFirm) + earlier
        if firms.count == 1, let o = roles.first {
            return ("New role: \(o.displayFirm)", [o.role, o.location ?? ""].filter { !$0.isEmpty }.joined(separator: " · "), firms)
        }
        var once = Set<String>()
        let names = firms.filter { once.insert($0).inserted }
        let more = names.count - 3
        return ("\(firms.count) new roles",
                "At " + names.prefix(3).joined(separator: ", ") + (more > 0 ? " and \(more) more \(more == 1 ? "firm" : "firms")" : ""), firms)
    }

    @MainActor static func notify(_ roles: [Opening]) async {
        let center = UNUserNotificationCenter.current()
        guard !roles.isEmpty, (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return }
        // Same ID, so it replaces an unread one instead of piling up: count that one's roles in.
        let unread = await center.deliveredNotifications().first { $0.request.identifier == notificationID }
        let text = text(roles, earlier: unread?.request.content.userInfo["firms"] as? [String] ?? [])
        let content = UNMutableNotificationContent()
        (content.title, content.body, content.sound) = (text.title, text.body, .default)
        content.userInfo = ["firms": text.firms]
        try? await center.add(UNNotificationRequest(identifier: notificationID, content: content, trigger: nil))
    }
}
