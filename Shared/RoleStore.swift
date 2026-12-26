import Foundation
import Security
import Observation
import WidgetKit

/// Storage shared by the app and its widgets.
enum SharedStore {
    /// Team-ID-prefixed App Group. On macOS this works with a free Personal Team (no provisioning profile).
    /// Read from this app's own signed entitlements, so it always matches whoever's Team signed the build.
    static let groupID: String = {
        #if DEBUG
        if NSClassFromString("XCTestCase") != nil { return "mercury.tests.shared" }   // tests never open your saved settings
        #endif
        #if os(macOS)
        if let task = SecTaskCreateFromSelf(nil),
           let groups = SecTaskCopyValueForEntitlement(task, "com.apple.security.application-groups" as CFString, nil) as? [String],
           let group = groups.first(where: { $0.hasSuffix(".moodledeadlines") }) ?? groups.first {
            return group
        }
        #endif
        return "M5ZGJBU6CS.moodledeadlines"   // unsigned builds and previews
    }()

    /// Keys of the course calendar links and the openings feed link, set in the app's Settings.
    /// Kept here so a widget left blank uses them without pasting them again.
    static let calendarKey = "moodleURL", feedKey = "feedURL"

    /// The widget's own link if it has one, else the app's.
    static func link(_ own: String?, or key: String) -> String? {
        let own = own?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return own.isEmpty ? defaults.string(forKey: key) : own
    }

    /// One-time move of the links from the app's own settings (where the widgets can't read them).
    static func moveLinksToGroup() {
        for key in [calendarKey, feedKey] where defaults.string(forKey: key) == nil && defaults !== UserDefaults.standard {
            if let old = UserDefaults.standard.string(forKey: key) { defaults.set(old, forKey: key) }
        }
    }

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
    var id: String          // Opening.id
    let firm: String
    let role: String
    let kind: String        // ItemKind raw value
    var location: String? = nil
    let appliedOn: Date
    // Optional, so applications saved before stages existed still load (as "Applied", no notes).
    // Saved as text, not a Stage: a stage this build doesn't know (added by a newer one) is kept, not lost on save.
    var stage: String? = nil
    var notes: String? = nil
    var url: String? = nil  // the application page, so it still opens after the role leaves the feed
    var stageChanges: [StageChange]? = nil   // oldest first; none for stages set before build 48, whose dates nobody knows

    var appointments: [Appointment]? = nil   // interviews and online tests, soonest first; kept when the role leaves the feed

    struct Appointment: Codable, Equatable, Identifiable {
        static let kinds = [Stage.onlineTest, .interview]
        var id = UUID()
        let kind: String        // a Stage raw value
        var date: Date          // a moment, not a clock time: after moving time zone it shows at the new local time
        var icon: String { (Stage(rawValue: kind) ?? .interview).icon }
    }

    /// Stages as text for the same reason as `stage`.
    struct StageChange: Codable, Equatable {
        let from: String
        let to: String
        let date: Date
    }

    /// Where an application has got to.
    enum Stage: String, Codable, CaseIterable, Identifiable {
        case applied = "Applied", onlineTest = "Online test", interview = "Interview", offer = "Offer"
        case rejected = "Rejected", withdrawn = "Withdrawn"
        var id: String { rawValue }
        /// Nothing more to do for it.
        var isClosed: Bool { self == .rejected || self == .withdrawn }
        /// The Applied tab's sections: furthest along first, closed applications last.
        static let listOrder: [Stage] = [.offer, .interview, .onlineTest, .applied, .rejected, .withdrawn]
        var icon: String {
            switch self {
            case .applied: "paperplane.fill"
            case .onlineTest: "doc.text.magnifyingglass"
            case .interview: "person.2.fill"
            case .offer: "star.circle.fill"
            case .rejected: "xmark.circle"
            case .withdrawn: "arrow.uturn.backward.circle"
            }
        }
    }

    var currentStage: Stage { stage.flatMap(Stage.init(rawValue:)) ?? .applied }

    /// When it reached the stage it's at now. nil if that was never recorded (or an older Mercury changed it since).
    var stageSince: Date? { stageChanges?.last.flatMap { $0.to == stage ? $0.date : nil } }

    /// Moves it to `new` and notes when. Going straight back on the same day undoes a wrong click, so the date it
    /// really reached that stage isn't lost.
    mutating func move(to new: Stage, now: Date = .now) {
        let old = stage ?? Stage.applied.rawValue
        guard new.rawValue != old else { return }
        var changes = stageChanges ?? []
        if let last = changes.last, last.to == old, last.from == new.rawValue, Calendar.current.isDate(last.date, inSameDayAs: now) {
            changes.removeLast()
        } else {
            changes.append(StageChange(from: old, to: new.rawValue, date: now))
        }
        stage = new.rawValue
        stageChanges = changes.isEmpty ? nil : changes
    }
}

/// Everything you've marked in Mercury, as the file Settings → Back up saves. A fixed list of fields, never a copy of
/// the settings: calendar links are private, and nothing here is made from one (a coursework ID is the event's own
/// ID, e.g. "123@moodle.example.ac.uk").
struct Backup: Codable {
    static let currentVersion = 2   // raise it when an older Mercury couldn't read all of the file (2: build 48, stage, interview and test dates)

    var app = "Mercury"
    var formatVersion = Backup.currentVersion
    var savedOn = Date.now
    let starred: Set<String>
    let starredRoles: [String: Opening]
    let hidden: Set<String>
    let applied: [String: AppliedRole]
    let submitted: Set<String>

    /// e.g. "12 starred, 5 hidden, 3 applied and 8 submitted"
    var summary: String { "\(starred.count) starred, \(hidden.count) hidden, \(applied.count) applied and \(submitted.count) submitted" }

    enum Problem: LocalizedError {
        case notABackup, newer, damaged
        var errorDescription: String? {
            switch self {
            case .notABackup: "This isn't a Mercury backup, or the file is damaged."
            case .newer: "This backup was made by a newer version of Mercury. Update Mercury, then try again."
            case .damaged: "This backup is damaged."
            }
        }
    }

    /// Checks the whole file, strictly: one unreadable entry refuses it, so a restore never drops part of your data.
    init(reading data: Data) throws {
        struct Header: Decodable { let app: String; let formatVersion: Int }
        guard let header = try? JSONDecoder().decode(Header.self, from: data), header.app == "Mercury" else { throw Problem.notABackup }
        guard header.formatVersion <= Self.currentVersion else { throw Problem.newer }
        guard let backup = try? JSONDecoder().decode(Backup.self, from: data),
              backup.applied.allSatisfy({ $0.key == $0.value.id }),
              backup.starredRoles.allSatisfy({ $0.key == $0.value.id && backup.starred.contains($0.key) }) else { throw Problem.damaged }
        self = backup
    }

    init(starred: Set<String>, starredRoles: [String: Opening], hidden: Set<String>, applied: [String: AppliedRole], submitted: Set<String>) {
        (self.starred, self.starredRoles, self.hidden, self.applied, self.submitted) = (starred, starredRoles, hidden, applied, submitted)
    }

    /// Read back before it's handed over: a file Restore would refuse must fail now, while the data is still here.
    func fileData() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(self)
        _ = try Backup(reading: data)
        return data
    }
}

/// Your starred, hidden and applied roles, saved on this device in the shared store so the widgets follow them.
@Observable
final class RoleStore {
    private(set) var starred: Set<String>
    /// Each starred role as the list last showed it, so it stays under Starred after it leaves the list.
    private(set) var starredRoles: [String: Opening]
    private(set) var hidden: Set<String>
    private(set) var applied: [String: AppliedRole]
    private(set) var submitted: Set<String>   // Deadline.id values (Moodle or Canvas) you ticked as submitted

    private let defaults: UserDefaults

    /// `moveFrom`: the app passes its own old settings, to move anything saved before the shared store existed.
    /// Widgets and the test-data store pass nothing, so they never pick up (or copy) the real data.
    init(defaults: UserDefaults = SharedStore.defaults, moveFrom old: UserDefaults? = nil) {
        self.defaults = defaults
        for key in ["roles.starred", "roles.hidden", "roles.applied"] where defaults.object(forKey: key) == nil {
            if let data = old?.data(forKey: key) { defaults.set(data, forKey: key) }
        }
        let stars = Self.load(Set<String>.self, "roles.starred", defaults) ?? []
        starred = stars
        // Only for roles still starred: build 44 can unstar one without knowing about its details.
        starredRoles = Self.loadEntries(Opening.self, "roles.starredDetails", defaults).filter { stars.contains($0.key) }
        hidden = Self.load(Set<String>.self, "roles.hidden", defaults) ?? []
        applied = Self.loadEntries(AppliedRole.self, "roles.applied", defaults)
        submitted = Self.load(Set<String>.self, "moodle.submitted", defaults) ?? []
        // Build 34: coursework IDs dropped the "|<start time>" suffix (they're the calendar's UID now).
        // Keep the old ID too: recurring events still use it.
        if !defaults.bool(forKey: "ids.v2") {
            let stripped = submitted.compactMap { id in id.lastIndex(of: "|").map { String(id[..<$0]) } }
            if !stripped.isEmpty { submitted.formUnion(stripped); save(submitted, "moodle.submitted") }
            defaults.set(true, forKey: "ids.v2")
        }
    }

    /// Build 34: role IDs no longer include the closing date. Moves stars, hides and applied ticks saved under a
    /// role's old ID onto its new one. Needs the feed, so the app calls it after each load.
    func migrate(_ openings: [Opening]) {
        var changed = false
        for o in openings where o.legacyID != o.id {
            if starred.remove(o.legacyID) != nil { starred.insert(o.id); changed = true }
            if hidden.remove(o.legacyID) != nil { hidden.insert(o.id); changed = true }
            // Never over a record already saved under the new ID: that one is newer (a later stage, newer notes).
            if applied[o.id] == nil, var a = applied.removeValue(forKey: o.legacyID) {
                a.id = o.id
                a.url = a.url ?? o.url
                applied[o.id] = a
                changed = true
            }
        }
        guard changed else { return }
        save(starred, "roles.starred")
        save(hidden, "roles.hidden")
        save(applied, "roles.applied", redraw: "InternshipOpenings")
    }

    func toggleStar(_ o: Opening) {
        if starred.remove(o.id) == nil {
            starred.insert(o.id)
            starredRoles[o.id] = o
        } else {
            starredRoles[o.id] = nil
        }
        save(starredRoles, "roles.starredDetails")
        save(starred, "roles.starred", redraw: "InternshipOpenings")
    }

    /// Keeps the saved details of starred roles up to date, and adds them for roles starred before build 45.
    /// Needs the feed, so the app calls it after each load.
    func saveStarredDetails(from openings: [Opening]) {
        var details = starredRoles
        var seen = Set<String>()   // a role in two cities has one star: keep the first
        for o in openings where starred.contains(o.id) && seen.insert(o.id).inserted { details[o.id] = o }
        guard details != starredRoles else { return }
        starredRoles = details
        save(details, "roles.starredDetails")   // still in the list, so the widget shows it already
    }

    /// Starred roles that are no longer in `openings`, by name.
    func departedStars(from openings: [Opening]) -> [Opening] {
        guard !starredRoles.isEmpty else { return [] }
        let listed = Set(openings.map(\.id))
        return starredRoles.values.filter { starred.contains($0.id) && !listed.contains($0.id) }.sorted { $0.id < $1.id }
    }

    func setHidden(_ id: String, _ isHidden: Bool) {
        if isHidden { hidden.insert(id) } else { hidden.remove(id) }
        save(hidden, "roles.hidden", redraw: "InternshipOpenings")
    }

    func toggleApplied(_ o: Opening) {
        if applied.removeValue(forKey: o.id) == nil {
            applied[o.id] = AppliedRole(id: o.id, firm: o.firm, role: o.role, kind: o.kind.rawValue, location: o.location,
                                        appliedOn: .now, url: o.url)
        }
        save(applied, "roles.applied", redraw: "InternshipOpenings")
    }

    func toggleSubmitted(_ id: String) {
        if submitted.remove(id) == nil { submitted.insert(id) }
        save(submitted, "moodle.submitted", redraw: "MoodleDeadlines")
    }

    /// For a reminder's button, where a second click mustn't undo the first.
    func markSubmitted(_ id: String) {
        if !submitted.contains(id) { toggleSubmitted(id) }
    }

    func setStage(_ id: String, _ stage: AppliedRole.Stage) {
        applied[id]?.move(to: stage)
        save(applied, "roles.applied")
    }

    func setAppointments(_ id: String, _ appointments: [AppliedRole.Appointment]) {
        applied[id]?.appointments = appointments.isEmpty ? nil : appointments.sorted { $0.date < $1.date }
        save(applied, "roles.applied")
    }

    func setNotes(_ id: String, _ notes: String) {
        applied[id]?.notes = notes.isEmpty ? nil : notes
        save(applied, "roles.applied")
    }

    /// Un-apply a role that may no longer be in the feed.
    func removeApplied(_ id: String) {
        applied.removeValue(forKey: id)
        save(applied, "roles.applied", redraw: "InternshipOpenings")
    }

    var backup: Backup {
        Backup(starred: starred, starredRoles: starredRoles, hidden: hidden, applied: applied, submitted: submitted)
    }

    /// Replaces everything with the backup's. All of it is encoded before anything is written, so a failure changes nothing.
    func restore(_ b: Backup) throws {
        let encoder = JSONEncoder()
        let saved = try [("roles.starredDetails", encoder.encode(b.starredRoles)), ("roles.starred", encoder.encode(b.starred)),
                         ("roles.hidden", encoder.encode(b.hidden)), ("roles.applied", encoder.encode(b.applied)),
                         ("moodle.submitted", encoder.encode(b.submitted))]
        for (key, data) in saved { defaults.set(data, forKey: key) }
        (starred, starredRoles, hidden, applied, submitted) = (b.starred, b.starredRoles, b.hidden, b.applied, b.submitted)
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// `redraw`: the kind of widget that shows this. None for stages and notes, which no widget shows, or from inside a
    /// widget's own drawing.
    private func save<T: Encodable>(_ value: T, _ key: String, redraw kind: String? = nil) {
        defaults.set(try? JSONEncoder().encode(value), forKey: key)
        if let kind { WidgetCenter.shared.reloadTimelines(ofKind: kind) }
    }

    /// Saved data this build can't read is copied aside before anything can save over it, so a newer build
    /// (or a fix) can still get it back.
    private static func load<T: Decodable>(_ type: T.Type, _ key: String, _ defaults: UserDefaults) -> T? {
        guard let data = defaults.data(forKey: key) else { return nil }
        guard let value = try? JSONDecoder().decode(T.self, from: data) else { keepUnreadable(key, defaults); return nil }
        return value
    }

    /// One by one, so an entry this build can't read doesn't take every other one with it.
    private static func loadEntries<T: Decodable>(_ type: T.Type, _ key: String, _ defaults: UserDefaults) -> [String: T] {
        let entries = load([String: Lenient<T>].self, key, defaults) ?? [:]
        let readable = entries.compactMapValues(\.value)
        if readable.count != entries.count { keepUnreadable(key, defaults) }
        return readable
    }

    // shortcut: keeps only the first unreadable copy of each key; enough while a newer build is the only cause.
    private static func keepUnreadable(_ key: String, _ defaults: UserDefaults) {
        let backup = key + ".unreadable"
        if defaults.object(forKey: backup) == nil { defaults.set(defaults.data(forKey: key), forKey: backup) }
    }
}
