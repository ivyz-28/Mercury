// Unit tests for the logic shared by the app and the widgets. The Shared folder is compiled into this test bundle,
// so the tests run without opening Mercury. Run with ⌘U in Xcode.

import XCTest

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
    }

    func testPostedInTheLastSevenDays() {
        func role(_ days: Int) -> Opening {
            Opening(firm: "F", role: "R", type: nil, closes: nil, posted: Calendar.current.date(byAdding: .day, value: days, to: .now))
        }
        XCTAssertTrue(role(-6).isRecent(now: .now))
        XCTAssertFalse(role(-7).isRecent(now: .now))
        XCTAssertFalse(Opening(firm: "F", role: "R", type: nil, closes: nil, posted: nil).isRecent(now: .now))   // no dates
        XCTAssertTrue(Opening(firm: "F", role: "R", type: nil, closes: .now, posted: nil).isRecent(now: .now))   // hand-added
        XCTAssertTrue(role(-1).isNew(now: .now))
        XCTAssertFalse(Opening(firm: "F", role: "R", type: nil, closes: nil, posted: nil).isNew(now: .now))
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
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "mercury.tests.\(UUID())"))
        let role = Opening(firm: "F", role: "R", type: nil, closes: Opening.dayFormat.date(from: "2099-01-01"), posted: nil, url: "https://x")
        defaults.set(try JSONEncoder().encode(Set([role.legacyID])), forKey: "roles.starred")
        defaults.set(try JSONEncoder().encode(Set(["1@m|4095000000.0"])), forKey: "moodle.submitted")
        let store = RoleStore(defaults: defaults)
        XCTAssertTrue(store.submitted.contains("1@m"))
        store.migrate([role])
        XCTAssertEqual(store.starred, [role.id])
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
        XCTAssertEqual(plans.map(\.id), ["deadline.a", "deadline.d"])   // b's time has passed, c is submitted
        XCTAssertEqual(plans.first?.title, "Due tomorrow: Lab report")
        XCTAssertEqual(plans.first?.fireDate, now.addingTimeInterval(6 * 3600))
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

final class ApplicationStageTests: XCTestCase {
    func testApplicationsSavedBeforeStagesStillLoad() throws {
        // Saved by build 33, before stages and notes existed.
        let old = #"{"F|R|https:\/\/x":{"id":"F|R|https:\/\/x","firm":"F","role":"R","kind":"Quant","appliedOn":700000000}}"#
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "mercury.tests.\(UUID())"))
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
}
