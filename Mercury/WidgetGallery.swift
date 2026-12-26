#if DEBUG
// WidgetGallery.swift (Debug builds only)
// Draws both widgets at every size for every edge case, using the same parsing and the same views as the
// real widgets (only the network download is skipped). Open it from the Developer menu in the menu bar (Debug builds only).

import SwiftUI
import WidgetKit

// MARK: - Fixtures (dates are relative to today, so they never go stale)

enum TestFixtures {
    private static func day(_ offset: Int) -> String {
        let d = Calendar.current.date(byAdding: .day, value: offset, to: .now)!
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: d)
    }

    private static func json(_ rows: [[String: String?]]) -> String {
        let objects = rows.map { row in
            "{" + row.sorted { $0.key < $1.key }.map { k, v in
                "\"\(k)\": " + (v.map { "\"\($0)\"" } ?? "null")
            }.joined(separator: ", ") + "}"
        }
        return "[" + objects.joined(separator: ",\n") + "]"
    }

    private static func o(_ firm: String, _ role: String, _ type: String?, closes: Int? = nil, posted: Int? = nil,
                          location: String? = nil, url: String? = nil) -> [String: String?] {
        var r: [String: String?] = ["firm": firm, "role": role, "closes": closes.map(day)]
        if let type { r["type"] = type }
        if let posted { r["posted"] = day(posted) }
        if let location { r["location"] = location }
        if let url { r["url"] = url }
        return r
    }

    /// (name, feed text) for the internships widget.
    static let openings: [(String, String)] = [
        ("O1 Empty list", "[]"),
        ("O2 One item", json([o("Jane Street", "FTTP", "Spring week", closes: 22, location: "London, UK")])),
        ("O3 Exactly one medium page (3)", json((0..<3).map { o("Firm \($0)", "Role \($0)", "Quant internship", closes: 10 + $0) })),
        ("O4 One more than a medium page (4)", json((0..<4).map { o("Firm \($0)", "Role \($0)", "Software internship", closes: 10 + $0) })),
        ("O5 Twenty mixed kinds: deadlines, posted, rolling", json(
            (0..<5).map { o("Bank \($0)", "Spring Insight \($0)", "Spring week", closes: 20 + $0) }
            + (0..<5).map { o("Quant \($0)", "Trader Intern \($0)", "Quant internship", posted: -$0, location: "London, UK") }
            + (0..<5).map { o("Tech \($0)", "SWE Intern \($0)", "Software internship", posted: -2 - $0,
                              location: "Cambridge, UK / Edinburgh, UK +1") }
            + (0..<5).map { o("AI Lab \($0)", "ML Research Intern \($0)", "AI/ML/Data internship") })),
        ("O6 Very long names", json([
            o("Extremely Long Investment Banking Group International Holdings plc",
              "Summer Analyst Programme – Global Markets, Sales, Trading & Structuring (London)", "Spring week", closes: 1),
            o("Short", "R", "Quant internship", closes: 5)])),
        ("O7 Urgency colours; past date must vanish", json([
            o("Past Co", "Closed yesterday", "Spring week", closes: -1),
            o("Today Co", "Closes today", "Spring week", closes: 0),
            o("Soon Co", "Closes in 4 days", "Quant internship", closes: 4),
            o("Later Co", "Closes in 40 days", "Software internship", closes: 40)])),
        ("O8 Only spring weeks", json((0..<4).map { o("Bank \($0)", "Spring Week", "Spring week", closes: 30 + $0) })),
        ("O9 Missing optional fields", "[{\"firm\": \"Minimal Co\", \"role\": \"Intern\"}, {\"firm\": \"No Type\", \"role\": \"Analyst\", \"closes\": \"\(day(60))\"}]"),
        ("O10 OA links: Optiver, Google, JPMorgan have a page icon; spring week and unknown firm don't", json([
            o("Optiver", "Software Engineer Intern", "Software internship", closes: 12, location: "London, UK"),
            o("Google", "STEP Intern", "AI/ML/Data internship", closes: 15, location: "London, UK"),
            o("JPMorgan Chase & Co.", "Quant Research Intern", "Quant internship", closes: 18, location: "London, UK"),
            o("Jane Street", "FTTP", "Spring week", closes: 20, location: "London, UK"),
            o("Unknown Startup", "SWE Intern", "Software internship", closes: 25)])),
        ("O11 Accents, emoji, non-Latin names", json([
            o("Société Générale", "Stagiaire Marchés", "Spring week", closes: 9, location: "Paris, France"),
            o("Zürich Insurance 🇨🇭", "Data Analyst Intern", "AI/ML/Data internship", closes: 11, location: "Zürich, Switzerland"),
            o("株式会社 Preferred Networks", "機械学習 Intern", "AI/ML/Data internship", posted: -1, location: "東京, Japan"),
            o("شركة Example", "Software Intern", "Software internship", closes: 14)])),
        ("O12 Same role listed twice (must show once)", json([
            o("Duplicate Co", "Analyst", "Quant internship", closes: 10),
            o("Duplicate Co", "Analyst", "Quant internship", closes: 10),
            o("Other Co", "Analyst", "Quant internship", closes: 11)])),
        ("O13 Hundred roles (paging, last page partly full)", json((0..<100).map {
            o("Firm \($0)", "Role \($0)", ["Spring week", "Quant internship", "Software internship", "AI/ML/Data internship"][$0 % 4],
              closes: $0 % 3 == 0 ? nil : 5 + $0, posted: $0 % 3 == 0 ? -($0 % 9) : nil)
        })),
        ("O14 Long multi-place and remote locations", json([
            o("Multi Co", "Graduate Analyst", "Software internship", closes: 7, location: "London, UK / Edinburgh, UK +5"),
            o("Remote Co", "SWE Intern", "Software internship", closes: 8, location: "Remote"),
            o("Long Place Co", "Intern", "Quant internship", closes: 9,
              location: "Llanfairpwllgwyngyllgogerychwyrndrobwllllantysiliogogogoch, Wales, United Kingdom")])),
        ("O15 Odd type spellings (kinds must still be right)", json([
            o("Caps Co", "Insight", "SPRING WEEK", closes: 6),
            o("Words Co", "Trader", "Quantitative Trading Internship", closes: 7),
            o("Data Co", "Analyst", "Data Science Internship", closes: 8),
            o("ML Co", "Researcher", "Machine Learning Internship", closes: 9),
            o("Ops Co", "Operations", "Operations internship", closes: 10)])),
        ("O16 Empty names and roles", json([o("", "", "Software internship", closes: 5), o("Real Co", "", nil, closes: 6)])),
        ("O17 Closes today, far future, and year boundary", json([
            o("Today Co", "Closes today", "Spring week", closes: 0),
            o("Far Co", "Closes in 4 years", "Quant internship", closes: 1460),
            o("Next Year Co", "Closes in 13 days", "Software internship", closes: 13)])),
        ("O18 Name menus: Optiver apply+OA+interview, AQR OA only, Revolut apply+interview, Unknown apply only, Jane Street spring week apply only, No Link Co plain name (bad URL ignored)", json([
            o("Optiver", "Software Engineer Intern", "Software internship", closes: 12, location: "Amsterdam, Netherlands",
              url: "https://optiver.com/working-at-optiver/career-opportunities/"),
            o("AQR", "Quant Research Intern", "Quant internship", closes: 14, location: "London, UK"),
            o("Revolut", "Backend Engineer Intern", "Software internship", closes: 16, location: "London, UK",
              url: "https://www.revolut.com/careers/"),
            o("Unknown Startup", "ML Intern", "AI/ML/Data internship", closes: 18, url: "https://example.com/apply"),
            o("Jane Street", "FTTP", "Spring week", closes: 20, location: "London, UK",
              url: "https://www.janestreet.com/join-jane-street/programs-and-events/"),
            o("No Link Co", "Analyst", "Quant internship", closes: 22, url: "javascript:alert(1)")])),
        ("O19 One of every role type (each row's colour and label should match its type; types switched off in Settings are hidden)", json([
            o("Arm", "Hardware Engineer Intern", "Hardware internship", posted: -1, location: "Cambridge, UK"),
            o("Monzo", "Product Management Intern", "Product internship", posted: -1, location: "London, UK"),
            o("Arup", "Structural Engineering Summer Intern", "Engineering internship", posted: -2, location: "London, UK"),
            o("Dept. of Engineering", "Summer research project", "Research (UROP)", posted: -2, location: "Cambridge, UK"),
            o("Barclays", "Investment Banking Summer Analyst", "Banking internship", closes: 9, location: "London, UK"),
            o("Bain", "Associate Consultant Intern", "Consulting internship", closes: 10, location: "London, UK"),
            o("Linklaters", "Vacation Scheme", "Law vacation scheme", closes: 11, location: "London, UK"),
            o("Cabinet Office", "Summer Internship", "Civil Service internship", closes: 12, location: "London, UK"),
            o("Oxfam", "Campaigns Intern", "Charity internship", posted: -3, location: "Oxford, UK"),
            o("BBC", "Production Trainee", "Media internship", posted: -3, location: "Salford, UK"),
            o("Unilever", "Marketing Intern", "Marketing internship", posted: -3, location: "London, UK"),
            o("Goldman Sachs", "Spring Insight", "Investment banking spring week", closes: 7, location: "London, UK"),
            o("Mystery Co", "Intern", "Internship", posted: -4)])),
        ("O20 Posting age: NEW today, NEW yesterday, 3 days, 6 days, spring week from 40 days ago, hand-added role with no date last; internships from 7, 8 and 30 days ago hidden", json([
            o("Old Co", "Analyst Intern", "Quant internship", posted: -30),
            o("Six Co", "SWE Intern", "Software internship", posted: -6),
            o("Week Co", "SWE Intern", "Software internship", posted: -7),
            o("Eight Co", "SWE Intern", "Software internship", posted: -8),
            o("Three Co", "Quant Intern", "Quant internship", posted: -3),
            o("Today Co", "ML Intern", "AI/ML/Data internship", posted: 0),
            o("Yesterday Co", "Quant Intern", "Quant internship", posted: -1),
            o("Hand Added", "Spring Insight", "Spring week", closes: 12),
            o("Old Spring Co", "Spring Insight", "Spring week", posted: -40)])),
        ("O21 Types: Engineering, Consulting, Marketing (Reed role, despite a Banking type), Law; same role in London and Leeds shows twice", json([
            o("Arup", "Vacation Scheme", "Engineering vacation scheme", posted: -1, location: "London, UK"),
            o("Accenture", "Analyst", "Technology consulting", posted: -1, location: "London, UK"),
            o("HSBC", "Marketing Intern", "Banking internship", posted: -1, location: "London, UK", url: "https://www.reed.co.uk/jobs/1"),
            o("Clifford Chance", "Vacation Scheme", "Law vacation scheme", posted: -2, location: "London, UK"),
            o("Two City Co", "Summer Intern", "Software internship", posted: -2, location: "London, UK", url: "https://example.com/two"),
            o("Two City Co", "Summer Intern", "Software internship", posted: -2, location: "Leeds, UK", url: "https://example.com/two")])),
        ("B1 Malformed JSON (expect error text)", "[{\"firm\": \"Oops\", \"role\": "),
        ("B2 Object instead of list (expect error text)", "{\"firm\": \"x\"}"),
        ("B3 Bad date format (expect error text)", "[{\"firm\": \"Date Co\", \"role\": \"x\", \"closes\": \"10/01/2027\"}]"),
        ("B4 Bad entries among good ones: Good Co shows; bad date and missing firm skipped (Empty Close Co is read but, with no dates, only the app lists it)",
         "[{\"firm\": \"Good Co\", \"role\": \"Analyst\", \"type\": \"Quant internship\", \"closes\": \"\(day(9))\"},"
         + " {\"firm\": \"Bad Date Co\", \"role\": \"x\", \"closes\": \"10/01/2027\"},"
         + " {\"role\": \"No firm\"},"
         + " {\"firm\": \"Empty Close Co\", \"role\": \"Rolling role\", \"type\": \"Spring week\", \"closes\": \"\"}]"),
        ("O22 Spring weeks: two with a posting and a closing date, one posted only, one closing only", json([
            o("Both Dates Co", "Spring Insight", "Spring week", closes: 22, posted: -2, location: "London, UK"),
            o("Older Both Co", "Spring Insight", "Spring week", closes: 5, posted: -40, location: "London, UK"),
            o("Posted Only Co", "Spring Insight", "Spring week", posted: -50, location: "London, UK"),
            o("Closing Only Co", "Spring Insight", "Spring week", closes: 12, location: "London, UK")])),
    ]

    /// UTC timestamp `hours` from now, in .ics format.
    private static func stamp(_ hours: Double) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        return f.string(from: Date.now.addingTimeInterval(hours * 3600))
    }

    /// Local date `days` from today as yyyyMMdd (all-day events).
    private static func dateOnly(_ days: Int) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd"
        return f.string(from: Calendar.current.date(byAdding: .day, value: days, to: .now)!)
    }

    /// Local time `hours` from now without a Z (TZID / floating time).
    private static func localStamp(_ hours: Double) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd'T'HHmmss"
        return f.string(from: Date.now.addingTimeInterval(hours * 3600))
    }

    private static func ics(_ events: [(String, String, Double)]) -> String {
        let body = events.enumerated().map { i, e in
            // UIDs are unique across calendars in real feeds (RFC 5545), so make them unique across fixtures too.
            "BEGIN:VEVENT\r\nUID:\(i)-\(e.0.filter(\.isLetter))@test\r\nSUMMARY:\(e.0)\r\nCATEGORIES:\(e.1)\r\n"
            + "DTSTART:\(stamp(e.2))\r\nEND:VEVENT\r\n"
        }.joined()
        return "BEGIN:VCALENDAR\r\nVERSION:2.0\r\n\(body)END:VCALENDAR\r\n"
    }

    /// (name, calendar text) for the Moodle widget. Third value = hours from now.
    static let moodle: [(String, String)] = [
        ("M1 No events", ics([])),
        ("M2 One deadline", ics([("Lab report is due", "Part IA Engineering", 50)])),
        ("M3 Ten deadlines (paging)", ics((0..<10).map { ("Exercise \($0) is due", "Course \($0)", Double(30 + $0 * 24)) })),
        ("M4 Long titles; lectures must be hidden", ics([
            ("Structural Design Coursework Part B Final Submission Including Calculations is due",
             "Part IA Structural Design and Materials", 40),
            ("Lecture: Thermofluids", "Part IA Thermofluids", 45),
            ("Quiz 3 closes", "Part IA Mathematics", 100)])),
        ("M5 Urgency colours; past must vanish", ics([
            ("Past thing is due", "Old", -5), ("Very soon is due", "Now", 3), ("Next week is due", "Later", 200)])),
        ("M6 Folded line + escaped comma", "BEGIN:VCALENDAR\r\nBEGIN:VEVENT\r\nUID:f@test\r\nSUMMARY:Folded title that continues\r\n  on the next line\\, then is due\r\nCATEGORIES:Course\\, with comma\r\nDTSTART:\(stamp(70))\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n"),
        ("M7 Not a calendar (expect error text)", "hello"),
        ("M8 All-day deadline (date only)", "BEGIN:VCALENDAR\r\nBEGIN:VEVENT\r\nUID:ad@test\r\nSUMMARY:Essay is due\r\nCATEGORIES:Part IA English\r\nDTSTART;VALUE=DATE:\(dateOnly(3))\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n"),
        ("M9 TZID time (read as local)", "BEGIN:VCALENDAR\r\nBEGIN:VEVENT\r\nUID:tz@test\r\nSUMMARY:Problem sheet is due\r\nCATEGORIES:Part IA Maths\r\nDTSTART;TZID=Europe/London:\(localStamp(30))\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n"),
        ("M10 Recurring event: same UID, three dates; one exact duplicate (shows 3)", "BEGIN:VCALENDAR\r\n" + [26.0, 26.0, 50.0, 74.0].map {
            "BEGIN:VEVENT\r\nUID:weekly@test\r\nSUMMARY:Weekly quiz closes\r\nCATEGORIES:Part IA Physics\r\nDTSTART:\(stamp($0))\r\nEND:VEVENT\r\n"
        }.joined() + "END:VCALENDAR\r\n"),
        ("M11 Unix line endings (LF only)", ics([("LF report is due", "Course LF", 60), ("Second LF is due", "Course LF", 90)])
            .replacingOccurrences(of: "\r\n", with: "\n")),
        ("M12 Event without a title (hidden when Deadlines only)", "BEGIN:VCALENDAR\r\nBEGIN:VEVENT\r\nUID:nt@test\r\nCATEGORIES:Mystery\r\nDTSTART:\(stamp(40))\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n"),
        ("M14 Real-style Moodle UIDs (Medium/Large rows open Moodle; app shows Open in Moodle + submitted tick)", "BEGIN:VCALENDAR\r\n"
            + "BEGIN:VEVENT\r\nUID:123456@www.vle.cam.ac.uk\r\nSUMMARY:Structures exercise is due\r\nCATEGORIES:Part IA Structures\r\nDTSTART:\(stamp(20))\r\nEND:VEVENT\r\n"
            + "BEGIN:VEVENT\r\nUID:123457@www.vle.cam.ac.uk\r\nSUMMARY:Lab report is due\r\nCATEGORIES:Part IA Engineering\r\nDTSTART:\(stamp(100))\r\nEND:VEVENT\r\n"
            + "BEGIN:VEVENT\r\nUID:no-at-sign\r\nSUMMARY:Event without a Moodle address is due\r\nCATEGORIES:No link expected\r\nDTSTART:\(stamp(130))\r\nEND:VEVENT\r\n"
            + "END:VCALENDAR\r\n"),
        ("M13 Fifty deadlines (paging)", ics((0..<50).map { ("Task \($0) is due", "Course \($0 % 5)", Double(5 + $0 * 12)) })),
    ]

    /// (name, calendar text) for Canvas links, read the way a Canvas link is (/feeds/calendars/…).
    static let canvas: [(String, String)] = [
        ("C1 Canvas assignments: course from [brackets], rows open the assignment; office hours hidden", "BEGIN:VCALENDAR\r\n"
            + "BEGIN:VEVENT\r\nUID:event-assignment-4511\r\nSUMMARY:Essay 1 [ENGL 101]\r\nDTSTART:\(stamp(30))\r\n"
            + "URL;VALUE=URI:https://canvas.example.edu/courses/12/assignments/4511\r\nEND:VEVENT\r\n"
            + "BEGIN:VEVENT\r\nUID:event-calendar-event-88\r\nSUMMARY:Office hours [ENGL 101]\r\nDTSTART:\(stamp(35))\r\nEND:VEVENT\r\n"
            + "BEGIN:VEVENT\r\nUID:event-assignment-override-77\r\nSUMMARY:Quiz 2 (extended) [MATH 200]\r\nDTSTART:\(stamp(80))\r\n"
            + "URL;VALUE=URI:https://canvas.example.edu/courses/34/assignments/77\r\nEND:VEVENT\r\n"
            + "END:VCALENDAR\r\n"),
        ("C2 Canvas oddities: no brackets, no link, bad link, all-day", "BEGIN:VCALENDAR\r\n"
            + "BEGIN:VEVENT\r\nUID:event-assignment-1\r\nSUMMARY:Reading response\r\nDTSTART:\(stamp(50))\r\nEND:VEVENT\r\n"
            + "BEGIN:VEVENT\r\nUID:event-assignment-2\r\nSUMMARY:Lab [CHEM 110]\r\nDTSTART:\(stamp(60))\r\nURL:javascript:alert(1)\r\nEND:VEVENT\r\n"
            + "BEGIN:VEVENT\r\nUID:event-assignment-3\r\nSUMMARY:Project proposal [CS 50]\r\nDTSTART;VALUE=DATE:\(dateOnly(4))\r\nEND:VEVENT\r\n"
            + "END:VCALENDAR\r\n"),
        ("C3 Odd brackets stay as typed: empty [], title that is only [X], nested", "BEGIN:VCALENDAR\r\n"
            + "BEGIN:VEVENT\r\nUID:event-assignment-21\r\nSUMMARY:Draft []\r\nDTSTART:\(stamp(40))\r\nEND:VEVENT\r\n"
            + "BEGIN:VEVENT\r\nUID:event-assignment-22\r\nSUMMARY:[ENGL 101]\r\nDTSTART:\(stamp(44))\r\nEND:VEVENT\r\n"
            + "BEGIN:VEVENT\r\nUID:event-assignment-23\r\nSUMMARY:Essay [ENGL [101]]\r\nDTSTART:\(stamp(48))\r\nEND:VEVENT\r\n"
            + "END:VCALENDAR\r\n"),
    ]

    /// Fixed company lists (OA repo, interview repo) so prep links don't depend on GitHub.
    /// Real folder names: Optiver is in both, AQR only in the OA repo, Revolut only in the interview repo.
    static let prepCompanies: [[String]] = [
        ["optiver", "google", "jpmorgan", "jane-street", "aqr"],
        ["optiver", "google", "jpmorgan", "jane-street", "revolut", "deepmind"],
    ]

    private static func text(_ list: [(String, String)], _ prefix: String) -> Data {
        Data(list.first { $0.0.hasPrefix(prefix) }!.1.utf8)
    }

    // Mixed data for the app's "Use test data" mode.
    static var appDeadlines: (events: [Deadline], message: String?, line: [String]) {
        let events = ["M3", "M4", "M8", "M14"].flatMap { parseDeadlines(text(moodle, $0), deadlinesOnly: true, now: .now).events }
            + parseDeadlines(text(canvas, "C1"), deadlinesOnly: true, now: .now, site: .canvas).events
        return (events.sorted { $0.date < $1.date }, nil, [])
    }
    static var appOpenings: (openings: [Opening], message: String?, line: [String]) {
        let roles = ["O5", "O7", "O18", "O19"].flatMap { parseOpenings(text(openings, $0), keyword: nil, now: .now).openings }
        return (roles, nil, [])
    }
}

// MARK: - Gallery

struct WidgetGallery: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 28) {
                    Text("Each row: the same data at Small, Medium and Large. Sizes and margins approximate the real widget; check the desktop for the final look.")
                        .font(.callout).foregroundStyle(.secondary)

                    header("Internship openings")
                    ForEach(TestFixtures.openings, id: \.0) { name, text in
                        let r = parseOpenings(Data(text.utf8), keyword: nil, now: .now)
                        let entry = OpeningsEntry(date: .now, openings: r.openings, message: r.message)
                        caseRow(name) { OpeningsView(interestsOverride: Set(ItemKind.roleKinds), entry: entry, familyOverride: $0, filterOverride: .some(nil)) }
                    }
                    let mixed = parseOpenings(Data(TestFixtures.openings[4].1.utf8), keyword: nil, now: .now)
                    let mixedEntry = OpeningsEntry(date: .now, openings: mixed.openings, message: nil)
                    let every = parseOpenings(Data(TestFixtures.openings.first { $0.0.hasPrefix("O19") }!.1.utf8), keyword: nil, now: .now)
                    let everyEntry = OpeningsEntry(date: .now, openings: every.openings, message: nil)
                    caseRow("O5 page 2") { OpeningsView(interestsOverride: Set(ItemKind.roleKinds), entry: mixedEntry, familyOverride: $0, pageOverride: 1, filterOverride: .some(nil)) }
                    caseRow("O5 last page (▼ must be dimmed; Small: the arrow goes back to the first page)") { OpeningsView(interestsOverride: Set(ItemKind.roleKinds), entry: mixedEntry, familyOverride: $0, pageOverride: 999, filterOverride: .some(nil)) }
                    ForEach(ItemKind.roleKinds) { k in
                        caseRow("O19 filtered to \(k.rawValue) (small: the filter capsule must fit beside the arrow and ☆)") { OpeningsView(interestsOverride: Set(ItemKind.roleKinds), entry: everyEntry, familyOverride: $0, filterOverride: .some(k)) }
                    }
                    let dated = parseOpenings(Data(TestFixtures.openings.first { $0.0.hasPrefix("O22") }!.1.utf8), keyword: nil, now: .now)
                    caseRow("O22 filtered to Spring weeks (Medium and Large: \"Posted\" and the date on the right of the two Both rows only)") {
                        OpeningsView(interestsOverride: Set(ItemKind.roleKinds), entry: OpeningsEntry(date: .now, openings: dated.openings, message: nil),
                                     familyOverride: $0, filterOverride: .some(.spring))
                    }
                    let listWarning = openingsWarning(updated: nil, problem: LoadProblem(text: "Couldn't reach the internships list.", reason: "Couldn't reach the list.",
                                                                                         savedAt: .now.addingTimeInterval(-3 * 3600)), now: .now)
                    caseRow("O22 offline (one-line warning above the rows; Small: only how old the list is, and rows that start \"By\" and the date, with no city)") {
                        OpeningsView(interestsOverride: Set(ItemKind.roleKinds), entry: OpeningsEntry(date: .now, openings: dated.openings, message: listWarning?.message, line: listWarning?.line ?? []),
                                     familyOverride: $0, filterOverride: .some(nil))
                    }
                    caseRow("O5 Star on (shows only roles starred in the app; else 'No starred roles')") {
                        OpeningsView(interestsOverride: Set(ItemKind.roleKinds), entry: mixedEntry, familyOverride: $0, filterOverride: .some(nil), starredOnlyOverride: true)
                    }
                    caseRow("O5 with keyword filter \"quant\" (only Quant rows)") {
                        let r = parseOpenings(Data(TestFixtures.openings[4].1.utf8), keyword: "quant", now: .now)
                        OpeningsView(interestsOverride: Set(ItemKind.roleKinds), entry: OpeningsEntry(date: .now, openings: r.openings, message: r.message),
                                     familyOverride: $0, filterOverride: .some(nil))
                    }
                    let springOnly = parseOpenings(Data(TestFixtures.openings[7].1.utf8), keyword: nil, now: .now)
                    caseRow("O8 filtered to Quant (expect empty message)") {
                        OpeningsView(interestsOverride: Set(ItemKind.roleKinds), entry: OpeningsEntry(date: .now, openings: springOnly.openings, message: nil),
                                     familyOverride: $0, filterOverride: .some(.quant))
                    }
                    caseRow("No feed URL set") {
                        OpeningsView(interestsOverride: Set(ItemKind.roleKinds), entry: OpeningsEntry(date: .now, openings: [], message: noFeedMessage),
                                     familyOverride: $0)
                    }

                    header("Moodle deadlines")
                    ForEach(TestFixtures.moodle, id: \.0) { name, text in
                        let r = parseDeadlines(Data(text.utf8), deadlinesOnly: true, now: .now)
                        caseRow(name) { DeadlinesView(entry: DeadlinesEntry(date: .now, events: r.events, message: r.message), familyOverride: $0) }
                    }
                    let ten = parseDeadlines(Data(TestFixtures.moodle[2].1.utf8), deadlinesOnly: true, now: .now)
                    let tenEntry = DeadlinesEntry(date: .now, events: ten.events, message: nil)
                    caseRow("M3 page 2") { DeadlinesView(entry: tenEntry, familyOverride: $0, pageOverride: 1) }
                    caseRow("M3 last page (▼ must be dimmed)") { DeadlinesView(entry: tenEntry, familyOverride: $0, pageOverride: 999) }
                    let moodleWarning = calendarWarning([LoadProblem(text: "Couldn't reach Moodle.", reason: "Couldn't reach it.", source: "Moodle",
                                                                     savedAt: .now.addingTimeInterval(-3 * 3600))], unreadable: 0)
                    caseRow("M3 offline (one-line warning above the rows; Small: only Moodle and how old it is)") {
                        DeadlinesView(entry: DeadlinesEntry(date: .now, events: ten.events, message: moodleWarning?.message, line: moodleWarning?.line ?? []), familyOverride: $0)
                    }
                    let all = parseDeadlines(Data(TestFixtures.moodle[3].1.utf8), deadlinesOnly: false, now: .now)
                    caseRow("M4 with Deadlines only OFF (lecture shows)") {
                        DeadlinesView(entry: DeadlinesEntry(date: .now, events: all.events, message: nil), familyOverride: $0)
                    }
                    caseRow("No calendar link set") {
                        DeadlinesView(entry: DeadlinesEntry(date: .now, events: [], message: noCalendarMessage), familyOverride: $0)
                    }

                    header("Canvas deadlines")
                    ForEach(TestFixtures.canvas, id: \.0) { name, text in
                        let r = parseDeadlines(Data(text.utf8), deadlinesOnly: true, now: .now, site: .canvas)
                        caseRow(name) { DeadlinesView(entry: DeadlinesEntry(date: .now, events: r.events, message: r.message), familyOverride: $0) }
                    }
                }
                .padding()
            }
            .navigationTitle("Widget test gallery")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .frame(minWidth: 1000, minHeight: 700)
        .background(.background)   // solid, so the window behind doesn't show through the previews
    }

    private func header(_ title: String) -> some View {
        Text(title).font(.title2.bold()).padding(.top, 8)
    }

    private func caseRow<V: View>(_ name: String, @ViewBuilder content: @escaping (WidgetFamily) -> V) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(name).font(.headline)
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 16) {
                    ForEach([WidgetFamily.systemSmall, .systemMedium, .systemLarge], id: \.self) { family in
                        // Tiles are pictures: ▲▼ and filter taps would change the real widgets' shared state.
                        tile(family, content(family)).allowsHitTesting(false)
                    }
                }
            }
        }
    }

    /// A widget-sized, widget-shaped frame with the system's content margins.
    private func tile<V: View>(_ family: WidgetFamily, _ content: V) -> some View {
        #if os(macOS)
        let (small, wide, tall, margin): (CGFloat, CGFloat, CGFloat, CGFloat) = (170, 364, 382, 11)
        #else
        let (small, wide, tall, margin): (CGFloat, CGFloat, CGFloat, CGFloat) = (158, 338, 354, 16)
        #endif
        let size: CGSize = switch family {
        case .systemSmall: CGSize(width: small, height: small)
        case .systemMedium: CGSize(width: wide, height: small)
        default: CGSize(width: wide, height: tall)
        }
        return content
            .padding(margin)
            .frame(width: size.width, height: size.height)
            .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(.background.secondary))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(.separator))
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}
#endif
