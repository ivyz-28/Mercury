import Foundation
import Security
import Observation
import WidgetKit

/// Storage shared by the app and its widgets.
enum SharedStore {
    /// Team-ID-prefixed App Group. On macOS this works with a free Personal Team (no provisioning profile).
    /// Read from this app's own signed entitlements, so it always matches whoever's Team signed the build.
    static let groupID: String = {
        #if os(macOS)
        if let task = SecTaskCreateFromSelf(nil),
           let groups = SecTaskCopyValueForEntitlement(task, "com.apple.security.application-groups" as CFString, nil) as? [String],
           let group = groups.first(where: { $0.hasSuffix(".moodledeadlines") }) ?? groups.first {
            return group
        }
        #endif
        return "M5ZGJBU6CS.moodledeadlines"   // unsigned builds and previews
    }()

    static var defaults: UserDefaults {
        #if os(macOS)
        UserDefaults(suiteName: groupID) ?? .standard
        #else
        // shortcut: iPhone App Groups need a paid developer account; until then iPhone widgets ignore stars, hides and the chosen role types.
        .standard
        #endif
    }
}

/// A role you marked as applied. Saved as a snapshot so it stays listed after it leaves the feed.
struct AppliedRole: Codable, Identifiable {
    let id: String          // Opening.id
    let firm: String
    let role: String
    let kind: String        // ItemKind raw value
    var location: String? = nil
    let appliedOn: Date
}

/// Your starred, hidden and applied roles, saved on this device in the shared store so the widgets follow them.
@Observable
final class RoleStore {
    private(set) var starred: Set<String>
    private(set) var hidden: Set<String>
    private(set) var applied: [String: AppliedRole]
    private(set) var submitted: Set<String>   // Deadline.id values (Moodle or Canvas) you ticked as submitted

    private let defaults: UserDefaults

    init(defaults: UserDefaults = SharedStore.defaults) {
        self.defaults = defaults
        // One-time move of anything saved before the shared store existed.
        for key in ["roles.starred", "roles.hidden", "roles.applied"]
        where defaults.object(forKey: key) == nil && defaults !== UserDefaults.standard {
            if let old = UserDefaults.standard.data(forKey: key) { defaults.set(old, forKey: key) }
        }
        starred = Self.load(Set<String>.self, "roles.starred", defaults) ?? []
        hidden = Self.load(Set<String>.self, "roles.hidden", defaults) ?? []
        applied = Self.load([String: AppliedRole].self, "roles.applied", defaults) ?? [:]
        submitted = Self.load(Set<String>.self, "moodle.submitted", defaults) ?? []
    }

    func toggleStar(_ id: String) {
        if starred.remove(id) == nil { starred.insert(id) }
        save(starred, "roles.starred")
    }

    func setHidden(_ id: String, _ isHidden: Bool) {
        if isHidden { hidden.insert(id) } else { hidden.remove(id) }
        save(hidden, "roles.hidden")
    }

    func toggleApplied(_ o: Opening) {
        if applied.removeValue(forKey: o.id) == nil {
            applied[o.id] = AppliedRole(id: o.id, firm: o.firm, role: o.role, kind: o.kind.rawValue, location: o.location, appliedOn: .now)
        }
        save(applied, "roles.applied")
    }

    func toggleSubmitted(_ id: String) {
        if submitted.remove(id) == nil { submitted.insert(id) }
        save(submitted, "moodle.submitted")
    }

    /// Un-apply a role that may no longer be in the feed.
    func removeApplied(_ id: String) {
        applied.removeValue(forKey: id)
        save(applied, "roles.applied")
    }

    private func save<T: Encodable>(_ value: T, _ key: String) {
        defaults.set(try? JSONEncoder().encode(value), forKey: key)
        WidgetCenter.shared.reloadAllTimelines()   // redraw widgets with the change
    }

    private static func load<T: Decodable>(_ type: T.Type, _ key: String, _ defaults: UserDefaults) -> T? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }
}
