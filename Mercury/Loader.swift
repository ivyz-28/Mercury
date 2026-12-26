import Observation
import SwiftUI
import WidgetKit

/// Loads the calendars and the internships list, once for every window, and keeps the deadline reminders in step.
/// It belongs to the app, not to a window: Mercury carries on in the menu bar after its window is closed, and a
/// deadline added then still gets its reminder.
@MainActor @Observable
final class Loader {
    private(set) var deadlines: [Deadline] = []
    private(set) var openings: [Opening] = []
    private(set) var filterOptions: [RoleFilters.Facet: [String]] = [:]   // worked out once per load, not per redraw
    private(set) var problems: [String] = []
    private(set) var loading = false
    private(set) var oaCompanies = OALinks.cached
    private var reloads = 0   // the newest reload wins: an older one never overwrites it
    private var loadedAt: Date?   // the last reload that finished

    /// Stars, hides, applications and submitted ticks: one copy shared by every window (⌘N), so windows never
    /// save over each other.
    private let savedStore: RoleStore
    #if DEBUG
    /// Test data gets its own stars, hides and applications (empty each time Mercury starts, shared by its windows),
    /// so trying things out never touches, or shows, your real ones.
    private static let testStore: RoleStore = {
        UserDefaults.standard.removePersistentDomain(forName: "mercury.testdata")
        return RoleStore(defaults: UserDefaults(suiteName: "mercury.testdata")!)
    }()
    private var loadedTestData = false   // what `deadlines` holds now, which lags behind the switch until the reload ends
    private var useTestData: Bool { UserDefaults.standard.bool(forKey: "debug.useTestData") }   // Developer menu in the menu bar
    var store: RoleStore { useTestData ? Self.testStore : savedStore }
    #else
    var store: RoleStore { savedStore }
    #endif

    init(_ store: RoleStore) { savedStore = store }

    private var clicks: NotificationClicks?   // kept here: the notification centre doesn't keep it

    /// Reloads every 30 minutes, with or without a window, so urgency never goes stale overnight and reminders cover
    /// new deadlines. The app calls it once, at launch.
    func keepUpToDate() {
        followChanges()
        clicks = NotificationClicks(store: savedStore)
        Task {
            // The first window loads by itself. Opened at login there's no window, so load here.
            try? await Task.sleep(for: .seconds(10))
            if loadedAt == nil && !loading { await reload() }
            while (try? await Task.sleep(for: .seconds(30 * 60))) != nil { await reload() }
        }
        #if os(macOS)
        Task {
            for await _ in NSWorkspace.shared.notificationCenter.notifications(named: NSWorkspace.didWakeNotification) {
                // shortcut: a fixed wait for Wi-Fi to reconnect; if it takes longer, the next 30-minute reload catches up.
                try? await Task.sleep(for: .seconds(15))
                await reload()
            }
        }
        #endif
    }

    /// Reschedules after every submitted tick and change to an application, with or without a window.
    /// Your real ones only: test data never sets reminders.
    private func followChanges() {
        withObservationTracking {
            _ = (savedStore.submitted, savedStore.applied)
        } onChange: {
            // Called just before the change, so wait for it to be made.
            Task { @MainActor in
                self.followChanges()
                await self.scheduleReminders()
            }
        }
    }

    /// Reminders follow the loaded deadlines, the submitted ticks, your applications and the Settings choice.
    func scheduleReminders() async {
        // Before the first load there are no deadlines to compare with, and every reminder would be removed. The load calls this.
        guard loadedAt != nil else { return }
        #if DEBUG
        if useTestData || loadedTestData { return }   // never remind about test data, and leave the real reminders in place
        #endif
        await Reminders.schedule(deadlines, applications: Array(store.applied.values), submitted: store.submitted, lead: SharedStore.defaults.integer(forKey: Reminders.key))
    }

    /// Roles to tell you about. Notes them as seen first, so a crash or a second load never repeats them.
    private func newRoles(in openings: [Opening], feed: String) -> [Opening] {
        #if DEBUG
        if loadedTestData { return [] }
        #endif
        let new = NewRoles.take(openings, feed: feed)
        guard SharedStore.defaults.bool(forKey: NewRoles.key) else { return [] }
        return NewRoles.wanted(new, store: store, interests: Interests.selected, filters: .saved)
    }

    private var linkChange: Task<Void, Never>?

    /// A link was edited in Settings: waits for typing to pause, so half-typed links don't flash errors. Owned here, so
    /// closing Settings (or having no window open) doesn't lose the change.
    func linksChanged() {
        linkChange?.cancel()
        linkChange = Task {
            guard (try? await Task.sleep(for: .seconds(1))) != nil else { return }   // cancelled: another key was pressed
            WidgetCenter.shared.reloadAllTimelines()   // widgets use the links too
            Task { await reload() }   // its own task: the next edit cancels only the wait, not a load
        }
    }

    /// For coming back to the window. Switching between apps used to download and redraw everything each time.
    func reloadIfOld() async {
        if loading || loadedAt.map({ (0..<60).contains(Date.now.timeIntervalSince($0)) }) == true { return }
        await reload()
    }

    func reload() async {
        reloads += 1
        let mine = reloads
        loading = true
        defer { if mine == reloads { loading = false } }
        let calendars = SharedStore.defaults.string(forKey: SharedStore.calendarKey)
        let feed = SharedStore.defaults.string(forKey: SharedStore.feedKey) ?? ""
        // The company lists load alongside the feeds, so they never hold up the deadlines.
        async let prep: Void = OALinks.refreshIfStale()
        let d: (events: [Deadline], message: String?, line: [String])
        let o: (openings: [Opening], message: String?, line: [String])
        var moodleMissing = calendarLinks(calendars).isEmpty, feedMissing = feed.isEmpty
        #if DEBUG
        let testData = useTestData
        if testData {
            (d, o) = (TestFixtures.appDeadlines, TestFixtures.appOpenings)
            oaCompanies = TestFixtures.prepCompanies
            (moodleMissing, feedMissing) = (false, false)
        } else {
            async let dl = loadDeadlines(urlString: calendars, deadlinesOnly: true)
            async let ol = loadOpenings(urlString: feed, keyword: nil)
            (d, o) = await (dl, ol)
        }
        #else
        async let dl = loadDeadlines(urlString: calendars, deadlinesOnly: true)
        async let ol = loadOpenings(urlString: feed, keyword: nil)
        (d, o) = await (dl, ol)
        #endif
        // A newer reload started (links changed, test data switched): these results are stale.
        guard mine == reloads else { return }
        loadedAt = .now
        #if DEBUG
        loadedTestData = testData
        #endif
        deadlines = d.events
        openings = o.openings
        filterOptions = RoleFilters.options(in: o.openings)
        store.migrate(o.openings)
        store.saveStarredDetails(from: o.openings)
        // A message means an old copy, or a list that stopped updating: neither has anything new.
        let newRoles = o.message == nil ? newRoles(in: o.openings, feed: feed) : []
        await scheduleReminders()
        await NewRoles.notify(newRoles)
        await prep
        guard mine == reloads else { return }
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
