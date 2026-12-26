// Unit tests for the logic shared by the app and the widgets. The Shared folder is compiled into this test bundle,
// so the tests run without opening Mercury. Run with ⌘U in Xcode.

import SwiftUI
import WidgetKit
import XCTest

private var settingsMade = 0

private extension XCTestCase {
    /// Empty settings, never your saved data. Numbered, not random, names: macOS keeps an (empty) file in
    /// ~/Library/Preferences for each name, so every run reuses the same few.
    func freshDefaults() throws -> UserDefaults {
        settingsMade += 1
        let name = "mercury.tests.\(settingsMade)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        addTeardownBlock { defaults.removePersistentDomain(forName: name) }
        return defaults
    }
}

final class SharedStoreTests: XCTestCase {
    func testTestsNeverOpenYourSavedSettings() {
        XCTAssertEqual(SharedStore.groupID, "mercury.tests.shared")
    }
}

final class ICSTests: XCTestCase {
    private func calendar(_ events: String) -> String { "BEGIN:VCALENDAR\r\n\(events)END:VCALENDAR\r\n" }
    private func event(_ uid: String, _ summary: String, _ start: String) -> String {
        "BEGIN:VEVENT\r\nUID:\(uid)\r\nSUMMARY:\(summary)\r\nDTSTART\(start)\r\nEND:VEVENT\r\n"
    }

    func testIDIsTheUIDSoAMovedDateKeepsItsTick() {
        let before = ICS.parse(calendar(event("1@moodle", "Lab is due", ":20990110T100000Z")))
        let after = ICS.parse(calendar(event("1@moodle", "Lab is due", ":20990117T100000Z")))
        XCTAssertEqual(before.first?.id, "1@moodle")
        XCTAssertEqual(before.first?.id, after.first?.id)
    }

    func testRecurringEventsKeepOneRowPerDate() {
        let events = ICS.parse(calendar(event("w@m", "Quiz closes", ":20990110T100000Z") + event("w@m", "Quiz closes", ":20990117T100000Z")))
        XCTAssertEqual(Set(events.map(\.id)).count, 2)
    }

    /// A repeating event's ID doesn't depend on how many of its dates the export lists, so a tick never moves.
    func testRepeatingEventKeepsItsIDWhenOtherDatesComeAndGo() {
        func repeating(_ start: String) -> String {
            "BEGIN:VEVENT\r\nUID:r@m\r\nRECURRENCE-ID:\(start)\r\nSUMMARY:Quiz closes\r\nDTSTART:\(start)\r\nEND:VEVENT\r\n"
        }
        let both = ICS.parse(calendar(repeating("20990110T100000Z") + repeating("20990117T100000Z")))
        let second = ICS.parse(calendar(repeating("20990117T100000Z")))
        XCTAssertEqual(both.last?.id, second.first?.id)
    }

    func testParserEdgeCases() {
        let text = calendar("""
        BEGIN:VEVENT\r\nuid:a\r\nsummary:Lowercase keys is due\r\ndtstart:20990110T1000\r\nEND:VEVENT\r\n\
        BEGIN:VEVENT\r\nUID:b\r\nSUMMARY:Real title\r\nDTSTART;TZID=America/New_York:20990110T120000\r\n\
        BEGIN:VALARM\r\nSUMMARY:Alarm text\r\nEND:VALARM\r\nEND:VEVENT\r\n\
        BEGIN:VEVENT\r\nUID:c\r\nSUMMARY:Cancelled\r\nSTATUS:CANCELLED\r\nDTSTART:20990110T100000Z\r\nEND:VEVENT\r\n\
        BEGIN:VEVENT\r\nUID:d\r\nSUMMARY:No such day\r\nDTSTART;VALUE=DATE:20990230\r\nEND:VEVENT\r\n\
        BEGIN:VEVENT\r\nUID:e\r\nSUMMARY:Back\\\\nslash\\, and\\nline\r\nDTSTART:20990110T100000Z\r\nEND:VEVENT\r\n
        """)
        let events = Dictionary(uniqueKeysWithValues: ICS.parse(text).map { ($0.uid, $0) })
        XCTAssertEqual(Set(events.keys), ["a", "b", "e"])            // cancelled and impossible dates left out
        XCTAssertEqual(events["a"]?.title, "Lowercase keys is due")  // lowercase keys, time without seconds
        XCTAssertEqual(events["b"]?.title, "Real title")             // not the alarm's text
        XCTAssertEqual(events["b"]?.date, ICS.parseDate("20990110T170000Z"))   // New York time, not this Mac's
        XCTAssertEqual(events["e"]?.title, "Back\\nslash, and line")
    }

    func testUnreadableItemsAreCounted() {
        let text = calendar(event("a", "Good is due", ":20990110T100000Z") + event("b", "Impossible is due", ";VALUE=DATE:20990230")
                            + event("c", "Nonsense is due", ":soon") + "BEGIN:VEVENT\r\nUID:d\r\nSUMMARY:No date is due\r\nEND:VEVENT\r\n"
                            + "BEGIN:VEVENT\r\nUID:e\r\nSUMMARY:Cancelled is due\r\nSTATUS:CANCELLED\r\nEND:VEVENT\r\n")
        let r = parseDeadlines(Data(text.utf8), deadlinesOnly: true, now: .now)
        XCTAssertEqual(r.events.map(\.uid), ["a"])
        XCTAssertEqual(r.unreadable, 3)   // cancelled ones are left out on purpose
        XCTAssertNil(r.message)           // a message would make FeedCache throw the good events away
        let cutOff = "BEGIN:VCALENDAR\r\n" + event("a", "Good is due", ":20990110T100000Z") + "BEGIN:VEVENT\r\nUID:z\r\nDTSTART:2099"
        XCTAssertEqual(parseDeadlines(Data(cutOff.utf8), deadlinesOnly: true, now: .now).unreadable, 1)
        XCTAssertEqual([0, 1, 4].map(unreadableMessage), [nil, "1 calendar item couldn't be read.", "4 calendar items couldn't be read."])
    }

    func testMidnightDeadlineShowsTheNightBefore() {
        let d = ICS.parse(calendar(event("m", "Essay is due", ":20990111T000000"))).first!
        let cal = Calendar.current
        XCTAssertEqual(cal.component(.day, from: d.date), 10)
        XCTAssertEqual(d.id, "m")
        XCTAssertEqual(d.start.map { cal.component(.day, from: $0) }, 11)   // Moodle's day view still opens the right day
    }

    func testABadByteDoesNotEmptyTheCalendar() {
        var data = Data(calendar(event("x", "Caf\u{E9} quiz closes", ":20990110T100000Z")).utf8)
        data.insert(0xE9, at: data.range(of: Data(" quiz".utf8))!.lowerBound)   // a Latin-1 byte on its own
        XCTAssertEqual(parseDeadlines(data, deadlinesOnly: true, now: .now).events.count, 1)
    }

    func testFoldedLinesAndEscapes() {
        let text = "BEGIN:VCALENDAR\r\nBEGIN:VEVENT\r\nUID:f\r\nSUMMARY:Folded\r\n  title\\, done\r\nDTSTART:20990110T100000Z\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n"
        XCTAssertEqual(ICS.parse(text).first?.title, "Folded title, done")
    }

    func testAllDayDeadlinesStayOnTheirDayWhenTheClocksChange() {
        let saved = NSTimeZone.default
        NSTimeZone.default = TimeZone(identifier: "Europe/London")!
        defer { NSTimeZone.default = saved }
        for day in ["20270328", "20271031"] {   // the days the UK clocks go forward and back
            let d = ICS.parse(calendar(event("d\(day)", "Essay is due", ";VALUE=DATE:\(day)"))).first!
            let cal = Calendar.current
            XCTAssertEqual(cal.component(.hour, from: d.date), 23, day)
            XCTAssertEqual(cal.dateComponents([.year, .month, .day], from: d.date),
                           cal.dateComponents([.year, .month, .day], from: Opening.dayFormat.date(from: "\(day.prefix(4))-\(day.dropFirst(4).prefix(2))-\(day.suffix(2))")!))
        }
    }

    func testCanvasCourseFromBracketsAndNestedBracketsStayAsTyped() {
        let text = calendar(event("event-assignment-1", "Essay 1 [ENGL 101]", ":20990110T100000Z")
                            + event("event-assignment-2", "Essay [ENGL [101]]", ":20990111T100000Z"))
        let events = parseDeadlines(Data(text.utf8), deadlinesOnly: true, now: .now, site: .canvas).events
        XCTAssertEqual(events.map(\.title), ["Essay 1", "Essay [ENGL [101]]"])
        XCTAssertEqual(events.first?.course, "ENGL 101")
    }
}

final class FeedTests: XCTestCase {
    func testOneBadEntryDoesNotEmptyTheList() {
        let json = """
        [{"firm":"Good","role":"A","closes":"2099-01-01","url":"https://x"},
         {"firm":"Bad","role":"x","closes":"10/01/2027"}, {"role":"No firm"},
         {"firm":"Rolling Co","role":"R","closes":""}]
        """
        let r = parseOpenings(Data(json.utf8), keyword: nil, now: .now)
        XCTAssertNil(r.message)
        XCTAssertEqual(Set(r.openings.map(\.firm)), ["Good", "Rolling Co"])
        XCTAssertNil(r.openings.first { $0.firm == "Rolling Co" }?.closes)
    }

    /// Only the script's own run time counts: no stamp, or a fresh run that found nothing new, gives no warning.
    func testStaleListWarning() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func warning(_ json: String) -> String? { openingsWarning(updated: feedUpdated(Data(json.utf8)), problem: nil, now: now)?.message }
        func feed(hoursAgo: Double) -> String {
            let at = now.addingTimeInterval(-hoursAgo * 3600).formatted(.iso8601)
            return #"[{"firm":"A","role":"R","posted":"2020-01-01","feed_updated":"\#(at)"},{"firm":"B","role":"R"}]"#
        }
        XCTAssertNil(warning(feed(hoursAgo: 1)))
        XCTAssertNil(warning(feed(hoursAgo: 47)))
        XCTAssertTrue(warning(feed(hoursAgo: 48))?.hasPrefix("Not updated since ") == true)
        XCTAssertNil(warning(#"[{"firm":"A","role":"R","posted":"2020-01-01"}]"#))
        XCTAssertNil(warning(#"[{"firm":"A","role":"R","feed_updated":"yesterday"}]"#))
        XCTAssertNil(warning("[]"))
        XCTAssertNil(warning("<html>"))
        // The extra key changes nothing about the roles themselves.
        XCTAssertEqual(parseOpenings(Data(feed(hoursAgo: 1).utf8), keyword: nil, now: now).openings.map(\.firm), ["A", "B"])
    }

    /// A failed download used to hide that the list itself was days old. The older fact shows, and the reason stays.
    func testAFailedDownloadStillSaysTheListIsOld() throws {
        let now = Date.now, day = dateText(now.addingTimeInterval(-4 * 86400), now: now)
        let short = "Updated " + now.addingTimeInterval(-4 * 86400).formatted(.dateTime.day().month(.abbreviated))
        let broken = LoadProblem(text: "The link didn't work. Copy it again.", reason: "The list's link didn't work.", savedAt: now.addingTimeInterval(-3 * 3600))
        let old = try XCTUnwrap(openingsWarning(updated: now.addingTimeInterval(-4 * 86400), problem: broken, now: now))
        XCTAssertEqual(old.message, "Not updated since \(day). The link didn't work. Copy it again.")
        XCTAssertEqual(old.line, ["Updated \(day). The list's link didn't work.", "Updated \(day)", short])
        let stale = try XCTUnwrap(openingsWarning(updated: now.addingTimeInterval(-4 * 86400), problem: nil, now: now))
        XCTAssertEqual(stale.line, ["Updated \(day). New roles may be missing.", "Updated \(day)", short])
        for updated in [nil, now.addingTimeInterval(-3600)] {   // no stamp, or a fresh list: the saved copy's age
            let w = try XCTUnwrap(openingsWarning(updated: updated, problem: broken, now: now))
            XCTAssertEqual(w.message, broken.message)
            XCTAssertEqual(w.line.count, 2)
            XCTAssertEqual(w.line[0], w.line[1] + ". The list's link didn't work.")
            XCTAssertEqual(w.line[1], "Updated 3 hr ago")
        }
        XCTAssertNil(openingsWarning(updated: now, problem: nil, now: now))
    }

    func testCalendarWarnings() throws {
        func problem(_ site: String, hoursAgo: Double?) -> LoadProblem {
            LoadProblem(text: "Couldn't reach \(site).", reason: "Couldn't reach it.", source: site, savedAt: hoursAgo.map { Date.now.addingTimeInterval(-$0 * 3600) })
        }
        XCTAssertNil(calendarWarning([], unreadable: 0))
        let one = try XCTUnwrap(calendarWarning([problem("Moodle", hoursAgo: 3)], unreadable: 0))
        XCTAssertEqual(one.message, problem("Moodle", hoursAgo: 3).message)
        XCTAssertEqual(one.line, ["Moodle updated 3 hr ago. Couldn't reach it.", "Moodle updated 3 hr ago", "Moodle · 3 hr ago", "Updated 3 hr ago"])

        let unread = try XCTUnwrap(calendarWarning([], unreadable: 3))
        XCTAssertEqual(unread.message, "3 calendar items couldn't be read.")
        XCTAssertEqual(unread.line, ["3 calendar items couldn't be read.", "3 calendar items couldn't be read", "3 items not read"])
        XCTAssertEqual(calendarWarning([], unreadable: 1)?.line.last, "1 item not read")

        // Whatever order they load in: the calendar with nothing to show first, then the oldest copy; repeats once.
        let all = [problem("Moodle", hoursAgo: 3), problem("Canvas", hoursAgo: nil), problem("Moodle", hoursAgo: 50), problem("Canvas", hoursAgo: nil)]
        for problems in [all, all.reversed()] {
            let w = try XCTUnwrap(calendarWarning(problems, unreadable: 2))
            XCTAssertTrue(w.message.hasPrefix("Couldn't reach Canvas. \(all[2].message) \(all[0].message)"), w.message)   // 50 hours is "3 days" just after midnight
            XCTAssertTrue(w.message.hasSuffix("2 calendar items couldn't be read."))
            XCTAssertEqual(w.line[0], "Couldn't reach Canvas. \(all[2].facts[0]). Moodle updated 3 hr ago. 2 calendar items couldn't be read.")
            XCTAssertEqual(Array(w.line.dropFirst()), ["Couldn't reach Canvas, +3 more", "Couldn't reach Canvas", "Canvas didn't load"])
        }
    }

    func testDateColoursReadOnAWidget() {
        // The widgets' background as measured: .fill.tertiary over white, and over the dark window colour. Then the
        // app's, behind its list and the notes in Settings.
        for (name, back) in [(.aqua, 0xF3F3F3), (.darkAqua, 0x292929), (.aqua, 0xFFFFFF), (.darkAqua, 0x1E1E1E)] as [(NSAppearance.Name, UInt32)] {
            NSAppearance(named: name)!.performAsCurrentDrawingAppearance {
                func light(_ color: Color) -> Double {
                    let c = NSColor(color).usingColorSpace(.sRGB)!
                    func f(_ v: CGFloat) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
                    return 0.2126 * f(c.redComponent) + 0.7152 * f(c.greenComponent) + 0.0722 * f(c.blueComponent) + 0.05
                }
                let dates = [1.0, 5, 20].map { ("\($0) days", dateColor(.now.addingTimeInterval($0 * 86400), now: .now)) }
                for (what, color) in dates + [("warning", weekColor), ("Urgent", urgentColor), ("Canvas", ItemKind.canvas.color)] {
                    let (a, b) = (light(color), light(Color(hex: back)))
                    XCTAssertGreaterThanOrEqual(max(a, b) / min(a, b), 4.5, "\(name.rawValue) \(String(back, radix: 16)) \(what)")
                }
            }
        }
    }

    func testCanvasBrownIsUnchangedInDarkMode() {
        NSAppearance(named: .darkAqua)!.performAsCurrentDrawingAppearance {
            // What .brown was on macOS 27. A number, not .brown: the system's own differs between macOS versions.
            XCTAssertEqual(NSColor(ItemKind.canvas.color).usingColorSpace(.sRGB), NSColor(Color(hex: 0xB78A66)).usingColorSpace(.sRGB))
        }
    }

    func testAllBadEntriesGiveAMessage() {
        XCTAssertNotNil(parseOpenings(Data(#"[{"firm":1}]"#.utf8), keyword: nil, now: .now).message)
        XCTAssertNotNil(parseOpenings(Data(#"{"firm":"x"}"#.utf8), keyword: nil, now: .now).message)
    }

    func testRoleIDIgnoresTheClosingDate() {
        let a = Opening(firm: "F", role: "R", type: nil, closes: .now, posted: nil, url: "https://x")
        let b = Opening(firm: "F", role: "R", type: nil, closes: nil, posted: nil, url: "https://x")
        XCTAssertEqual(a.id, b.id)
    }

    func testSameRoleInTwoCitiesShowsTwice() {
        let roles = ["London", "Leeds", "Leeds"].map { Opening(firm: "A", role: "R", type: nil, closes: nil, posted: nil, location: $0) }
        XCTAssertEqual(filterOpenings(roles, keyword: nil, now: .now).count, 2)
    }

    func testSearchTokens() {
        XCTAssertTrue(matchesSearch("Ernst & Young", in: "Ernst & Young Audit Intern"))
        XCTAssertTrue(matchesSearch("AI/ML", in: "Google STEP AI/ML"))
        XCTAssertTrue(matchesSearch("C++", in: "C++ Developer"))
        XCTAssertFalse(matchesSearch("C++", in: "Cambridge Intern"))
        XCTAssertFalse(matchesSearch("ai", in: "Retail trainee"))
        XCTAssertTrue(matchesSearch("zur", in: "Zürich Insurance"))
        XCTAssertTrue(matchesSearch("SWE", in: "Software Engineer Intern"))
        XCTAssertTrue(matchesSearch(".NET", in: ".NET Developer Intern"))
        XCTAssertFalse(matchesSearch(".NET", in: "Neural Networks Intern"))
        XCTAssertTrue(matchesSearch("S&P", in: "S&P Global Intern"))
        XCTAssertFalse(matchesSearch("S&P", in: "Software Platform Intern"))
        XCTAssertTrue(matchesSearch("js", in: "Node.js Developer"))
        XCTAssertTrue(matchesSearch(".NET", in: "ASP.NET Developer"))
        XCTAssertTrue(matchesSearch("net", in: "ASP.NET Developer"))
        XCTAssertTrue(matchesSearch("jpmorgan", in: "J.P. Morgan \(OALinks.normalize("J.P. Morgan"))"))
    }

    func testPostedInTheLastSevenDays() {
        func role(_ days: Int) -> Opening {
            Opening(firm: "F", role: "R", type: nil, closes: nil, posted: Calendar.current.date(byAdding: .day, value: days, to: Calendar.current.startOfDay(for: .now)))   // midnight, as in the feed
        }
        XCTAssertTrue(role(-6).isRecent(now: .now))
        XCTAssertFalse(role(-7).isRecent(now: .now))
        XCTAssertFalse(Opening(firm: "F", role: "R", type: nil, closes: nil, posted: nil).isRecent(now: .now))   // no dates
        XCTAssertTrue(Opening(firm: "F", role: "R", type: nil, closes: .now, posted: nil).isRecent(now: .now))   // hand-added
        XCTAssertTrue(role(-1).isNew(now: .now))
        XCTAssertFalse(role(-2).isNew(now: .now))
        XCTAssertFalse(Opening(firm: "F", role: "R", type: nil, closes: nil, posted: nil).isNew(now: .now))
        XCTAssertTrue(role(1).isNew(now: .now))      // the feed's UTC date can be a day ahead of the Mac's
        XCTAssertFalse(role(2).isNew(now: .now))
        XCTAssertFalse(role(2).isRecent(now: .now))
    }
}

/// Answers every request to calendar.test itself and counts them, so nothing here touches the network.
private final class StubServer: URLProtocol {
    static var hits = 0, online = true, status = 200, body = Data()
    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "calendar.test" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.hits += 1
        guard Self.online else { client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet)); return }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: Self.status, httpVersion: nil, headerFields: nil)!,
                            cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Self.body)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

final class FeedCacheTests: XCTestCase {
    private var defaults: UserDefaults!

    override func setUpWithError() throws {
        defaults = try freshDefaults()
        URLProtocol.registerClass(StubServer.self)
        (StubServer.hits, StubServer.online, StubServer.status, StubServer.body) = (0, true, 200, Data("one".utf8))
    }
    override func tearDown() {
        URLProtocol.unregisterClass(StubServer.self)
    }

    private func load(maxAge: TimeInterval) async -> (String, LoadProblem?) {
        await FeedCache.load(URL(string: "https://calendar.test/a.ics")!, maxAge: maxAge, defaults: defaults,
                             offline: LoadProblem(text: "Offline.", reason: ""), broken: LoadProblem(text: "Broken.", reason: "")) {
            (String(decoding: $0, as: UTF8.self), $0.isEmpty ? "Empty." : nil)
        }
    }

    /// Widget button taps reuse a recent copy; the app's Refresh (maxAge 0) always downloads.
    func testARecentCopyIsReusedOnlyWhenAsked() async {
        for _ in 1...3 { _ = await load(maxAge: 0) }
        XCTAssertEqual(StubServer.hits, 3)
        StubServer.body = Data("two".utf8)
        for _ in 1...3 {
            let r = await load(maxAge: 300)
            XCTAssertEqual(r.0, "one"); XCTAssertNil(r.1)
        }
        XCTAssertEqual(StubServer.hits, 3)
        let fresh = await load(maxAge: 0)
        XCTAssertEqual(fresh.0, "two")
    }

    func testAnOldCopyIsDownloadedAgainAndStillCoversAnOutage() async throws {
        _ = await load(maxAge: 300)
        let key = defaults.dictionaryRepresentation().keys.first { $0.hasPrefix("cache.") }!
        defaults.set(["data": Data("one".utf8), "at": Date.now.addingTimeInterval(-301)], forKey: key)
        StubServer.body = Data("two".utf8)
        let r = await load(maxAge: 300)
        XCTAssertEqual(r.0, "two"); XCTAssertEqual(StubServer.hits, 2)
        StubServer.online = false
        let offline = await load(maxAge: 0)
        XCTAssertEqual(offline.0, "two")
        XCTAssertTrue(offline.1?.message.hasPrefix("Last updated ") == true)
        XCTAssertTrue(offline.1?.message.hasSuffix(". Offline.") == true)
        XCTAssertLessThan(abs(try XCTUnwrap(offline.1?.savedAt).timeIntervalSinceNow), 60)
    }

    /// Nothing but a good download replaces the saved copy, and a site that's down or busy isn't called a bad link.
    func testABadDownloadKeepsTheSavedCopy() async throws {
        _ = await load(maxAge: 0)
        for (status, body, text) in [(200, "", "Empty."), (404, "x", "Broken."), (403, "x", "Broken."), (429, "x", "Offline."), (503, "x", "Offline.")] {
            (StubServer.status, StubServer.body) = (status, Data(body.utf8))
            let r = await load(maxAge: 0)
            XCTAssertEqual(r.0, "one", "\(status)")
            XCTAssertEqual(r.1?.text, text, "\(status)")
            XCTAssertNotNil(r.1?.savedAt, "\(status)")
        }
    }

    // MARK: Whole and cut-off calendars, through loadDeadlines like the app and the widget

    private let links = [("Moodle", "https://calendar.test/calendar/export_execute.php"), ("Canvas", "https://calendar.test/feeds/calendars/user_1.ics")]
    private static func event(_ n: Int) -> String {
        "BEGIN:VEVENT\r\nUID:event-assignment-\(n)\r\nSUMMARY:Lab \(n) is due\r\nDTSTART:2099011\(n)T100000Z\r\nEND:VEVENT\r\n"
    }
    private let twoEvents = "BEGIN:VCALENDAR\r\n" + event(1) + event(2)   // cut off between events
    private var calendar: String { twoEvents + Self.event(3) + "END:VCALENDAR\r\n" }
    private var cutOff: [String] {
        ["Notice: something\r\n" + twoEvents, twoEvents + "BEGIN:VEVENT\r\nUID:event-assignment-3\r\nDTSTART:2099", twoEvents, twoEvents + Self.event(3), twoEvents + Self.event(3) + "END:VCAL"]
    }

    /// Always with the test's own storage: without `defaults` it would use your saved calendars.
    private func deadlines(_ link: String, maxAge: TimeInterval = 0) async -> (events: [Deadline], message: String?, line: [String]) {
        await loadDeadlines(urlString: link, deadlinesOnly: true, maxAge: maxAge, defaults: defaults)
    }
    private func saveCopy(_ text: String, of link: String, hoursAgo: Double) -> Date {
        let at = Date.now.addingTimeInterval(-hoursAgo * 3600)
        defaults.set(["data": Data(text.utf8), "at": at], forKey: "cache." + FeedCache.digest(link))
        return at
    }
    private func savedCopy(of link: String) -> (data: Data?, at: Date?) {
        let saved = defaults.dictionary(forKey: "cache." + FeedCache.digest(link))
        return (saved?["data"] as? Data, saved?["at"] as? Date)
    }

    /// The server says 200, but the file stops part-way: the old deadlines, ticks and reminders stay, with the usual warning.
    func testACutOffCalendarKeepsTheSavedCopy() async {
        let now = ICS.parseDate("20990101T000000Z")!, ticks = RoleStore(defaults: defaults)
        ticks.markSubmitted("event-assignment-2")
        for (site, link) in links {
            StubServer.body = Data(calendar.utf8)
            let before = Reminders.plan(await deadlines(link).events, submitted: ticks.submitted, lead: 86400, now: now)
            XCTAssertEqual(before.map(\.id), ["deadline.event-assignment-1", "deadline.event-assignment-3"])
            let at = saveCopy(calendar, of: link, hoursAgo: 3)
            for body in cutOff {
                StubServer.body = Data(body.utf8)
                let r = await deadlines(link), kept = savedCopy(of: link)
                XCTAssertEqual(r.events.count, 3, body)
                XCTAssertEqual(r.message, LoadProblem(text: "Couldn't reach \(site).", reason: "", savedAt: at).message)
                XCTAssertEqual(r.line, ["\(site) updated 3 hr ago. Couldn't reach it.", "\(site) updated 3 hr ago", "\(site) · 3 hr ago", "Updated 3 hr ago"])
                XCTAssertEqual(kept.data, Data(calendar.utf8)); XCTAssertEqual(kept.at, at)
                let submitted = RoleStore(defaults: defaults).submitted
                XCTAssertEqual(submitted, ["event-assignment-2"])
                XCTAssertEqual(Reminders.plan(r.events, submitted: submitted, lead: 86400, now: now), before)
            }
        }
    }

    func testACutOffCalendarWithNoSavedCopyShowsTheError() async {
        for (site, link) in links {
            for body in cutOff {
                StubServer.body = Data(body.utf8)
                let r = await deadlines(link)
                XCTAssertTrue(r.events.isEmpty)
                XCTAssertEqual(r.message, "Couldn't reach \(site).", body)
                XCTAssertEqual(r.line, ["Couldn't reach \(site).", "Couldn't reach \(site)", "\(site) didn't load"])
                XCTAssertNil(savedCopy(of: link).data)
            }
        }
    }

    func testWholeCalendarsAreSavedHoweverTheyAreWritten() async {
        var badByte = Data(calendar.utf8)
        badByte.insert(0xE9, at: badByte.range(of: Data(" is due".utf8))!.lowerBound)
        let unix = calendar.replacingOccurrences(of: "\r\n", with: "\n")
        let whole = [calendar, unix, "\u{FEFF}" + calendar, "\r\n " + calendar + " \r\n\r\n\t", "\u{FEFF}\n" + unix + "\n \n",
                     calendar.lowercased(), String(calendar.dropLast()),
                     "<br />\n<b>Notice</b>: something<br />\n" + calendar, "<div>Debug info</div>" + calendar,   // a site that prints its own errors
                     calendar + "<!-- 0.2 s -->\n", calendar.trimmingCharacters(in: .newlines) + "\0"].map { (Data($0.utf8), 3) }
            + [(badByte, 3), (Data("BEGIN:VCALENDAR\r\nVERSION:2.0\r\nEND:VCALENDAR\r\n".utf8), 0)]   // nothing due is fine
        for (_, link) in links {
            for (body, count) in whole {
                _ = saveCopy(twoEvents, of: link, hoursAgo: 3)
                StubServer.body = body
                let r = await deadlines(link), text = String(decoding: body, as: UTF8.self)
                XCTAssertEqual(r.events.count, count, text)
                XCTAssertNil(r.message, text)
                XCTAssertEqual(savedCopy(of: link).data, body, text)
            }
        }
    }

    /// Not a calendar at all, even if it mentions one: still a problem with the link.
    func testALoginPageIsStillABadLink() async {
        for (site, link) in links {
            let at = saveCopy(calendar, of: link, hoursAgo: 3)
            for page in ["<!DOCTYPE html><title>Log in</title>", "<html>An export starts with BEGIN:VCALENDAR", "<html>\r\n" + calendar] {
                StubServer.body = Data(page.utf8)
                let r = await deadlines(link), kept = savedCopy(of: link)
                XCTAssertEqual(r.events.count, 3, page)
                XCTAssertTrue(r.message?.hasSuffix(". \(site) didn't return a calendar. Copy the link again and paste it.") == true, page)
                XCTAssertEqual(r.line.first, "\(site) updated 3 hr ago. Its link didn't work.")
                XCTAssertEqual(kept.data, Data(calendar.utf8)); XCTAssertEqual(kept.at, at)
            }
        }
    }

    /// Builds up to 54 could save a cut-off copy: a widget tap doesn't reuse it, but it's better than nothing when offline.
    func testACutOffCopyAlreadySavedIsReplacedOrShownWithAWarning() async {
        for (site, link) in links {
            StubServer.hits = 0
            _ = saveCopy(twoEvents, of: link, hoursAgo: 0)
            StubServer.online = false
            let offline = await deadlines(link, maxAge: 300)
            XCTAssertEqual(offline.events.count, 2)
            XCTAssertTrue(offline.message?.hasSuffix("Couldn't reach \(site).") == true, offline.message ?? "no warning")
            XCTAssertEqual(StubServer.hits, 1)
            (StubServer.online, StubServer.body) = (true, Data(calendar.utf8))
            for _ in 1...2 {   // downloaded once, then the whole copy is reused
                let r = await deadlines(link, maxAge: 300)
                XCTAssertEqual(r.events.count, 3); XCTAssertNil(r.message)
                XCTAssertEqual(StubServer.hits, 2)
            }
            XCTAssertEqual(savedCopy(of: link).data, Data(calendar.utf8))
        }
    }

    /// Cut-off JSON doesn't decode, so the internships list needs no check of its own. An empty list is a real answer.
    func testACutOffInternshipsListKeepsTheSavedCopy() async {
        let list = #"[{"firm":"A","role":"R"},{"firm":"B","role":"R"}]"#
        func load(_ body: String) async -> (firms: [String], problem: LoadProblem?) {
            StubServer.body = Data(body.utf8)
            let r = await FeedCache.load(URL(string: "https://calendar.test/openings.json")!, defaults: defaults, offline: LoadProblem(text: "Offline.", reason: ""),
                                         broken: LoadProblem(text: "Broken.", reason: "")) { data in
                let p = parseOpenings(data, keyword: nil, now: .now)
                return (p.openings.map(\.firm).sorted(), p.message)
            }
            return (r.0, r.1)
        }
        for (body, text) in [(list, nil), (String(list.dropLast()), "The internships list link doesn't point to a list of roles. Copy the link again and paste it in Settings."),
                             (#"[{"firm":"A","role":"R"},{"fi"#, "The internships list link doesn't point to a list of roles. Copy the link again and paste it in Settings."),
                             (#"[{"firm":1}]"#, "No roles in the internships list could be read.")] {
            let r = await load(body)
            XCTAssertEqual(r.firms, ["A", "B"], body)
            XCTAssertEqual(r.problem?.text, text, body)
        }
        let empty = await load("[]")
        XCTAssertEqual(empty.firms, []); XCTAssertNil(empty.problem)
        XCTAssertEqual(savedCopy(of: "https://calendar.test/openings.json").data, Data("[]".utf8))
    }
}

final class ClassifierTests: XCTestCase {
    private func kind(_ type: String?, role: String = "Intern", url: String? = nil) -> ItemKind {
        Opening(firm: "F", role: role, type: type, closes: nil, posted: nil, url: url).kind
    }

    func testTypes() {
        XCTAssertEqual(kind("Engineering vacation scheme"), .engineering)
        XCTAssertEqual(kind("Law vacation scheme"), .law)
        XCTAssertEqual(kind("Technology consulting"), .consulting)
        XCTAssertEqual(kind("Spring week"), .spring)
        XCTAssertEqual(kind("Data Science Internship"), .ai)
        XCTAssertEqual(kind(nil), .other)
    }

    func testDataAloneIsNotAI() {
        XCTAssertEqual(kind("Policy Intern (AI governance)"), .policy)
        XCTAssertEqual(kind("Graduate Data Analyst - Markets"), .banking)
        XCTAssertEqual(kind("Data Centre Technician"), .other)
        XCTAssertEqual(kind("Computer Vision Intern"), .ai)
        XCTAssertEqual(kind("Prompt Engineer"), .ai)
        XCTAssertEqual(kind("NLP Research Intern"), .ai)
        XCTAssertEqual(kind("Robotics Intern"), .hardware)
        XCTAssertEqual(kind("AI/ML/Data internship"), .ai)
    }

    func testReedRolesGoByTitle() {
        let reed = "https://www.reed.co.uk/jobs/1"
        XCTAssertEqual(kind("Banking internship", role: "Marketing Intern", url: reed), .marketing)
        XCTAssertEqual(kind("Law vacation scheme", role: "Vacation Scheme", url: reed), .law)       // title says nothing more
        XCTAssertEqual(kind("Hardware internship", role: "Firmware Engineer Intern", url: "https://x"), .hardware)   // not Reed
    }

    func testWholeWordsOnly() {
        XCTAssertEqual(kind("Retail trainee"), .other)   // "ai" inside a word
        XCTAssertEqual(kind("Spring Boot Developer"), .software)
    }
}

final class WidgetPagingTests: XCTestCase {
    func testPagesSnapAndStopAtTheLastPage() {
        XCTAssertEqual(scrollOffset(kind: "t", count: 10, limit: 3, override: 0), 0)
        XCTAssertEqual(scrollOffset(kind: "t", count: 10, limit: 3, override: 4), 3)
        XCTAssertEqual(scrollOffset(kind: "t", count: 10, limit: 3, override: 999), 9)
        XCTAssertEqual(scrollOffset(kind: "t", count: 0, limit: 3, override: 6), 0)
    }

    /// Heights left for the content of the 164 pt tall widgets on a Mac, with 11, 16 and 18 pt margins (macOS 27 uses 18).
    func testAWarningCostsALineNotARow() {
        for height in [138.0, 128, 124] {
            for family in [WidgetFamily.systemSmall, .systemMedium] {
                XCTAssertEqual(rowFit(height: height, family: family, warning: false).limit, 2)
                XCTAssertEqual(rowFit(height: height, family: family, warning: true).limit, 2)
            }
        }
        XCTAssertEqual(rowFit(height: 304, family: .systemLarge, warning: false).limit, 7)
        XCTAssertEqual(rowFit(height: 304, family: .systemLarge, warning: true).limit, 6)
        XCTAssertEqual(rowFit(height: 40, family: .systemMedium, warning: true).limit, 1)   // never 0: pages divide by it
    }

    private static let everyKind = Set(ItemKind.roleKinds)

    /// Where the rows' coloured bars are when the widget is drawn as macOS does (164 pt tall, 18 pt margins).
    @MainActor private func bars<V: View>(_ view: V, width: CGFloat) throws -> [Range<Int>] {
        let widget = view.padding(18).frame(width: width, height: 164).background(.black)
        let image = NSBitmapImageRep(cgImage: try XCTUnwrap(ImageRenderer(content: widget).cgImage))   // 1 pixel per point
        let coloured = (50..<164).filter { (image.colorAt(x: 19, y: $0)?.saturationComponent ?? 0) > 0.4 }   // below the header
        return coloured.filter { !coloured.contains($0 - 1) }.map { top in top..<(top...164).first { !coloured.contains($0) }! }
    }

    /// Two whole rows on Small and Medium, in both widgets, with no warning, a short one, and one far too long.
    @MainActor func testSmallAndMediumDrawTwoWholeRows() throws {
        let now = Date.now
        let openings = ["Jane Street", "A new company with a very long name", "Firm C", "Firm D"].map {
            Opening(firm: $0, role: $0 == "Jane Street" ? "FTTP" : "First-year Discovery Programme", type: "Spring week", closes: now.addingTimeInterval(16 * 86400), posted: now, location: "London, UK")
        }
        let deadlines = (1...4).map { Deadline(id: "\($0)", title: "Sheet \($0) is due", course: "Course", date: now.addingTimeInterval(Double($0) * 86400)) }
        let roles = RoleStore(defaults: try freshDefaults())
        let long = String(repeating: "A very long warning ", count: 9)
        for (message, line) in [(nil, []), ("Last updated 3 hours ago.", ["Updated 3 hr ago. Couldn't reach the list.", "Updated 3 hr ago"]), (long, [long]), (long, [])] as [(String?, [String])] {
            for (family, width) in [(WidgetFamily.systemSmall, 164.0), (.systemMedium, 344)] {
                for filter in [nil, ItemKind.spring] {
                    let widget = OpeningsView(interestsOverride: Self.everyKind, entry: OpeningsEntry(date: now, openings: openings, message: message, line: line),
                                              familyOverride: family, pageOverride: 0, filterOverride: .some(filter), starredOnlyOverride: false, roles: roles)
                    try check(try bars(widget, width: width), "openings \(family) \(line)")
                }
                let widget = DeadlinesView(entry: DeadlinesEntry(date: now, events: deadlines, message: message, line: line),
                                           familyOverride: family, pageOverride: 0, roles: roles)
                try check(try bars(widget, width: width), "deadlines \(family) \(line)")
            }
        }
        func check(_ bars: [Range<Int>], _ name: String) throws {
            XCTAssertEqual(bars.count, 2, name)
            for bar in bars { XCTAssertGreaterThanOrEqual(bar.count, 30, name) }     // a whole 32 pt bar, less its round ends
            XCTAssertLessThanOrEqual(try XCTUnwrap(bars.last).upperBound, 147, name)   // inside the bottom margin
        }
    }

    private func date(_ day: String) throws -> Date { try XCTUnwrap(Opening.dayFormat.date(from: day)) }

    /// Small, seen in the afternoon of `day`.
    @MainActor private func small(on day: String) throws -> OpeningsView {
        OpeningsView(interestsOverride: Self.everyKind, entry: OpeningsEntry(date: try date(day).addingTimeInterval(15 * 3600), openings: [], message: nil),
                     familyOverride: .systemSmall, filterOverride: .some(nil), starredOnlyOverride: false, roles: RoleStore(defaults: try freshDefaults()))
    }

    /// Small's two-line rows: "By", and the year only from 11 months away, for closing and posting dates. Closed dates keep theirs.
    @MainActor func testSmallRowDates() throws {
        func words(_ now: String, closes: String? = nil, posted: String? = nil, short: Bool = true) throws -> String {
            try small(on: now).dateWords(Opening(firm: "F", role: "R", type: nil, closes: try closes.map(date), posted: try posted.map(date)), short: short)
        }
        func text(_ day: String, year: Bool) throws -> String {
            let d = try date(day)
            return d.formatted(year ? .dateTime.day().month(.abbreviated).year() : .dateTime.day().month(.abbreviated))
        }
        for (now, closes, year) in [("2026-12-26", "2026-12-26", false), ("2026-12-26", "2027-01-03", false), ("2026-12-26", "2027-11-25", false),
                                    ("2026-12-26", "2027-11-26", true), ("2026-12-26", "2028-01-03", true), ("2026-01-10", "2026-12-15", false)] {
            XCTAssertEqual(try words(now, closes: closes, posted: now), try "By " + text(closes, year: year))
        }
        XCTAssertEqual(try words("2026-12-26", closes: "2027-01-03", short: false), try "Closes " + text("2027-01-03", year: true))   // the other rows
        XCTAssertEqual(try words("2026-12-26", closes: "2026-12-25"), try "Closed " + text("2026-12-25", year: false))
        XCTAssertEqual(try words("2027-01-02", closes: "2026-12-30"), try "Closed " + text("2026-12-30", year: true))
        XCTAssertEqual(try words("2026-12-26", posted: "2026-12-24"), try "Posted " + text("2026-12-24", year: false))
        for (posted, year) in [("2026-12-30", false), ("2026-02-03", false), ("2026-02-02", true), ("2025-12-30", true)] {
            XCTAssertEqual(try words("2027-01-02", posted: posted), try "Posted " + text(posted, year: year))
        }
        XCTAssertEqual(try words("2027-01-02", posted: "2026-12-30", short: false), try "Posted " + text("2026-12-30", year: true))   // the other rows, VoiceOver
        XCTAssertEqual(try words("2026-12-26"), "Rolling")
    }

    /// VoiceOver still gets what Small's two-line rows leave out.
    @MainActor func testSmallRowsSpeakInFull() throws {
        let widget = try small(on: "2026-12-26"), closes = try date("2027-01-03")
        let full = "Closes " + closes.formatted(.dateTime.day().month(.abbreviated).year())
        XCTAssertEqual(widget.spoken(Opening(firm: "F", role: "First-year Discovery Programme", type: "Spring week", closes: closes, posted: nil, location: "London, UK")),
                       "London, First-year Discovery Programme, \(ItemKind.spring.rawValue), \(full)")
        XCTAssertEqual(widget.spoken(Opening(firm: "F", role: " ", type: "Spring week", closes: nil, posted: nil)), "\(ItemKind.spring.rawValue), Rolling")
    }

    /// Small's two-line rows: no city, no middle dot without a role name, and the longest date fits in 128 pt.
    @MainActor func testSmallRowsLeaveOutTheCityAndAStrayDot() throws {
        let widget = try small(on: "2026-12-26")
        func width(_ firm: String, role: String = "", closes: String? = nil, posted: String? = nil, city: String? = nil, threeLine: Bool = false) throws -> CGFloat {
            let role = Opening(firm: firm, role: role, type: "Spring week", closes: try closes.map(date), posted: try posted.map(date), location: city)
            return NSHostingView(rootView: widget.row(role, threeLine: threeLine)).fittingSize.width
        }
        let long = "A company with a very long name"
        XCTAssertEqual(try width(long, posted: "2026-12-26", city: "London, UK"), try width(long, posted: "2026-12-26"))
        XCTAssertGreaterThan(try width(long, city: "London, UK", threeLine: true), try width(long, threeLine: true))
        let rolling = NSHostingView(rootView: Text("Rolling").font(WidgetStyle.small)).fittingSize.width
        XCTAssertEqual(try width("F", role: " "), rolling + 10, accuracy: 1)   // the bar and its gap are 10 pt
        XCTAssertGreaterThan(try width("F", role: "R"), rolling + 15)
        // The row draws the short date, with a role name beside it and without.
        let by = NSHostingView(rootView: Text(widget.dateWords(Opening(firm: "F", role: "", type: nil, closes: try date("2027-01-03"), posted: nil), short: true)).font(WidgetStyle.small)).fittingSize.width
        for role in ["", "R"] { XCTAssertEqual(try width("F", role: role, closes: "2027-01-03") - by, try width("F", role: role) - rolling, accuracy: 2) }
        for month in 1...12 { XCTAssertLessThanOrEqual(try width("F", posted: String(format: "2025-%02d-28", month)), 128) }
    }

    /// "Posted 1 Dec 2025", over 11 months old, leaves no room for a readable role name: the date stands alone, not beside half a letter.
    @MainActor func testSmallRowsNeverShowHalfALetter() throws {
        func drawn(_ role: String, on day: String) throws -> Data? {
            let o = Opening(firm: "F", role: role, type: "Spring week", closes: nil, posted: try date("2025-12-01"))
            return ImageRenderer(content: try small(on: day).row(o, threeLine: false).frame(width: 128, alignment: .leading)).nsImage?.tiffRepresentation
        }
        let role = "First-year Discovery Programme"
        XCTAssertEqual(try XCTUnwrap(drawn(role, on: "2026-12-26")), try drawn("", on: "2026-12-26"))
        XCTAssertNotEqual(try XCTUnwrap(drawn(role, on: "2026-01-02")), try drawn("", on: "2026-01-02"))   // a month old: no year
    }

    /// Whatever the warning, its shortest form fits Small's 128 pt, and it stays one 15 pt line.
    @MainActor func testWarningsFitTheSmallWidget() throws {
        var lines = [try XCTUnwrap(openingsWarning(updated: Date.now.addingTimeInterval(-400 * 86400), problem: nil, now: .now)).line,
                     try XCTUnwrap(calendarWarning([], unreadable: 88)).line]
        for source in ["Moodle", "Canvas", "A link"] {
            for age in [nil, 1, 59, 59 * 60, 23 * 3600, 30 * 3600, 6 * 86400, 27 * 86400, 330 * 86400, 900 * 86400] as [Double?] {
                let problem = LoadProblem(text: "Couldn't reach \(source).", reason: "Couldn't reach it.", source: source,
                                          savedAt: age.map { Date.now.addingTimeInterval(-$0) })
                lines.append(try XCTUnwrap(calendarWarning([problem], unreadable: 0)).line)
            }
        }
        var texts = lines.map { $0.last! }
        // Small also has room for which calendar is old, at any age.
        for source in ["Moodle", "Canvas"] {
            for (unit, most) in [(60.0, 59), (3600, 23), (86400, 400)] {
                for n in 1...most {
                    let facts = LoadProblem(text: "", reason: "", source: source, savedAt: Date.now.addingTimeInterval(-Double(n) * unit)).facts
                    XCTAssertTrue(facts[1].hasPrefix("\(source) · "), facts[1])
                    texts.append(facts[1])
                }
            }
        }
        for text in Set(texts) {
            let size = NSHostingView(rootView: WarningLine(message: "", line: [text])).fittingSize
            XCTAssertLessThanOrEqual(size.width, 128, text)
            XCTAssertLessThanOrEqual(size.height, 15, text)
        }
    }

    /// The single arrow on Small: every row once, then the first page again. One page has nowhere to go.
    func testTheSingleArrowGoesRound() {
        for limit in 1...3 {
            for count in 1...8 {
                var seen: [Int] = [], offset = 0
                repeat {
                    seen += (0..<count).dropFirst(offset).prefix(limit)
                    offset = scrollOffset(kind: "t", count: count, limit: limit, override: nextPage(offset: offset, count: count, limit: limit))
                } while offset != 0 && seen.count <= count
                XCTAssertEqual(seen, Array(0..<count), "\(count) rows, \(limit) a page")
            }
        }
    }

    /// Every type's name fits beside the arrow and the star in Small's 128 pt.
    @MainActor func testSmallHeaderFits() {
        for kind in [nil] + ItemKind.roleKinds.map(Optional.some) {
            let header = OpeningsView(interestsOverride: Self.everyKind, entry: OpeningsEntry(date: .now, openings: [], message: nil), familyOverride: .systemSmall,
                                      filterOverride: .some(kind), starredOnlyOverride: false).header(offset: 0, count: 9, limit: 2, counter: false)
            XCTAssertLessThanOrEqual(NSHostingView(rootView: header).fittingSize.width, 126, kind?.rawValue ?? "All")
        }
    }

    /// Newest first, whatever is starred, undated, dated in the future or closing soon; open spring weeks of any age,
    /// other roles only from the last week.
    @MainActor func testInternshipsWidgetOrder() throws {
        let now = Date.now
        func day(_ days: Int) -> String { Opening.dayFormat.string(from: Calendar.current.date(byAdding: .day, value: days, to: now)!) }
        func role(_ firm: String, _ type: String, posted: Int? = nil, closes: Int? = nil) -> [String: String] {
            var r = ["firm": firm, "role": "R", "type": type]
            r["posted"] = posted.map(day)
            r["closes"] = closes.map(day)
            return r
        }
        let feed = [role("Jane Street", "Spring week", closes: 1), role("Closed spring", "Spring week", posted: 0, closes: -1),
                    role("Old spring", "Spring week", posted: -200), role("Spring closing", "Spring week", posted: -40, closes: 2),
                    role("Future", "Software internship", posted: 10, closes: 30), role("Future rolling", "Software internship", posted: 10),
                    role("Undated rolling", "Software internship"), role("Week-old quant", "Quant internship", posted: -7, closes: 1),
                    role("Six days", "Quant internship", posted: -6), role("New spring", "Spring week", posted: -1),
                    role("Tomorrow", "Software internship", posted: 1), role("Today A", "Quant internship", posted: 0),
                    role("Today B", "Quant internship", posted: 0)]
        let openings = parseOpenings(try JSONEncoder().encode(feed), keyword: nil, now: now).openings
        let store = RoleStore(defaults: try freshDefaults())
        func shown(_ filter: ItemKind? = nil, starred: Bool = false) -> [String] {
            OpeningsView(interestsOverride: Set(ItemKind.roleKinds), entry: OpeningsEntry(date: now, openings: openings, message: nil),
                         familyOverride: .systemMedium, filterOverride: .some(filter), starredOnlyOverride: starred, roles: store).shown.map(\.firm)
        }
        // The first three count as posted today, so they keep the feed's order between them.
        let all = shown()
        XCTAssertEqual(Set(all.prefix(3)), ["Tomorrow", "Today A", "Today B"])
        XCTAssertEqual(Array(all.dropFirst(3)), ["New spring", "Six days", "Spring closing", "Old spring", "Jane Street", "Future"])
        XCTAssertEqual(shown(.spring), ["New spring", "Spring closing", "Old spring", "Jane Street"])
        XCTAssertEqual(openings.filter { $0.isNew(now: now) }.map(\.firm).sorted(), ["New spring", "Today A", "Today B", "Tomorrow"])
        for firm in ["Jane Street", "Today B"] { store.toggleStar(try XCTUnwrap(openings.first { $0.firm == firm })) }
        XCTAssertEqual(shown(), all)   // a star doesn't move a role
        XCTAssertEqual(shown(starred: true), ["Today B", "Jane Street"])
    }

    /// The type, or the posting date once the filter says the type, unless the second line already has that date.
    @MainActor func testTheTagShowsWhatTheRowDoesNot() throws {
        let now = Date.now, roles = RoleStore(defaults: try freshDefaults())
        func tag(_ filter: ItemKind?, posted: Date?, closes: Date?) -> String? {
            OpeningsView(entry: OpeningsEntry(date: now, openings: [], message: nil), filterOverride: .some(filter), roles: roles)
                .tag(Opening(firm: "F", role: "R", type: "Spring week", closes: closes, posted: posted))
        }
        let posted = now.addingTimeInterval(-3 * 86400), closes = now.addingTimeInterval(9 * 86400)
        XCTAssertEqual(tag(nil, posted: posted, closes: closes), ItemKind.spring.rawValue)
        XCTAssertEqual(tag(.spring, posted: posted, closes: closes), "Posted " + dateText(posted, now: now))
        XCTAssertNil(tag(.spring, posted: posted, closes: nil))
        XCTAssertNil(tag(.spring, posted: nil, closes: closes))
    }

    func testRowsFitAndTheArrowsShowEachOnce() {
        for family in [WidgetFamily.systemSmall, .systemMedium, .systemLarge] {
            for height in stride(from: family == .systemLarge ? 300.0 : 105, through: family == .systemLarge ? 400 : 160, by: 1) {
                for warning in [false, true] {
                    let fit = rowFit(height: height, family: family, warning: warning)
                    // Drawn heights: header and its gap 31 pt (34 on Large), rows 32 or 48, warning line 15, 6 between.
                    let row = fit.threeLine ? 48.0 : 32
                    let used = (family == .systemLarge ? 34.0 : 31) + (warning ? 21 : 0) + Double(fit.limit) * (row + 6) - 6
                    XCTAssertLessThanOrEqual(used, height, "\(family) \(height) \(warning)")
                    for count in [1, 2, 3, 7, 8, 20] {
                        var seen: [Int] = [], offset = 0
                        while true {   // what the down arrow does until it is dimmed
                            offset = scrollOffset(kind: "t", count: count, limit: fit.limit, override: offset)
                            seen += (0..<count).dropFirst(offset).prefix(fit.limit)
                            if offset + fit.limit >= count { break }
                            offset += fit.limit
                        }
                        XCTAssertEqual(seen, Array(0..<count), "\(family) \(height) \(warning)")
                    }
                }
            }
        }
    }
}

final class UrgencyTests: XCTestCase {
    func testUnder72Hours() {
        let now = Date.now
        XCTAssertTrue(isUrgent(now.addingTimeInterval(71 * 3600), now: now))
        XCTAssertFalse(isUrgent(now.addingTimeInterval(73 * 3600), now: now))
        XCTAssertFalse(isUrgent(now.addingTimeInterval(-60), now: now))
    }

    func testDateOnlyCountsUntilTheEndOfTheDay() {
        let now = Date.now
        XCTAssertTrue(isUrgent(Calendar.current.startOfDay(for: now), now: now, dateOnly: true))
    }
}

final class RoleStoreTests: XCTestCase {
    func testOldIDsMoveToNewOnes() throws {
        let defaults = try freshDefaults()
        let role = Opening(firm: "F", role: "R", type: nil, closes: Opening.dayFormat.date(from: "2099-01-01"), posted: nil, url: "https://x")
        defaults.set(try JSONEncoder().encode(Set([role.legacyID])), forKey: "roles.starred")
        defaults.set(try JSONEncoder().encode(Set(["1@m|4095000000.0"])), forKey: "moodle.submitted")
        let store = RoleStore(defaults: defaults)
        XCTAssertTrue(store.submitted.contains("1@m"))
        store.migrate([role])
        XCTAssertEqual(store.starred, [role.id])
    }

    private func applied(_ id: String, stage: String, notes: String) -> String {
        #"{"id":"\#(id)","firm":"F","role":"R","kind":"Quant","appliedOn":700000000,"stage":"\#(stage)","notes":"\#(notes)"}"#
    }

    func testMigrationNeverReplacesANewerApplication() throws {
        let defaults = try freshDefaults()
        let role = Opening(firm: "F", role: "R", type: nil, closes: Opening.dayFormat.date(from: "2099-01-01"), posted: nil, url: "https://x")
        let json = "{\"\(role.legacyID)\":\(applied(role.legacyID, stage: "Applied", notes: "old")),"
            + "\"\(role.id)\":\(applied(role.id, stage: "Offer", notes: "new"))}"
        defaults.set(Data(json.utf8), forKey: "roles.applied")
        let store = RoleStore(defaults: defaults)
        store.migrate([role])
        XCTAssertEqual(store.applied[role.id]?.currentStage, .offer)
        XCTAssertEqual(store.applied[role.id]?.notes, "new")
    }

    func testMigrationKeepsEverythingAboutAnApplication() throws {
        let defaults = try freshDefaults()
        let role = Opening(firm: "F", role: "R", type: nil, closes: Opening.dayFormat.date(from: "2099-01-01"), posted: nil, url: "https://x")
        defaults.set(Data("{\"\(role.legacyID)\":\(applied(role.legacyID, stage: "Applied", notes: "n"))}".utf8), forKey: "roles.applied")
        let store = RoleStore(defaults: defaults)
        store.setStage(role.legacyID, .rejected)
        let before = try XCTUnwrap(store.applied[role.legacyID])
        store.migrate([role])
        var after = try XCTUnwrap(store.applied[role.id])
        XCTAssertEqual(after.url, "https://x")
        (after.id, after.url) = (before.id, before.url)
        XCTAssertEqual(try JSONEncoder().encode([after]).count, try JSONEncoder().encode([before]).count)
        XCTAssertEqual(after.stageChanges, before.stageChanges)
        XCTAssertEqual(after.notes, "n")
    }

    func testAnApplicationThisBuildCantReadIsKept() throws {
        let defaults = try freshDefaults()
        // A stage from a newer build, and an entry missing its firm.
        let json = #"{"a":\#(applied("a", stage: "Assessment centre", notes: "n")),"b":{"id":"b"}}"#
        defaults.set(Data(json.utf8), forKey: "roles.applied")
        let store = RoleStore(defaults: defaults)
        XCTAssertEqual(store.applied.count, 1)
        store.toggleApplied(Opening(firm: "G", role: "R", type: nil, closes: nil, posted: nil, url: "https://g"))
        let reloaded = RoleStore(defaults: defaults)
        XCTAssertEqual(reloaded.applied["a"]?.stage, "Assessment centre")            // unknown stage survives a save
        XCTAssertEqual(reloaded.applied["G|R|https://g"]?.url, "https://g")
        XCTAssertEqual(defaults.data(forKey: "roles.applied.unreadable"), Data(json.utf8))   // the unreadable entry is kept aside
    }

    func testOnlyTheAppMovesOldSettings() throws {
        let old = try freshDefaults()
        old.set(try JSONEncoder().encode(Set(["real"])), forKey: "roles.starred")
        let test = RoleStore(defaults: try freshDefaults())
        XCTAssertTrue(test.starred.isEmpty)   // the test-data store starts empty
        let app = RoleStore(defaults: try freshDefaults(), moveFrom: old)
        XCTAssertEqual(app.starred, ["real"])
    }
}

final class StarredRoleTests: XCTestCase {
    private func store(_ defaults: UserDefaults) -> RoleStore { RoleStore(defaults: defaults) }
    private func role(_ firm: String, closes: String? = nil, posted: String? = nil, location: String? = nil) -> Opening {
        Opening(firm: firm, role: "R", type: "Quant internship", closes: closes.flatMap(Opening.dayFormat.date),
                posted: posted.flatMap(Opening.dayFormat.date), location: location, url: "https://x/\(firm)")
    }

    func testAStarredRoleKeepsItsDetailsAfterItLeavesTheList() throws {
        let defaults = try freshDefaults()
        let a = role("A", closes: "2099-01-10", posted: "2026-12-01", location: "London, UK"), b = role("B")
        store(defaults).toggleStar(a)
        let reloaded = store(defaults)
        XCTAssertTrue(reloaded.departedStars(from: [b, a]).isEmpty)      // still listed: not shown twice
        XCTAssertEqual(reloaded.departedStars(from: [b]), [a])           // link, dates, type and city all kept
        XCTAssertEqual(reloaded.departedStars(from: [b]).first?.applyURL?.absoluteString, "https://x/A")
        XCTAssertEqual(reloaded.departedStars(from: [b]).first?.kind, .quant)
        reloaded.toggleStar(a)
        XCTAssertTrue(store(defaults).departedStars(from: []).isEmpty)   // unstarred: gone for good
        XCTAssertTrue(store(defaults).starredRoles.isEmpty)
    }

    /// Build 44 saved only the star: the next load fills in the details, and a role already gone is left alone.
    func testStarsFromBuild44GetDetailsAtTheNextLoad() throws {
        let defaults = try freshDefaults()
        let a = role("A")
        defaults.set(try JSONEncoder().encode(Set([a.id, "gone|R|https://gone"])), forKey: "roles.starred")
        let s = store(defaults)
        XCTAssertTrue(s.departedStars(from: []).isEmpty)
        s.saveStarredDetails(from: [a, role("B")])
        XCTAssertEqual(store(defaults).departedStars(from: []), [a])
        XCTAssertEqual(store(defaults).starred, [a.id, "gone|R|https://gone"])
        // A changed closing date is picked up.
        s.saveStarredDetails(from: [role("A", closes: "2099-02-02")])
        XCTAssertEqual(store(defaults).starredRoles[a.id]?.closes, Opening.dayFormat.date(from: "2099-02-02"))
    }

    /// Mercury can run for days: saving after the Mac moved to another time zone must not move the closing date.
    func testDatesKeepTheirDayInAnotherTimeZone() throws {
        let home = NSTimeZone.default
        defer { NSTimeZone.default = home }
        let zones = ["Europe/London", "Asia/Hong_Kong", "America/Los_Angeles", "Pacific/Auckland", "Pacific/Honolulu"]
        for from in zones {
            NSTimeZone.default = TimeZone(identifier: from)!
            let a = role("A", closes: "2099-01-10", posted: "2026-07-01")
            for to in zones {
                NSTimeZone.default = TimeZone(identifier: to)!
                let text = String(decoding: try JSONEncoder().encode(a), as: UTF8.self)
                XCTAssertTrue(text.contains("\"2099-01-10\"") && text.contains("\"2026-07-01\""), "\(from) to \(to): \(text)")
            }
        }
    }

    func testDetailsThisBuildCantReadAreKept() throws {
        let defaults = try freshDefaults()
        let json = Data(#"{"A|R|":{"firm":"A","role":"R"},"B|R|":{"firm":"B"}}"#.utf8)
        defaults.set(json, forKey: "roles.starredDetails")
        defaults.set(try JSONEncoder().encode(Set(["A|R|", "B|R|"])), forKey: "roles.starred")
        XCTAssertEqual(store(defaults).starredRoles.count, 1)
        XCTAssertEqual(defaults.data(forKey: "roles.starredDetails.unreadable"), json)
    }

    func testAnEmptyListKeepsTheDetails() throws {
        let defaults = try freshDefaults()
        let s = store(defaults)
        s.toggleStar(role("A"))
        s.saveStarredDetails(from: [])
        XCTAssertEqual(s.departedStars(from: []).count, 1)
    }

    func testKeyword() {
        XCTAssertTrue(role("A").matches(keyword: nil) && role("A").matches(keyword: " ") && role("A").matches(keyword: "Quant"))
        XCTAssertFalse(role("A").matches(keyword: "law"))
    }
}

final class BackupTests: XCTestCase {
    private let link = "https://moodle.example.ac.uk/calendar/export_execute.php?userid=7&authtoken=SECRETTOKEN&preset_what=all"

    private static let build47File = #"""
        {
          "app" : "Mercury",
          "applied" : {
            "C|R|https://c.example" : {
              "appliedOn" : 819790453.325158,
              "firm" : "C",
              "id" : "C|R|https://c.example",
              "kind" : "Other roles",
              "notes" : "Call with Sam",
              "role" : "R",
              "stage" : "Interview",
              "url" : "https://c.example"
            }
          },
          "formatVersion" : 1,
          "hidden" : [
            "B|R|https://b.example"
          ],
          "savedOn" : 819790453.325536,
          "starred" : [
            "A|R|https://a.example/apply"
          ],
          "starredRoles" : {
            "A|R|https://a.example/apply" : {
              "closes" : "2099-01-10",
              "firm" : "A",
              "location" : "London, UK",
              "role" : "R",
              "type" : "Quant internship",
              "url" : "https://a.example/apply"
            }
          },
          "submitted" : [
            "123@moodle.example.ac.uk"
          ]
        }
        """#

    /// One of everything, saved next to a private calendar link.
    private func filledDefaults() throws -> UserDefaults {
        let defaults = try freshDefaults()
        defaults.set(link, forKey: SharedStore.calendarKey)
        let store = RoleStore(defaults: defaults)
        store.toggleStar(Opening(firm: "A", role: "R", type: "Quant internship", closes: Opening.dayFormat.date(from: "2099-01-10"),
                                 posted: nil, location: "London, UK", url: "https://a.example/apply"))
        store.setHidden("B|R|https://b.example", true)
        let c = Opening(firm: "C", role: "R", type: nil, closes: nil, posted: nil, url: "https://c.example")
        store.toggleApplied(c)
        store.setStage(c.id, .interview)
        store.setNotes(c.id, "Call with Sam\nFriday \u{1F600}")
        store.setAppointments(c.id, [.init(kind: "Interview", date: Date(timeIntervalSince1970: 4_000_000_000))])
        store.toggleSubmitted("123@moodle.example.ac.uk")
        return defaults
    }

    private func same(_ a: RoleStore, _ b: RoleStore) throws -> Bool {
        func bytes(_ s: RoleStore) throws -> Data {
            var backup = s.backup
            backup.savedOn = Date(timeIntervalSince1970: 0)
            return try backup.fileData()
        }
        return try bytes(a) == bytes(b)
    }

    func testRoundTrip() throws {
        let original = RoleStore(defaults: try filledDefaults())
        let file = try original.backup.fileData()
        let other = try freshDefaults()
        other.set("https://other.example/calendar", forKey: SharedStore.calendarKey)
        let target = RoleStore(defaults: other)
        target.setHidden("old|R|", true)                       // replaced, not merged
        try target.restore(Backup(reading: file))
        XCTAssertTrue(try same(target, original))
        let reopened = RoleStore(defaults: other)              // as after quitting: it was really saved
        XCTAssertTrue(try same(reopened, original))
        XCTAssertEqual(reopened.hidden, ["B|R|https://b.example"])
        XCTAssertEqual(reopened.applied["C|R|https://c.example"]?.currentStage, .interview)
        XCTAssertEqual(reopened.applied["C|R|https://c.example"]?.notes, "Call with Sam\nFriday \u{1F600}")
        XCTAssertEqual(reopened.applied["C|R|https://c.example"]?.appointments?.map(\.date), [Date(timeIntervalSince1970: 4_000_000_000)])
        XCTAssertNotNil(reopened.applied["C|R|https://c.example"]?.stageSince)
        XCTAssertEqual(reopened.departedStars(from: []).first?.url, "https://a.example/apply")
        XCTAssertEqual(other.string(forKey: SharedStore.calendarKey), "https://other.example/calendar")   // links left alone
    }

    /// A file exactly as build 47 wrote it (its own code made this one).
    func testABackupFromBuild47StillRestores() throws {
        let backup = try Backup(reading: Data(Self.build47File.utf8))
        let store = RoleStore(defaults: try freshDefaults())
        try store.restore(backup)
        let c = try XCTUnwrap(store.applied["C|R|https://c.example"])
        XCTAssertEqual(c.currentStage, .interview)
        XCTAssertEqual(c.notes, "Call with Sam")
        XCTAssertNil(c.stageSince)
        XCTAssertNil(c.appointments)
        XCTAssertEqual(store.starredRoles["A|R|https://a.example/apply"]?.location, "London, UK")
        XCTAssertEqual(store.hidden, ["B|R|https://b.example"])
        XCTAssertEqual(store.submitted, ["123@moodle.example.ac.uk"])
    }

    /// Going back to build 44 and unstarring there leaves details without a star; the next backup must still restore.
    func testABackupMadeAfterBuild44UnstarredARoleStillRestores() throws {
        let defaults = try filledDefaults()
        defaults.set(try JSONEncoder().encode(Set<String>()), forKey: "roles.starred")
        let backup = try Backup(reading: RoleStore(defaults: defaults).backup.fileData())
        XCTAssertTrue(backup.starred.isEmpty && backup.starredRoles.isEmpty)
    }

    func testTheFileNeverHoldsACalendarLink() throws {
        let text = String(decoding: try RoleStore(defaults: try filledDefaults()).backup.fileData(), as: UTF8.self)
        for secret in [link, "SECRETTOKEN", "authtoken", "userid", "export_execute"] { XCTAssertFalse(text.contains(secret), secret) }
        XCTAssertTrue(text.contains("\"formatVersion\" : 2"))
    }

    /// Never hands over a file that Restore would refuse later, when the data may be gone.
    func testAFileThatCouldNotBeRestoredIsNotMade() throws {
        let defaults = try freshDefaults()
        defaults.set(Data(#"{"x":{"id":"y","firm":"F","role":"R","kind":"Quant","appliedOn":700000000}}"#.utf8), forKey: "roles.applied")
        XCTAssertThrowsError(try RoleStore(defaults: defaults).backup.fileData())
    }

    /// Every bad file is refused before anything is written.
    func testBadFilesAreRefused() throws {
        let good = String(decoding: try RoleStore(defaults: try filledDefaults()).backup.fileData(), as: UTF8.self)
        func problem(_ text: String) -> Backup.Problem? {
            do { _ = try Backup(reading: Data(text.utf8)); return nil } catch { return error as? Backup.Problem }
        }
        XCTAssertNil(problem(good))
        XCTAssertEqual(problem(""), .notABackup)
        XCTAssertEqual(problem(String(good.dropLast(good.count / 2))), .notABackup)                      // cut off
        XCTAssertEqual(problem(#"[{"firm":"A","role":"R"}]"#), .notABackup)                              // the roles feed
        XCTAssertEqual(problem(good.replacingOccurrences(of: "\"Mercury\"", with: "\"Other\"")), .notABackup)
        XCTAssertEqual(problem(good.replacingOccurrences(of: "\"formatVersion\" : 2", with: "\"formatVersion\" : 3")), .newer)
        XCTAssertEqual(problem(#"{"app":"Mercury","formatVersion":99,"new":true}"#), .newer)             // whatever else it holds
        XCTAssertEqual(problem(good.replacingOccurrences(of: "\"hidden\"", with: "\"hiden\"")), .damaged)
        XCTAssertEqual(problem(good.replacingOccurrences(of: "\"appliedOn\"", with: "\"applied\"")), .damaged)   // one bad application
        XCTAssertEqual(problem(good.replacingOccurrences(of: "2099-01-10", with: "10/01/2099")), .damaged)       // one bad starred role
    }
}

final class ReminderTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 4_000_000_000)
    private func due(_ id: String, hours: Double, title: String = "Lab report is due") -> Deadline {
        Deadline(id: id, title: title, course: "Physics", date: now.addingTimeInterval(hours * 3600))
    }

    func testOnePerUnsubmittedDeadlineWhoseTimeIsAhead() {
        let plans = Reminders.plan([due("a", hours: 30), due("b", hours: 2), due("c", hours: 50), due("d", hours: 40)],
                                   submitted: ["c"], lead: 86400, now: now)
        XCTAssertEqual(plans.map(\.id), ["deadline.b", "deadline.a", "deadline.d"])   // c is submitted
        XCTAssertEqual(plans[1].title, "Due tomorrow: Lab report")
        XCTAssertEqual(plans[1].fireDate, now.addingTimeInterval(6 * 3600))
    }

    /// Due inside the reminder window already: remind now, but only once.
    func testLateReminderFiresOnce() {
        let first = Reminders.plan([due("b", hours: 2)], submitted: [], lead: 86400, now: now)
        XCTAssertEqual(first.first?.fireDate, now)
        XCTAssertEqual(first.first?.title, "Due in 2 hours: Lab report")
        XCTAssertTrue(Reminders.plan([due("b", hours: 2)], submitted: [], lead: 86400, now: now, sent: [first[0].record]).isEmpty)
    }

    /// Switching from "1 hour before" to "1 day before" when the day's reminder time has passed: remind now.
    func testNewLeadTimeIsANewReminder() {
        let hourly = Reminders.plan([due("b", hours: 20)], submitted: [], lead: 3600, now: now)
        let daily = Reminders.plan([due("b", hours: 20)], submitted: [], lead: 86400, now: now, sent: [hourly[0].record])
        XCTAssertEqual(daily.first?.fireDate, now)
    }

    /// Mercury in the menu bar, window closed: each reload plans again, and a deadline added since gets its reminder
    /// (at once if it's already due soon) without repeating the ones that went out.
    func testADeadlineAddedLaterGetsItsReminder() {
        let first = Reminders.plan([due("a", hours: 2)], submitted: [], lead: 86400, now: now)
        let sent = Set(first.map(\.record))
        let halfHourLater = now.addingTimeInterval(1800)
        let second = Reminders.plan([due("a", hours: 2), due("new", hours: 72), due("soon", hours: 5)],
                                    submitted: [], lead: 86400, now: halfHourLater, sent: sent)
        XCTAssertEqual(second.map(\.id), ["deadline.soon", "deadline.new"])
        XCTAssertEqual(second[0].fireDate, halfHourLater)
        XCTAssertEqual(second[1].fireDate, now.addingTimeInterval(48 * 3600))
    }

    /// Its time passed while the Mac slept: a reload at wake must leave it to show, not remove it for good.
    func testAReminderWaitingToShowIsLeftAlone() {
        let deadlines = [due("a", hours: 26), due("later", hours: 72)]
        let sent = Set(Reminders.plan(deadlines, submitted: [], lead: 86400, now: now).map(\.record))
        let wake = now.addingTimeInterval(8 * 3600)
        func waiting(_ submitted: Set<String> = [], lead: Int = 86400) -> [String] {
            Reminders.due(deadlines, submitted: submitted, lead: lead, now: wake, sent: sent).map { String($0.prefix(10)) }
        }
        XCTAssertEqual(waiting(), ["deadline.a"])
        XCTAssertEqual(Reminders.plan(deadlines, submitted: [], lead: 86400, now: wake, sent: sent).map(\.id), ["deadline.later"])
        XCTAssertTrue(waiting(["a"]).isEmpty)       // submitted since: removed
        XCTAssertTrue(waiting(lead: 0).isEmpty)     // reminders turned off: removed
    }

    func testOffAndNonDeadlines() {
        XCTAssertTrue(Reminders.plan([due("a", hours: 30)], submitted: [], lead: 0, now: now).isEmpty)
        XCTAssertTrue(Reminders.plan([due("a", hours: 30, title: "Lecture")], submitted: [], lead: 3600, now: now).isEmpty)
    }

    func testStableIDSoAMovedDateReplacesItsReminder() {
        let before = Reminders.plan([due("x@m", hours: 30)], submitted: [], lead: 3600, now: now)
        let after = Reminders.plan([due("x@m", hours: 60)], submitted: [], lead: 3600, now: now)
        XCTAssertEqual(before.first?.id, after.first?.id)
    }
}

final class ReminderButtonTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 4_000_000_000)

    /// Each button acts on its own deadline, from what the notification carries: nothing needs to be loaded.
    func testButtonsActOnTheRightDeadline() throws {
        let page = URL(string: "https://canvas.test/courses/1/assignments/2")!
        let deadlines = [Deadline(id: "7@moodle.test", title: "Lab is due", course: nil, date: now.addingTimeInterval(90_000), uid: "7@moodle.test"),
                         Deadline(id: "event-assignment-2", title: "Essay", course: nil, date: now.addingTimeInterval(95_000),
                                  uid: "event-assignment-2", site: .canvas, link: page),
                         Deadline(id: "nopage", title: "Quiz closes", course: nil, date: now.addingTimeInterval(99_000))]
        let plans = Reminders.plan(deadlines, submitted: [], lead: 86400, now: now)
        XCTAssertEqual(plans.map { Reminders.action(Reminders.submitButton, userInfo: $0.userInfo) },
                       deadlines.map { .markSubmitted($0.id) })
        XCTAssertEqual(Reminders.action(Reminders.openButton, userInfo: plans[0].userInfo), .open(deadlines[0].pageURL!))
        XCTAssertEqual(Reminders.action(Reminders.openButton, userInfo: plans[1].userInfo), .open(page))
        XCTAssertEqual(Reminders.action(Reminders.openButton, userInfo: plans[2].userInfo), .showApp)
        let buttons = Dictionary(uniqueKeysWithValues: Reminders.categories.map { ($0.identifier, $0.actions.map(\.title)) })
        XCTAssertEqual(plans.map { buttons[$0.category] }, [["Mark submitted", "Open in Moodle"], ["Mark submitted", "Open in Canvas"], ["Mark submitted"]])
        // Swiped away, or a reminder set by build 47.
        XCTAssertNil(Reminders.action("com.apple.UNNotificationDismissActionIdentifier", userInfo: plans[0].userInfo))
        XCTAssertNil(Reminders.action(Reminders.submitButton, userInfo: ["record": "x"]))
    }

    func testMarkSubmittedTwiceStaysSubmittedAndStopsTheReminder() throws {
        let defaults = try freshDefaults()
        let store = RoleStore(defaults: defaults)
        let d = Deadline(id: "7@m", title: "Lab is due", course: nil, date: now.addingTimeInterval(90_000))
        store.markSubmitted(d.id); store.markSubmitted(d.id)
        XCTAssertEqual(RoleStore(defaults: defaults).submitted, ["7@m"])   // saved, so the widget sees it too
        XCTAssertTrue(Reminders.plan([d], submitted: store.submitted, lead: 86400, now: now).isEmpty)
    }

    func testInterviewsHaveNoCourseworkButtons() throws {
        let store = RoleStore(defaults: try freshDefaults())
        let o = Opening(firm: "F", role: "R", type: nil, closes: nil, posted: nil)
        store.toggleApplied(o)
        store.setAppointments(o.id, [.init(kind: "Interview", date: now.addingTimeInterval(90_000))])
        let plan = Reminders.plan([], applications: Array(store.applied.values), submitted: [], lead: 86400, now: now).first
        XCTAssertEqual(plan?.category, "")
        XCTAssertEqual(plan.map { Array($0.userInfo.keys) }, ["record"])
    }

    /// Only the page of the deadline itself, never the private calendar link.
    func testNoCalendarLinkInANotification() {
        let secret = "https://moodle.test/calendar/export_execute.php?userid=7&authtoken=SECRET"
        let text = "BEGIN:VCALENDAR\r\nBEGIN:VEVENT\r\nUID:7@moodle.test\r\nSUMMARY:Lab is due\r\nURL:\(secret)\r\nDTSTART:20990110T100000Z\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n"
        let events = parseDeadlines(Data(text.utf8), deadlinesOnly: true, now: now).events
        XCTAssertEqual(events.count, 1)
        for p in Reminders.plan(events, submitted: [], lead: 3600, now: now) {
            XCTAssertFalse("\(p)\(p.userInfo)".contains("SECRET"))
        }
    }
}

final class RoleFilterTests: XCTestCase {
    private func role(_ firm: String = "F", location: String? = nil, locations: [String]? = nil, terms: [String]? = nil,
                      degrees: [String]? = nil, sponsorship: String? = nil) -> Opening {
        Opening(firm: firm, role: "R", type: nil, closes: nil, posted: nil, location: location, locations: locations, terms: terms,
                degrees: degrees, sponsorship: sponsorship)
    }
    private func filters(_ ticks: [(RoleFilters.Facet, String)], hideUnknown: Bool = false) -> RoleFilters {
        var f = RoleFilters()
        for (facet, value) in ticks { f.toggle(value, in: facet) }
        f.hideUnknown = hideUnknown
        return f
    }

    func testAnyValueInAGroupAndEveryGroup() {
        let summer = role(location: "London, UK", terms: ["Summer 2027"], degrees: ["Bachelor's", "Master's"])
        XCTAssertTrue(RoleFilters().allows(summer))
        XCTAssertTrue(filters([(.location, "London"), (.location, "Leeds")]).allows(summer))
        XCTAssertFalse(filters([(.location, "Leeds")]).allows(summer))
        XCTAssertTrue(filters([(.location, "London"), (.season, "Summer 2027"), (.degree, "Master's")]).allows(summer))
        XCTAssertFalse(filters([(.location, "London"), (.season, "Fall 2027")]).allows(summer))
    }

    /// Before the new script is uploaded, and for Reed's roles, nothing is said: roles stay unless you ask otherwise.
    func testRolesThatDontSayAreKeptUnlessAsked() {
        let old = role(location: "London, UK")
        for f in [RoleFilters.Facet.season, .degree, .visa] {
            XCTAssertTrue(filters([(f, "x")]).allows(old), f.rawValue)
            XCTAssertFalse(filters([(f, "x")], hideUnknown: true).allows(old), f.rawValue)
        }
        // How the source writes "not known".
        let vague = role(location: "United Kingdom", terms: ["N/A"], degrees: ["Incomplete"], sponsorship: "Other")
        for f in RoleFilters.Facet.allCases {
            XCTAssertTrue(vague.values(f).isEmpty, f.rawValue)
            XCTAssertTrue(filters([(f, "x")]).allows(vague), f.rawValue)
        }
        XCTAssertTrue(filters([], hideUnknown: true).allows(old))   // on its own it hides nothing
        XCTAssertFalse(filters([], hideUnknown: true).isActive)
    }

    func testPlaces() {
        XCTAssertEqual(role(location: "London, UK / Bristol, UK +2").values(.location), ["London", "Bristol"])
        XCTAssertEqual(role(location: "London").values(.location), role(location: "London, United Kingdom").values(.location))
        // A town and its city, as the list writes some places.
        XCTAssertTrue(filters([(.location, "Bristol")], hideUnknown: true).allows(role(location: "Filton, Bristol, UK")))
        // "+1" may be the place you want, unless the whole list is there.
        XCTAssertTrue(filters([(.location, "Leeds")]).allows(role(location: "London, UK / Bristol, UK +1")))
        XCTAssertFalse(filters([(.location, "Leeds")], hideUnknown: true).allows(role(location: "London, UK / Bristol, UK +1")))
        let full = ["London, UK", "Bristol, UK", "Leeds, UK"]
        XCTAssertTrue(filters([(.location, "Leeds")], hideUnknown: true).allows(role(location: "London, UK / Bristol, UK +1", locations: full)))
        XCTAssertFalse(filters([(.location, "York")]).allows(role(location: "London, UK / Bristol, UK +1", locations: full)))
    }

    func testOptions() {
        let o = RoleFilters.options(in: [role(location: "Leeds, UK", terms: ["Fall 2027"]), role(location: "London, UK", terms: ["Summer 2027", "Summer 2027"]),
                                         role(location: "London, UK", terms: ["Winter 2028", "Spring 2027"], sponsorship: "Other"), role()])
        XCTAssertEqual(o[.location], ["London", "Leeds"])
        XCTAssertEqual(o[.season], ["Spring 2027", "Summer 2027", "Fall 2027", "Winter 2028"])
        XCTAssertEqual(o[.degree], [])
        XCTAssertEqual(o[.visa], [])
    }

    func testSavedTextAndClearing() {
        var f = filters([(.location, "London"), (.visa, "Offers Sponsorship")], hideUnknown: true)
        XCTAssertEqual(RoleFilters(f.raw), f)
        XCTAssertEqual(f.summary, "London, Offers Sponsorship")
        f.toggle("London", in: .location); f.toggle("Offers Sponsorship", in: .visa)
        XCTAssertFalse(f.isActive)
        for raw in ["", "nonsense", "{}"] { XCTAssertFalse(RoleFilters(raw).isActive) }
    }

    /// Read from the feed, kept with a starred role, and a wrong shape loses only that field, not the role.
    func testFieldsInTheFeed() throws {
        let json = #"""
        [{"firm":"A","role":"R","locations":["London, UK"],"terms":["Summer 2027"],"degrees":["PhD"],"sponsorship":"Offers Sponsorship"},
         {"firm":"B","role":"R","terms":"Summer 2027","degrees":[1],"sponsorship":null,"locations":{}}, {"firm":"C","role":"R"}]
        """#
        let r = parseOpenings(Data(json.utf8), keyword: nil, now: .now).openings
        XCTAssertEqual(r.map(\.firm), ["A", "B", "C"])
        XCTAssertEqual(RoleFilters.Facet.allCases.map { r[0].values($0) }, [["London"], ["Summer 2027"], ["PhD"], ["Offers Sponsorship"]])
        XCTAssertTrue(RoleFilters.Facet.allCases.allSatisfy { r[1].values($0).isEmpty && r[2].values($0).isEmpty })
        XCTAssertEqual(try JSONDecoder().decode(Opening.self, from: JSONEncoder().encode(r[0])), r[0])
    }
}

final class NewRoleTests: XCTestCase {
    private func roles(_ names: String...) -> [Opening] {
        names.map { Opening(firm: $0, role: "Intern", type: "Quant internship", closes: nil, posted: nil, location: "London, UK", url: "https://x/\($0)") }
    }
    private let feed = "https://list.test/openings.json"

    func testFirstLoadIsQuietAndEachRoleIsNewOnce() throws {
        let d = try freshDefaults()
        XCTAssertTrue(NewRoles.take([], feed: feed, defaults: d).isEmpty)                  // a failed load isn't the first
        XCTAssertTrue(NewRoles.take(roles("A", "B"), feed: feed, defaults: d).isEmpty)
        XCTAssertTrue(NewRoles.take(roles("A", "B"), feed: feed, defaults: d).isEmpty)
        XCTAssertEqual(NewRoles.take(roles("C", "A", "B"), feed: feed, defaults: d).map(\.firm), ["C"])
        XCTAssertTrue(NewRoles.take(roles("C", "A"), feed: feed, defaults: d).isEmpty)
        XCTAssertTrue(NewRoles.take(roles("A", "B", "C"), feed: feed + "\n", defaults: d).isEmpty)   // B left and came back
        XCTAssertTrue(NewRoles.take([], feed: feed, defaults: d).isEmpty)
        XCTAssertTrue(NewRoles.take(roles("A", "B", "C"), feed: feed, defaults: d).isEmpty)
        // A different list starts quietly too.
        XCTAssertTrue(NewRoles.take(roles("X", "Y"), feed: "https://other.test/", defaults: d).isEmpty)
        XCTAssertEqual(NewRoles.take(roles("X", "Z"), feed: "https://other.test/", defaults: d).map(\.firm), ["Z"])
        XCTAssertFalse("\(d.dictionaryRepresentation().filter { $0.key.hasPrefix("roles.") })".contains("list.test"))
    }

    func testTheSameRoleInTwoCitiesIsOneRole() throws {
        let d = try freshDefaults()
        _ = NewRoles.take(roles("A"), feed: feed, defaults: d)
        var leeds = roles("B")[0]
        leeds.location = "Leeds, UK"
        let new = NewRoles.take(roles("B") + [leeds], feed: feed, defaults: d), store = RoleStore(defaults: try freshDefaults())
        XCTAssertEqual(NewRoles.wanted(new, store: store, interests: [.quant], filters: .init()).count, 1)
        var filter = RoleFilters()
        filter.toggle("Leeds", in: .location)
        XCTAssertEqual(NewRoles.wanted(new, store: store, interests: [.quant], filters: filter).map(\.location), ["Leeds, UK"])
    }

    /// Hidden, applied-for and filtered-out roles are left out, and don't come up later when the choices change.
    func testOnlyRolesYouWouldSee() throws {
        let d = try freshDefaults(), store = RoleStore(defaults: try freshDefaults())
        _ = NewRoles.take(roles("A"), feed: feed, defaults: d)
        let all = roles("Hidden", "Applied", "Seen")
        store.setHidden(all[0].id, true)
        store.toggleApplied(all[1])
        let new = NewRoles.take(all, feed: feed, defaults: d)
        XCTAssertEqual(new.count, 3)
        var leeds = RoleFilters()
        leeds.toggle("Leeds", in: .location)
        XCTAssertTrue(NewRoles.wanted(new, store: store, interests: [.quant], filters: leeds).isEmpty)
        XCTAssertEqual(NewRoles.wanted(new, store: store, interests: [.quant], filters: .init()).map(\.firm), ["Seen"])
        XCTAssertTrue(NewRoles.wanted(new, store: store, interests: [.law], filters: .init()).isEmpty)
        // Role types switched on, and a backup restored that hides nothing: still nothing new.
        try store.restore(RoleStore(defaults: try freshDefaults()).backup)
        XCTAssertTrue(NewRoles.wanted(NewRoles.take(all, feed: feed, defaults: d), store: store, interests: Set(ItemKind.allCases), filters: .init()).isEmpty)
    }

    /// After a week asleep: one notification, and it adds to one you haven't read.
    func testManyRolesMakeOneNotification() {
        let one = NewRoles.text(roles("A"))
        XCTAssertEqual(one.title, "New role: A")
        XCTAssertEqual(one.body, "Intern · London, UK")
        let many = NewRoles.text((1...40).map { roles("F\($0)")[0] })
        XCTAssertEqual(many.title, "40 new roles")
        XCTAssertEqual(many.body, "At F1, F2, F3 and 37 more firms")
        let added = NewRoles.text(roles("A"), earlier: ["B", "B"])
        XCTAssertEqual(added.title, "3 new roles")
        XCTAssertEqual(added.body, "At A, B")
    }
}

final class AppointmentTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 4_000_000_000)
    private let role = Opening(firm: "Jane Street", role: "FTTP", type: nil, closes: nil, posted: nil, url: "https://j")
    private func at(_ hours: Double, _ kind: String = "Interview") -> AppliedRole.Appointment {
        .init(kind: kind, date: now.addingTimeInterval(hours * 3600))
    }
    private func plans(_ store: RoleStore, _ deadlines: [Deadline] = [], lead: Int = 86400, now: Date? = nil, sent: Set<String> = []) -> [Reminders.Plan] {
        Reminders.plan(deadlines, applications: Array(store.applied.values), submitted: [], lead: lead, now: now ?? self.now, sent: sent)
    }

    func testRemindersFollowTheDates() throws {
        let store = RoleStore(defaults: try freshDefaults())
        store.toggleApplied(role)
        XCTAssertTrue(plans(store).isEmpty)
        var interview = at(72)
        store.setAppointments(role.id, [interview, at(-5), at(30, "Online test")])
        let first = plans(store)
        XCTAssertEqual(first.map(\.title), ["Online test tomorrow: Jane Street", "Interview tomorrow: Jane Street"])   // none for the past one
        XCTAssertEqual(first.last?.fireDate, now.addingTimeInterval(48 * 3600))
        XCTAssertTrue(first.last?.body.hasPrefix("FTTP · ") == true)
        XCTAssertTrue(plans(store, lead: 0).isEmpty)
        // Moved: the same reminder, at the new time.
        interview.date = now.addingTimeInterval(96 * 3600)
        store.setAppointments(role.id, [interview])
        XCTAssertEqual(plans(store).map(\.id), [first.last?.id])
        XCTAssertEqual(plans(store).first?.fireDate, now.addingTimeInterval(72 * 3600))
        // Closed, reopened, removed, no longer applied for.
        for stage in [AppliedRole.Stage.rejected, .withdrawn] {
            store.setStage(role.id, stage)
            XCTAssertTrue(plans(store).isEmpty, stage.rawValue)
        }
        store.setStage(role.id, .interview)
        XCTAssertEqual(plans(store).count, 1)
        store.setAppointments(role.id, [])
        XCTAssertNil(store.applied[role.id]?.appointments)
        store.setAppointments(role.id, [interview])
        store.removeApplied(role.id)
        XCTAssertTrue(plans(store).isEmpty)
    }

    /// Added less than a day before: one reminder now, never again; and one that came due while the Mac slept is left to show.
    func testLateAndSleepingReminders() throws {
        let store = RoleStore(defaults: try freshDefaults())
        store.toggleApplied(role)
        store.setAppointments(role.id, [at(2)])
        let late = plans(store)
        XCTAssertEqual(late.first?.title, "Interview in 2 hours: Jane Street")
        XCTAssertTrue(plans(store, sent: Set(late.map(\.record))).isEmpty)
        store.setAppointments(role.id, [at(26)])
        let sent = Set(plans(store).map(\.record)), wake = now.addingTimeInterval(8 * 3600)
        func waiting() -> Set<String> {
            Reminders.due([], applications: Array(store.applied.values), submitted: [], lead: 86400, now: wake, sent: sent)
        }
        XCTAssertEqual(waiting(), sent)
        store.setStage(role.id, .rejected)
        XCTAssertTrue(waiting().isEmpty)
    }

    /// 50 pending at most, whichever comes first, coursework or interview.
    func testInterviewsShareTheLimitWithCoursework() throws {
        let store = RoleStore(defaults: try freshDefaults())
        store.toggleApplied(role)
        store.setAppointments(role.id, [at(30)])
        let deadlines = (0..<60).map { Deadline(id: "\($0)", title: "Lab is due", course: nil, date: now.addingTimeInterval(Double(40 + $0) * 3600)) }
        let all = plans(store, deadlines)
        XCTAssertEqual(all.count, Reminders.limit)
        XCTAssertTrue(all.first?.id.hasPrefix("application.") == true)
    }

    /// The role isn't in the feed any more, Mercury was quit, and the Mac is in another time zone.
    func testDatesOutliveTheFeedAndATimeZoneChange() throws {
        let home = NSTimeZone.default
        defer { NSTimeZone.default = home }
        let defaults = try freshDefaults()
        let store = RoleStore(defaults: defaults)
        store.toggleApplied(role)
        store.setAppointments(role.id, [at(72)])
        let before = plans(store)
        NSTimeZone.default = TimeZone(identifier: "Asia/Hong_Kong")!
        let later = RoleStore(defaults: defaults)
        later.migrate([]); later.saveStarredDetails(from: [])
        XCTAssertEqual(later.applied[role.id]?.appointments, store.applied[role.id]?.appointments)
        XCTAssertEqual(plans(later).map(\.fireDate), before.map(\.fireDate))   // the same moment
    }
}

final class ApplicationStageTests: XCTestCase {
    func testApplicationsSavedBeforeStagesStillLoad() throws {
        // Saved by build 33, before stages and notes existed.
        let old = #"{"F|R|https:\/\/x":{"id":"F|R|https:\/\/x","firm":"F","role":"R","kind":"Quant","appliedOn":700000000}}"#
        let defaults = try freshDefaults()
        defaults.set(Data(old.utf8), forKey: "roles.applied")
        let store = RoleStore(defaults: defaults)
        XCTAssertEqual(store.applied.count, 1)
        XCTAssertEqual(store.applied["F|R|https://x"]?.currentStage, .applied)

        store.setStage("F|R|https://x", .interview)
        store.setNotes("F|R|https://x", "Call with Sam on Friday")
        let reloaded = RoleStore(defaults: defaults)
        XCTAssertEqual(reloaded.applied["F|R|https://x"]?.currentStage, .interview)
        XCTAssertEqual(reloaded.applied["F|R|https://x"]?.notes, "Call with Sam on Friday")
    }

    private func application(_ stage: AppliedRole.Stage? = nil) -> AppliedRole {
        AppliedRole(id: "F|R|", firm: "F", role: "R", kind: "Quant", appliedOn: Date(timeIntervalSince1970: 1_796_000_000), stage: stage?.rawValue)
    }

    func testEachStageChangeIsDated() {
        let day1 = Date(timeIntervalSince1970: 1_797_000_000), day9 = day1.addingTimeInterval(8 * 86400)
        var a = application()
        XCTAssertNil(a.stageSince)
        a.move(to: .applied, now: day1)      // the stage it's at already: nothing to note
        XCTAssertNil(a.stageChanges)
        a.move(to: .interview, now: day1)
        a.move(to: .rejected, now: day9)
        XCTAssertEqual(a.currentStage, .rejected)
        XCTAssertEqual(a.stageSince, day9)
        XCTAssertEqual(a.stageChanges?.map(\.to), ["Interview", "Rejected"])
        a.move(to: .interview, now: day9.addingTimeInterval(60))   // wrong click, taken back: the real date returns
        XCTAssertEqual(a.stageSince, day1)
        a.move(to: .applied, now: day9)      // a real step back, days later
        XCTAssertEqual(a.stageSince, day9)
        XCTAssertEqual(a.stageChanges?.count, 2)
    }

    /// Set by build 47: no date is known, so none is shown, also after a wrong click there and back.
    func testAStageFromBefore48HasNoDate() {
        var a = application(.interview)
        XCTAssertNil(a.stageSince)
        a.move(to: .withdrawn)
        XCTAssertNotNil(a.stageSince)
        a.move(to: .interview)
        XCTAssertNil(a.stageSince)
        // Changed again by an older build, which leaves the history alone or drops it: never the wrong date.
        a.move(to: .offer)
        a.stage = "Interview"
        XCTAssertNil(a.stageSince)
    }

    func testEveryStageHasASectionWithClosedOnesLast() {
        let order = AppliedRole.Stage.listOrder
        XCTAssertEqual(Set(order), Set(AppliedRole.Stage.allCases))
        XCTAssertEqual(order.suffix(2).map(\.isClosed), [true, true])
        XCTAssertEqual(order.filter(\.isClosed).count, 2)
    }
}
