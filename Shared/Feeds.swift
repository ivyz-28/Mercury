// Feeds.swift
// Shared by the app and the widgets: data models, the .ics parser, feed loading and colours.

import CryptoKit
import Foundation
import SwiftUI

// MARK: - Model

/// Which course system a calendar link comes from.
enum CourseSite: String {
    case moodle = "Moodle", canvas = "Canvas"

    /// Canvas calendar feeds live under /feeds/calendars/; everything else is treated as Moodle.
    init(url: URL) { self = url.path.contains("/feeds/calendars/") ? .canvas : .moodle }

    var kind: ItemKind { self == .canvas ? .canvas : .moodle }
}

struct Deadline: Identifiable {
    var id: String       // the event's UID (start time added only for recurring events): see ICS.parse
    let title: String
    let course: String?
    let date: Date
    var allDay = false   // date-only event: `date` is the end of that day
    var uid = ""         // Moodle: "<event id>@<moodle address>"; Canvas: "event-assignment-<id>"
    var site = CourseSite.moodle
    var link: URL? = nil // the event's own web page, when the feed gives one (Canvas does)
    var start: Date? = nil   // the calendar's own start; `date` differs for all-day and midnight deadlines (see ICS.parse)

    /// Where "Open in Moodle/Canvas" goes: the event's own page if the feed gave one, else Moodle's calendar for that day,
    /// where each event has a "Go to activity" button to the submission page.
    /// shortcut: Moodle's export has no direct activity link, so this is one click away; the feed would need a URL field to skip it.
    var pageURL: URL? {
        if let link { return link }
        guard site == .moodle, let at = uid.firstIndex(of: "@") else { return nil }
        var c = URLComponents(string: "https://" + uid[uid.index(after: at)...] + "/calendar/view.php")
        c?.queryItems = [URLQueryItem(name: "view", value: "day"),
                         URLQueryItem(name: "time", value: String(Int((start ?? date).timeIntervalSince1970)))]
        return c?.url
    }

    // shortcut: keyword match on Moodle's wording ("... is due", "... closes"); tune the list if items are missed.
    /// Title without Moodle's " is due" suffix: the date line already says when it's due.
    var displayTitle: String {
        title.hasSuffix(" is due") ? String(title.dropLast(7)) : title
    }

    var isDeadline: Bool {
        // Canvas marks assignments (and quizzes, which are assignments) in the UID; other events are plain calendar entries.
        if site == .canvas { return uid.contains("assignment") }
        let t = title.lowercased()
        return ["due", "closes", "deadline"].contains { t.contains($0) }
    }
}

// MARK: - .ics parser

enum ICS {
    /// `onUnreadable` is called once for each event left out because it has no usable date or is cut off.
    static func parse(_ text: String, onUnreadable: () -> Void = {}) -> [Deadline] {
        // RFC 5545 line folding: a line starting with a space or tab continues the previous line.
        var lines: [String] = []
        for sub in text.split(whereSeparator: \.isNewline) {
            let line = String(sub)
            if line.first == " " || line.first == "\t", !lines.isEmpty {
                lines[lines.count - 1].append(contentsOf: line.dropFirst())
            } else {
                lines.append(line)
            }
        }

        var out: [Deadline] = []
        var inEvent = false, inAlarm = false   // an alarm inside an event has its own SUMMARY, which isn't the title
        var summary = "", uid = ""
        var course: String?
        var link: URL?
        var start: Date?
        var allDay = false, repeating = false, cancelled = false

        for line in lines {
            switch line.trimmingCharacters(in: .whitespaces).uppercased() {
            case "BEGIN:VEVENT":
                inEvent = true; inAlarm = false; summary = ""; uid = ""; course = nil; link = nil; start = nil
                allDay = false; repeating = false; cancelled = false
                continue
            case "BEGIN:VALARM": inAlarm = true; continue
            case "END:VALARM": inAlarm = false; continue
            case "END:VEVENT":
                if inEvent, let start, !cancelled {
                    // Keyed on the UID so a moved due date keeps its submitted tick. The dates of a repeating event
                    // share one UID, so theirs adds the start time. Decided per event, not by how many dates the
                    // export happens to list, so a tick never moves when other dates come and go.
                    let id = uid.isEmpty || repeating ? "\(uid.isEmpty ? summary : uid)|\(start.timeIntervalSince1970)" : uid
                    // An all-day deadline is due by the end of its day. One due at exactly midnight is due the night
                    // before: show it as 23:59 that day, not "12:00 am" on the next.
                    let t = Calendar.current.dateComponents([.hour, .minute, .second], from: start)
                    let midnight = !allDay && t.hour == 0 && t.minute == 0 && t.second == 0
                    out.append(Deadline(id: id, title: summary, course: course,
                                        date: allDay ? endOfDay(start) : midnight ? start.addingTimeInterval(-1) : start,
                                        allDay: allDay, uid: uid, link: link, start: start))
                } else if inEvent, !cancelled {
                    onUnreadable()
                }
                inEvent = false
                continue
            default:
                break
            }
            guard inEvent, !inAlarm, let colon = line.firstIndex(of: ":") else { continue }

            // "DTSTART;TZID=Europe/London:2026..." -> key "DTSTART", parameter "TZID=Europe/London"
            let parts = line[..<colon].split(separator: ";")
            let key = parts.first.map { $0.uppercased() } ?? ""
            let value = String(line[line.index(after: colon)...])

            switch key {
            case "SUMMARY":    summary = unescape(value)
            case "CATEGORIES": course = unescape(value)
            case "UID":        uid = value
            case "URL":        link = URL(string: value).flatMap { $0.scheme == "https" && !isCalendarLink($0) ? $0 : nil }   // web pages only
            case "DTSTART":
                let zone = parts.dropFirst().first { $0.uppercased().hasPrefix("TZID=") }
                    .flatMap { TimeZone(identifier: $0.dropFirst(5).trimmingCharacters(in: CharacterSet(charactersIn: "\""))) }
                start = parseDate(value, zone: zone); allDay = !value.uppercased().contains("T")
            case "RRULE", "RECURRENCE-ID": repeating = true
            case "STATUS":     cancelled = value.uppercased() == "CANCELLED"
            default:           break
            }
        }
        if inEvent { onUnreadable() }   // the download stopped inside an event
        // shortcut: a repeating event shows only the date the export lists (no RRULE expansion, EXDATE ignored);
        // Moodle and Canvas list every date as its own event, so expand RRULE only if another calendar needs it.
        // A UID listed at several times without being marked repeating (a broken export) still shows each one.
        let startsPerUID = Dictionary(grouping: out.filter { !$0.uid.isEmpty && $0.id == $0.uid }, by: \.uid)
            .mapValues { Set($0.map(\.date)).count }
        return out.map { d in
            guard (startsPerUID[d.uid] ?? 0) > 1 else { return d }
            var d = d
            d.id = "\(d.uid)|\(d.start!.timeIntervalSince1970)"
            return d
        }
    }

    /// A private calendar link (Moodle's holds a token, Canvas's is one) isn't an event's page, and mustn't reach a notification.
    private static func isCalendarLink(_ url: URL) -> Bool {
        url.query?.contains("authtoken") == true || url.path.contains("/feeds/calendars/") || url.pathExtension == "ics"
    }

    /// One pass, so an escaped backslash followed by "n" (\\n in the file) stays a backslash and an "n".
    private static func unescape(_ s: String) -> String {
        var out = "", escaped = false
        for ch in s {
            if escaped { out.append(ch == "n" || ch == "N" ? " " : ch); escaped = false }
            else if ch == "\\" { escaped = true }
            else { out.append(ch) }
        }
        return out
    }

    /// "20270110T235900Z" (UTC), "20270110T2359" (seconds left out), "20270110" (all day), in the event's own time
    /// zone (TZID) or this Mac's. Read from the digits rather than with a DateFormatter: no formatter per event
    /// (slow on big calendars), and safe while several calendars load at once. Impossible days (30 Feb) give nil.
    static func parseDate(_ v: String, zone: TimeZone? = nil) -> Date? {
        let v = v.trimmingCharacters(in: .whitespaces).uppercased()
        let halves = v.split(separator: "T", omittingEmptySubsequences: false)
        let day = halves[0], time = halves.count > 1 ? halves[1].prefix { $0.isASCII && $0.isNumber } : ""
        guard day.count == 8, day.allSatisfy({ $0.isASCII && $0.isNumber }), halves.count <= 2,
              halves.count == 1 || [4, 6].contains(time.count) else { return nil }
        func number(_ s: Substring, _ from: Int, _ length: Int) -> Int { Int(s.dropFirst(from).prefix(length))! }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = v.hasSuffix("Z") ? TimeZone(identifier: "UTC")! : zone ?? Calendar.current.timeZone
        var c = DateComponents(year: number(day, 0, 4), month: number(day, 4, 2), day: number(day, 6, 2))
        guard c.isValidDate(in: cal) else { return nil }   // checked before the time: 02:30 on the day the clocks go forward is still a time
        if !time.isEmpty { (c.hour, c.minute, c.second) = (number(time, 0, 2), number(time, 2, 2), time.count == 6 ? number(time, 4, 2) : 0) }
        return cal.date(from: c)
    }
}

// MARK: - Fetching

/// Accepts https URLs. Debug builds also accept data: URLs, so test feeds can be pasted straight into a widget.
func feedURL(_ string: String?) -> URL? {
    guard let s = string?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty,
          let url = URL(string: s) else { return nil }
    #if DEBUG
    if url.scheme == "data" { return url }
    #endif
    // Calendar apps hand out webcal:// links, and some copies are http://; Moodle and Canvas both serve them over https.
    if ["webcal", "http"].contains(url.scheme?.lowercased() ?? ""), var c = URLComponents(url: url, resolvingAgainstBaseURL: false) {
        c.scheme = "https"
        return c.url
    }
    return url.scheme?.lowercased() == "https" ? url : nil
}


/// Shown when no link is set, in the app's Settings or the widget's own.
let noCalendarMessage = "Open Mercury, click Settings, and paste your Moodle or Canvas calendar link."
let noFeedMessage = "Open Mercury, click Settings, and paste the internships list link."

/// Calendar links pasted together, one per line or separated by spaces (not commas: debug data: links contain them).
func calendarLinks(_ string: String?) -> [String] {
    (string ?? "").split(whereSeparator: \.isWhitespace).map(String.init)
}

/// Loads every calendar link (Moodle and Canvas alike) and merges them, soonest first.
/// `maxAge`: use a saved copy up to this many seconds old instead of downloading (see FeedCache.widgetMaxAge).
/// `message` is the warning in full, `line` what the widgets can show of it in one line (see `warningLine`).
func loadDeadlines(urlString: String?, deadlinesOnly: Bool, maxAge: TimeInterval = 0,
                   defaults: UserDefaults = SharedStore.defaults) async -> (events: [Deadline], message: String?, line: [String]) {
    var seenLinks = Set<String>()
    let links = calendarLinks(urlString).filter { seenLinks.insert($0).inserted }   // the same link pasted twice loads once
    guard !links.isEmpty else { return ([], noCalendarMessage, []) }
    let results = await withTaskGroup(of: (host: String, events: [Deadline], unreadable: Int, problem: LoadProblem?).self) { group in
        for link in links {
            group.addTask {
                let r = await loadCalendar(link, deadlinesOnly: deadlinesOnly, maxAge: maxAge, defaults: defaults)
                return (feedURL(link)?.host ?? "", r.events, r.unreadable, r.problem)
            }
        }
        return await group.reduce(into: []) { $0.append($1) }
    }
    var seenEvents = Set<String>()
    let warning = calendarWarning(results.compactMap(\.problem), unreadable: results.map(\.unreadable).reduce(0, +))
    // Overlapping exports (two Moodle ranges, say) repeat the same events: keep one of each. Per site, since two
    // Canvas schools can both have an "event-assignment-12".
    // shortcut: submitted ticks are still keyed without the site; add it (with a move of old ticks) if two schools ever clash.
    let events = results.flatMap { r in r.events.map { (r.host, $0) } }
        .filter { seenEvents.insert("\($0.0)|\($0.1.id)").inserted }.map(\.1).sorted { $0.date < $1.date }
    return (events, warning?.message, warning?.line ?? [])
}

/// Calendars with no saved copy come first (their deadlines are missing), then the oldest copy.
func calendarWarning(_ problems: [LoadProblem], unreadable: Int) -> (message: String, line: [String])? {
    var seen = Set<String>()
    let problems = problems.sorted { ($0.savedAt ?? .distantPast) < ($1.savedAt ?? .distantPast) }.filter { seen.insert($0.message).inserted }
    let unread = unreadableMessage(unreadable)
    let parts = problems.map { ($0.short, $0.facts) }
        + (unread.map { [($0, [String($0.dropLast()), "\(unreadable) item\(unreadable == 1 ? "" : "s") not read"])] } ?? [])
    return parts.isEmpty ? nil : ((problems.map(\.message) + [unread].compactMap { $0 }).joined(separator: " "), warningLine(parts))
}

/// The widgets' one-line warning, longest first: they show the first that fits. `facts`: the key fact, then a shorter one.
func warningLine(_ parts: [(full: String, facts: [String])]) -> [String] {
    guard let first = parts.first, let fact = first.facts.first else { return [] }
    return (parts.count == 1 ? [first.full] : [parts.compactMap(\.facts.first).joined(separator: ". ") + ".", "\(fact), +\(parts.count - 1) more"])
        + first.facts
}

/// Said once for all calendars together, so a deadline that's missing because its date is broken doesn't go unnoticed.
func unreadableMessage(_ count: Int) -> String? {
    count == 0 ? nil : count == 1 ? "1 calendar item couldn't be read." : "\(count) calendar items couldn't be read."
}

private func loadCalendar(_ link: String, deadlinesOnly: Bool, maxAge: TimeInterval,
                          defaults: UserDefaults) async -> (events: [Deadline], unreadable: Int, problem: LoadProblem?) {
    guard let url = feedURL(link) else {
        return ([], 0, LoadProblem(text: "One calendar link isn't a web address (it should start with https://).", reason: "", source: "A link"))
    }
    let site = CourseSite(url: url)
    // The count travels with the events: FeedCache takes a message to mean the whole download is unusable.
    let r = await FeedCache.load(url, maxAge: maxAge, defaults: defaults, complete: isWholeCalendar,
                                 offline: LoadProblem(text: "Couldn't reach \(site.rawValue).", reason: "Couldn't reach it.", source: site.rawValue),
                                 broken: LoadProblem(text: "\(site.rawValue) didn't return a calendar. Copy the link again and paste it.",
                                                     reason: "Its link didn't work.", source: site.rawValue)) { data in
        let p = parseDeadlines(data, deadlinesOnly: deadlinesOnly, now: Date.now, site: site)
        return ((p.events, p.unreadable), p.message)
    }
    return (r.0.0, r.0.1, r.1)
}

/// Why a download couldn't be used, and how old the saved copy shown instead is.
struct LoadProblem {
    var text: String           // in full: "Couldn't reach Moodle."
    let reason: String         // the same for the widgets' one line, after the copy's age: "Couldn't reach it."
    var source: String? = nil  // which calendar; nil for the internships list
    var savedAt: Date? = nil   // nil = no saved copy

    var message: String { savedAt.map { "Last updated \($0.formatted(.relative(presentation: .named))). \(text)" } ?? text }
    var short: String { savedAt == nil ? text : "\(facts[0]). \(reason)" }
    /// For `warningLine`: "Moodle updated 3 hr ago", then "Moodle · 3 hr ago" (128 pt at its widest, all that Small has), then "Updated 3 hr ago".
    var facts: [String] {
        guard let savedAt else {
            return [text.prefix { $0 != "." && $0 != "(" }.trimmingCharacters(in: .whitespaces)] + (source.map { ["\($0) didn't load"] } ?? [])
        }
        // "3 hr ago" in every region: some write "24 mins ago" or "24 min. ago", which is too wide for the small widget.
        let style = Date.RelativeFormatStyle(presentation: .named, unitsStyle: .abbreviated, locale: Locale(identifier: "en_GB"))
        let age = savedAt.formatted(style)
        return (source.map { ["\($0) updated \(age)", "\($0) · \(age)"] } ?? []) + ["Updated \(age)"]
    }
}

/// The last good download of each link, kept in the shared store, so going offline (or a site having a bad day)
/// shows the old copy with "last updated X ago" instead of emptying the app and widgets.
enum FeedCache {
    /// Every tap on a widget button makes WidgetKit load the widget again, and Moodle forbids caching, so each tap
    /// downloaded every calendar. Well under the widgets' own 30-minute refresh, which still downloads.
    static let widgetMaxAge: TimeInterval = 5 * 60

    /// Downloads `url` and parses it; if that fails, parses the saved copy and says when it was saved.
    /// `parse` returns a message when the data is unusable, so a login page never replaces a good copy.
    /// Data that isn't `complete` counts as a failed download. Older builds saved such data: it still shows if the download fails.
    static func load<T>(_ url: URL, maxAge: TimeInterval = 0, defaults: UserDefaults = SharedStore.defaults,
                        complete: (Data) -> Bool = { _ in true }, offline: LoadProblem, broken: LoadProblem,
                        parse: (Data) -> (T, String?)) async -> (T, LoadProblem?) {
        let saved = defaults.dictionary(forKey: key(url)).flatMap { d in
            (d["data"] as? Data).flatMap { data in (d["at"] as? Date).map { (data: data, at: $0) } }
        }
        if let saved, (0..<maxAge).contains(Date.now.timeIntervalSince(saved.at)) {
            let result = parse(saved.data)
            if result.1 == nil, complete(saved.data) { return (result.0, nil) }
        }
        let fresh = try? await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 15))
        var problem = offline
        if let (data, response) = fresh {
            let status = (response as? HTTPURLResponse)?.statusCode ?? 200   // debug data: URLs have none
            problem = status >= 500 || status == 429 ? offline : broken      // a site that's down or busy says nothing about the link
            if status == 200 {
                let result = parse(data)
                if let message = result.1 {
                    problem.text = message
                } else if complete(data) {
                    save(data, for: url, in: defaults)
                    return (result.0, nil)
                } else {
                    problem = offline   // cut off on the way: nothing wrong with the link
                }
            }
        }
        guard let saved else { return (parse(Data()).0, problem) }
        problem.savedAt = saved.at
        return (parse(saved.data).0, problem)
    }

    private static func save(_ data: Data, for url: URL, in defaults: UserDefaults) {
        guard url.scheme == "https" else { return }   // debug data: links are already on the device
        defaults.set(["data": data, "at": Date.now], forKey: key(url))
    }

    /// A hash, not the link itself: calendar links are private.
    private static func key(_ url: URL) -> String { "cache." + digest(url.absoluteString) }

    static func digest(_ s: String) -> String {
        SHA256.hash(data: Data(s.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
    }
}

/// A calendar's text, without a byte order mark or blank space around it.
/// Lenient: a stray non-UTF-8 byte becomes "�" instead of emptying the whole calendar.
private func calendarText(_ data: Data) -> String {
    String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines.union(["\u{FEFF}"]))
}

/// False for a calendar cut off on the way. URLSession can't always tell: a chunked download without its last chunk,
/// or one with no stated length, arrives as a success. Whatever a badly set up site adds after the end doesn't matter.
private func isWholeCalendar(_ data: Data) -> Bool {
    calendarText(data).uppercased().split(whereSeparator: \.isNewline).last { $0.hasPrefix("BEGIN:") || $0.hasPrefix("END:") }?
        .hasPrefix("END:VCALENDAR") == true
}

/// Everything after the download: also used by the debug test gallery.
func parseDeadlines(_ data: Data, deadlinesOnly: Bool, now: Date, site: CourseSite = .moodle)
    -> (events: [Deadline], message: String?, unreadable: Int) {
    let text = calendarText(data)
    // Not only at the very start: a badly set up site can print a notice first. A web page that mentions a calendar isn't one.
    let start = text.prefix(9).lowercased()
    guard !start.hasPrefix("<!doctype"), !start.hasPrefix("<html"), text.range(of: "BEGIN:VCALENDAR", options: .caseInsensitive) != nil else {
        return ([], "\(site.rawValue) didn't return a calendar. Copy the link again and paste it.", 0)
    }
    var seen = Set<String>(), unreadable = 0
    var events = ICS.parse(text, onUnreadable: { unreadable += 1 }).filter { $0.date > now && seen.insert($0.id).inserted }   // drop exact duplicates
        .map { d -> Deadline in
            var d = d
            d.site = site
            // Canvas puts the course in brackets at the end of the title: "Essay 1 [ENGL 101]".
            if site == .canvas, d.course == nil, d.title.hasSuffix("]"), let open = d.title.lastIndex(of: "[") {
                let title = d.title[..<open].trimmingCharacters(in: .whitespaces)
                let course = d.title[d.title.index(after: open)..<d.title.index(before: d.title.endIndex)].trimmingCharacters(in: .whitespaces)
                // Only split when both halves are real ("[]", a title that is only "[X]", or nested brackets stay as typed).
                if !title.isEmpty, !course.isEmpty, !course.contains("["), !course.contains("]"), !title.contains("[") {
                    d = Deadline(id: d.id, title: title, course: course,
                                 date: d.date, allDay: d.allDay, uid: d.uid, site: site, link: d.link, start: d.start)
                }
            }
            return d
        }
    if deadlinesOnly { events = events.filter(\.isDeadline) }
    return (events.sorted { $0.date < $1.date }, nil, unreadable)
}

// MARK: - Model

struct Opening: Codable, Identifiable, Equatable {
    let firm: String
    let role: String
    let type: String?     // e.g. "Spring week", "Internship"
    let closes: Date?     // nil = rolling / no published deadline
    let posted: Date?     // when the role was listed (the auto feed has no deadlines)
    var location: String? = nil   // e.g. "London, UK" or "London, UK / Bristol, UK +1"
    var url: String? = nil        // application page
    // For RoleFilters, only when the source says (feed script from build 48; not Reed's roles).
    var locations: [String]? = nil    // every place, when `location` had to leave some out
    var terms: [String]? = nil        // e.g. ["Summer 2027"]
    var degrees: [String]? = nil      // e.g. ["Bachelor's", "Master's"]
    var sponsorship: String? = nil    // e.g. "Offers Sponsorship"

    /// The application page, only if it's a web link (the feed is outside data).
    var applyURL: URL? {
        guard let url, let u = URL(string: url.trimmingCharacters(in: .whitespaces)),
              ["http", "https"].contains(u.scheme?.lowercased() ?? "") else { return nil }
        return u
    }

    /// First city only, for tight spaces: "London" or "London & more".
    var shortLocation: String? {
        guard let location, !location.isEmpty else { return nil }
        let city = location.split(separator: "/").first?.split(separator: ",").first?
            .trimmingCharacters(in: .whitespaces) ?? location
        return location.contains("/") || location.contains("+") ? "\(city) & more" : city
    }
    /// Firm + role + application link: stays the same when the closing date changes or passes,
    /// so stars, hides and applied ticks stay attached.
    var id: String { "\(firm)|\(role)|\(url ?? "")" }
    /// The ID before build 34 (it included the closing date); RoleStore.migrate moves saved marks off it.
    /// One row per role and place: the same role in two cities shows twice (and shares its star).
    var rowID: String { "\(id)|\(location ?? "")" }
    var legacyID: String { "\(firm)|\(role)|\(closes?.timeIntervalSince1970 ?? 0)" }
}

extension Opening {
    private enum Keys: String, CodingKey { case firm, role, type, closes, posted, location, url, locations, terms, degrees, sponsorship }

    /// Lenient: an empty or missing date means none ("closes": "" is a rolling role). A missing firm or role,
    /// or a date that isn't yyyy-MM-dd, throws, and parseOpenings skips just that entry.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        func date(_ key: Keys) throws -> Date? {
            guard let s = try c.decodeIfPresent(String.self, forKey: key)?.trimmingCharacters(in: .whitespaces), !s.isEmpty
            else { return nil }
            guard let d = Opening.dayFormat.date(from: s) else {
                throw DecodingError.dataCorruptedError(forKey: key, in: c, debugDescription: "Not yyyy-MM-dd: \(s)")
            }
            return d
        }
        self.init(firm: try c.decode(String.self, forKey: .firm), role: try c.decode(String.self, forKey: .role),
                  type: try? c.decodeIfPresent(String.self, forKey: .type), closes: try date(.closes), posted: try date(.posted),
                  location: try? c.decodeIfPresent(String.self, forKey: .location),
                  url: try? c.decodeIfPresent(String.self, forKey: .url),
                  locations: try? c.decodeIfPresent([String].self, forKey: .locations),
                  terms: try? c.decodeIfPresent([String].self, forKey: .terms),
                  degrees: try? c.decodeIfPresent([String].self, forKey: .degrees),
                  sponsorship: try? c.decodeIfPresent(String.self, forKey: .sponsorship))
    }

    /// Written the way the feed writes it, so the reader above loads it back (starred roles are saved like this).
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        // Dates are midnight in the time zone they were read in, and the Mac may have moved since. 13 hours after
        // midnight, UTC is on that same day for every zone from UTC-10 to UTC+13, wherever the Mac is now.
        func day(_ date: Date) -> String { date.addingTimeInterval(13 * 3600).formatted(.iso8601.year().month().day()) }
        try c.encode(firm, forKey: .firm)
        try c.encode(role, forKey: .role)
        try c.encodeIfPresent(type, forKey: .type)
        try c.encodeIfPresent(closes.map(day), forKey: .closes)
        try c.encodeIfPresent(posted.map(day), forKey: .posted)
        try c.encodeIfPresent(location, forKey: .location)
        try c.encodeIfPresent(url, forKey: .url)
        try c.encodeIfPresent(locations, forKey: .locations)
        try c.encodeIfPresent(terms, forKey: .terms)
        try c.encodeIfPresent(degrees, forKey: .degrees)
        try c.encodeIfPresent(sponsorship, forKey: .sponsorship)
    }

    static let dayFormat: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
}

/// Decodes one list entry without failing the whole list.
struct Lenient<T: Decodable>: Decodable {
    let value: T?
    init(from decoder: Decoder) throws { value = try? T(from: decoder) }
}

// MARK: - Fetching

func loadOpenings(urlString: String?, keyword: String?, maxAge: TimeInterval = 0) async -> (openings: [Opening], message: String?, line: [String]) {
    guard let url = feedURL(urlString) else {
        return ([], noFeedMessage, [])
    }
    let r = await FeedCache.load(url, maxAge: maxAge,
                                 offline: LoadProblem(text: "Couldn't reach the internships list.", reason: "Couldn't reach the list."),
                                 broken: LoadProblem(text: "The internships list link didn't work. Copy the link again and paste it in Settings.",
                                                     reason: "The list's link didn't work.")) { data in
        let p = parseOpenings(data, keyword: keyword, now: Date.now)
        return ((p.openings, feedUpdated(data)), p.message)
    }
    let warning = openingsWarning(updated: r.0.1, problem: r.1, now: Date.now)
    return (r.0.0, warning?.message, warning?.line ?? [])
}

/// When the feed script last ran, which it writes on the first role as "feed_updated". nil for a list made by hand
/// or by an older script. Not worked out from the newest role: a quiet week isn't a broken list.
func feedUpdated(_ data: Data) -> Date? {
    struct Stamp: Decodable { let feed_updated: String? }
    let first = (try? JSONDecoder().decode([Lenient<Stamp>].self, from: data))?.first?.value
    return first?.feed_updated.flatMap { try? Date($0, strategy: .iso8601) }
}

/// A failed download, or a list that is 2 days old (the script runs every 6 hours; no warning when its age isn't known).
/// With both, it gives the list's own age, the older of the two, and still says why the download failed.
func openingsWarning(updated: Date?, problem: LoadProblem?, now: Date) -> (message: String, line: [String])? {
    guard let updated, now.timeIntervalSince(updated) >= 2 * 86400 else {
        return problem.map { ($0.message, warningLine([($0.short, $0.facts)])) }
    }
    let day = dateText(updated, now: now), missing = "New roles may be missing."
    let noYear = updated.formatted(.dateTime.day().month(.abbreviated))   // "22 Dec 2026", in January, is too wide for Small
    return ("Not updated since \(day). \(problem?.text ?? missing)",
            warningLine([("Updated \(day). \(problem?.reason ?? missing)", ["Updated \(day)", "Updated \(noYear)"])]))
}

/// Everything after the download: also used by the debug test gallery.
func parseOpenings(_ data: Data, keyword: String?, now: Date) -> (openings: [Opening], message: String?) {
    // One bad entry (a typo in manual.json, say) is skipped; the rest still show.
    guard let entries = try? JSONDecoder().decode([Lenient<Opening>].self, from: data) else {
        return ([], "The internships list link doesn't point to a list of roles. Copy the link again and paste it in Settings.")
    }
    let all = entries.compactMap(\.value)
    if all.isEmpty && !entries.isEmpty { return ([], "No roles in the internships list could be read.") }
    return (filterOpenings(all, keyword: keyword, now: now), nil)
}

/// Keeps roles still open (closing today or later, or rolling), matching the keyword; soonest deadline first.
func filterOpenings(_ all: [Opening], keyword: String?, now: Date) -> [Opening] {
    let today = Calendar.current.startOfDay(for: now)
    var seen = Set<String>()
    return all
        .filter { seen.insert($0.rowID).inserted }   // the same role listed twice shows once (but once per city)
        .filter { ($0.closes ?? .distantFuture) >= today }
        .filter { $0.matches(keyword: keyword) }
        .sorted { a, b in
            let ca = a.closes ?? .distantFuture, cb = b.closes ?? .distantFuture
            return ca != cb ? ca < cb : (a.postedDay(today: today) ?? .distantPast) > (b.postedDay(today: today) ?? .distantPast)
        }
}


// MARK: - Kinds and colours

/// What an item is. Every view colours items by kind, so the same colour always means the same thing.
enum ItemKind: String, CaseIterable, Identifiable {
    case moodle = "Moodle"
    case canvas = "Canvas"
    case spring = "Spring weeks"
    // STEM
    case quant = "Quant"
    case software = "Software"
    case ai = "AI/ML"
    case hardware = "Hardware"
    case product = "Product"
    case engineering = "Engineering"
    case research = "Research"
    // Non-STEM
    case banking = "Banking & Finance"
    case consulting = "Consulting"
    case law = "Law"
    case policy = "Policy & Government"
    case charity = "Charity"
    case media = "Media & Arts"
    case marketing = "Marketing & Business"
    case other = "Other roles"

    var id: String { rawValue }

    var color: Color {
        switch self {
        case .moodle:      Color(light: 0x5856D6, dark: 0x8E8CF0)   // indigo, lighter in dark mode; not red: red means Urgent
        case .canvas:      Color(light: 0x7A5230, dark: 0xB78A66)   // the system brown in dark mode, darker in light mode
        case .spring:      .purple
        case .quant:       .green
        case .software:    .blue
        case .ai:          .orange
        case .hardware:    Color(hex: 0x00C2E0)   // cyan
        case .product:     Color(hex: 0xFF4FA3)   // pink
        case .engineering: Color(hex: 0x00897B)   // dark teal
        case .research:    Color(hex: 0xA3D10D)   // lime
        case .banking:     Color(hex: 0xE3B000)   // gold
        case .consulting:  Color(hex: 0x0369A1)   // deep sea blue
        case .law:         Color(light: 0x9F1239, dark: 0xFB7185)   // crimson (rose in dark mode)
        case .policy:      Color(light: 0x57534E, dark: 0xA8A29E)   // warm slate (lighter in dark mode)
        case .charity:     Color(hex: 0xC4B5FD)   // lavender
        case .media:       Color(hex: 0x7D8C2A)   // olive
        case .marketing:   Color(hex: 0xD4A373)   // tan
        case .other:       .gray
        }
    }

    /// Short label for tight spaces (small widget filter).
    var shortName: String {
        switch self {
        case .spring: "Spring"
        case .engineering: "Eng"
        case .research: "Research"
        case .banking: "Fin"
        case .consulting: "Consult"
        case .policy: "Policy"
        case .media: "Media"
        case .marketing: "Business"
        case .other: "Other"
        default: rawValue
        }
    }

    /// Coursework from Moodle or Canvas, as opposed to roles.
    var isCoursework: Bool { self == .moodle || self == .canvas }

    static let stem: [ItemKind] = [.quant, .software, .ai, .hardware, .product, .engineering, .research]
    static let nonSTEM: [ItemKind] = [.banking, .consulting, .law, .policy, .charity, .media, .marketing]
    /// Every role type, in the order lists and menus show them.
    static let roleKinds: [ItemKind] = [.spring] + stem + nonSTEM + [.other]

    /// The kinds the internships widget filter steps through (nil = all): only the types you're interested in.
    static var openingFilters: [ItemKind?] { [nil] + roleKinds.filter(Interests.selected.contains) }
}

extension Color {
    /// A colour that changes with light and dark mode, for ones too dark to read on a dark background.
    init(light: UInt32, dark: UInt32) {
        #if os(macOS)
        self.init(nsColor: NSColor(name: nil) { appearance in
            NSColor(Color(hex: appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light))
        })
        #else
        self.init(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(Color(hex: dark)) : UIColor(Color(hex: light)) })
        #endif
    }

    /// 0xRRGGBB. The role colours were picked so no two look alike on light or dark backgrounds.
    init(hex: UInt32) {
        self.init(red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

/// Which role types you want to see, chosen in Settings. Stored in the shared store so the widgets follow it.
enum Interests {
    static let key = "interests"
    /// Every type the automatic feed fills (plus spring weeks and other roles); non-STEM types are opt-in.
    static let defaultRaw = [ItemKind.spring, .quant, .software, .ai, .hardware, .product, .other].map(\.rawValue).joined(separator: "\n")

    static func decode(_ raw: String) -> Set<ItemKind> { Set(raw.split(separator: "\n").compactMap { ItemKind(rawValue: String($0)) }) }
    static func encode(_ kinds: Set<ItemKind>) -> String { ItemKind.roleKinds.filter(kinds.contains).map(\.rawValue).joined(separator: "\n") }

    static var selected: Set<ItemKind> { decode(SharedStore.defaults.string(forKey: key) ?? defaultRaw) }
}

extension Opening {
    /// Kind worked out from the feed's free-text `type` ("Spring week", "Quant internship"). Reed roles go by their
    /// title first: the feed files them under the search that found them, so a "Marketing Intern" found by a finance
    /// search would otherwise be Banking. (SimplifyJobs' types are picked by hand, and better than its titles.)
    var kind: ItemKind {
        if applyURL?.host?.hasSuffix("reed.co.uk") == true {
            let fromTitle = Self.kind(of: role)
            if fromTitle != .other { return fromTitle }
        }
        return Self.kind(of: type ?? "")
    }

    static func kind(of text: String) -> ItemKind {
        // Whole words, so "ai" inside "trainee" or "retail" doesn't count.
        let words = Set(text.lowercased().split(whereSeparator: { !($0.isLetter || $0.isNumber) }).map(String.init))
        // First match wins, so "Software engineering internship" is Software and "Bank spring week" is a spring week.
        // Keep README.md (internship-feed) in step with these lists.
        func any(_ list: Set<String>) -> Bool { !words.isDisjoint(with: list) }
        func pair(_ a: String, _ b: String) -> Bool { words.contains(a) && words.contains(b) }
        if words.contains("spring") && !words.contains("boot") { return .spring }   // not "Spring Boot developer"
        if ["day", "week", "programme", "program", "event"].contains(where: { pair("insight", $0) }) { return .spring }
        if any(["quant", "quants", "quantitative", "trading", "trader"]) { return .quant }
        if any(["law", "legal", "solicitor", "solicitors", "barrister", "pupillage", "paralegal", "compliance"])
            || pair("training", "contract") { return .law }
        if any(["consulting", "consultancy", "consultant"]) { return .consulting }   // "Technology consulting" isn't Software
        if pair("computer", "vision") { return .ai }   // before Software, which "computer" alone means
        if any(["software", "swe", "developer", "developers", "technology", "tech", "cyber", "cybersecurity", "devops",
                "frontend", "backend", "web", "computing", "computer"]) || pair("data", "engineer") || pair("data", "engineering") {
            return .software
        }
        // "AI governance" or "AI policy" is a policy role that mentions AI.
        if any(["ai", "artificial"]) && any(["policy", "governance", "ethics", "regulation"]) { return .policy }
        // Not "data" alone: a Data Analyst or a Data Centre Technician isn't an AI role.
        if any(["ai", "ml", "artificial", "nlp", "llm", "llms"]) || pair("machine", "learning") || pair("deep", "learning")
            || pair("data", "science") || pair("data", "scientist") || pair("data", "scientists") || pair("prompt", "engineer")
            || pair("prompt", "engineering") { return .ai }
        if any(["hardware", "electronics", "electrical", "embedded", "fpga", "asic", "robotics"]) { return .hardware }
        if any(["product"]) { return .product }
        if any(["marketing", "advertising", "brand", "relations", "pr"]) { return .marketing }   // before "public" and "strategy"
        if any(["policy", "government", "parliament", "parliamentary", "politics", "political"])
            || pair("civil", "service") || pair("public", "sector") || pair("public", "affairs") { return .policy }
        if words.contains("strategy") { return .consulting }   // the other consulting words matched above
        if any(["banking", "bank", "finance", "financial", "investment", "markets", "accounting", "accountancy", "accountant",
                "audit", "insurance", "actuarial", "asset", "wealth", "equity", "hedge", "tax", "economics"]) { return .banking }
        if any(["charity", "charities", "nonprofit", "ngo", "volunteering", "humanitarian"])
            || pair("non", "profit") || pair("not", "profit") { return .charity }
        if any(["media", "arts", "art", "journalism", "publishing", "editorial", "film", "tv", "television", "theatre",
                "music", "museum"]) { return .media }
        if any(["business", "sales", "communications", "comms", "hr", "operations", "resources"]) { return .marketing }
        if any(["engineering", "engineer", "engineers", "mechanical", "civil", "aerospace", "chemical", "structural",
                "manufacturing", "materials", "surveying"]) { return .engineering }
        if any(["research", "researcher", "urop", "lab"]) { return .research }
        if any(["vacation"]) { return .law }   // last: an "Engineering vacation scheme" is Engineering
        return .other
    }

    /// The widget's own keyword setting; empty matches everything.
    func matches(keyword: String?) -> Bool {
        let k = keyword?.trimmingCharacters(in: .whitespaces) ?? ""
        return k.isEmpty || matchesSearch(k, in: "\(firm) \(role) \(type ?? "")")
    }

    /// The posting day to sort and judge a role by. Feed dates are UTC, so "tomorrow" counts as today; a date further
    /// ahead is a mistake, or a role that isn't open yet, and counts as no date (it would sit at the top until then).
    func postedDay(today: Date) -> Date? {
        guard let posted, posted <= today.addingTimeInterval(36 * 3600) else { return nil }
        return min(posted, today)
    }

    /// Posted in the last 7 days (today and the 6 before). Roles with no posting date count only if they have a
    /// deadline (ones you added by hand); a job-board role with no dates would otherwise be listed for ever.
    func isRecent(now: Date) -> Bool {
        postedDay(today: Calendar.current.startOfDay(for: now)).map { daysUntil($0, now: now) >= -6 } ?? (closes != nil)
    }

    /// Posted within about a day. The feed only has dates, not times, so this means posted today or yesterday.
    func isNew(now: Date) -> Bool {
        postedDay(today: Calendar.current.startOfDay(for: now)).map { daysUntil($0, now: now) >= -1 } ?? false
    }

    /// Firm name, or a placeholder when the feed left it empty.
    var displayFirm: String {
        firm.trimmingCharacters(in: .whitespaces).isEmpty ? "Unnamed company" : firm
    }
}

/// The last second of `date`'s day. Not start + 86399 s: the days the clocks change are 23 or 25 hours long,
/// and that put all-day deadlines on the wrong day at the end of March and October.
func endOfDay(_ date: Date) -> Date {
    let cal = Calendar.current
    return cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: date))!.addingTimeInterval(-1)
}

/// Words for search, cut the same way for what you type and for the text searched: lowercased, accents dropped,
/// split at anything but letters, digits and + # & . (so "C++", "C#", "S&P" and ".NET" stay words, and "AI/ML" is
/// "ai" + "ml"). A "." or "&" at a word's end, or on its own ("Ernst & Young"), is dropped.
func searchTokens(_ s: String) -> [String] {
    s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        .split(whereSeparator: { !($0.isLetter || $0.isNumber || "+#&.".contains($0)) })
        .map { word in
            var w = Substring(word)
            while w.last == "." || w.last == "&" { w = w.dropLast() }
            while w.first == "&" { w = w.dropFirst() }
            return String(w)
        }
        .filter { $0.contains { $0.isLetter || $0.isNumber } }
}

/// Short forms people type for words the feed spells out.
private let searchAliases = ["swe": "software", "sde": "software"]

/// Every word of `query` starts a word of `text`, so "ai" finds AI roles but not "trainee", and "lon" finds London.
/// The text also counts by its pieces, so "js" finds "Node.js" and ".NET" or "net" finds "ASP.NET" (what you type
/// stays whole, so "S&P" doesn't turn into "s" and "p").
func matchesSearch(_ query: String, in text: String) -> Bool {
    let words = searchTokens(text).flatMap { w -> [String] in
        guard w.contains(where: { $0 == "." || $0 == "&" }) else { return [w] }
        return [w] + w.split(whereSeparator: { $0 == "." || $0 == "&" }).map(String.init)
            + w.indices.filter { w[$0] == "." }.map { String(w[$0...]) }
    }
    return searchTokens(query).allSatisfy { q in
        let alias = searchAliases[q]
        return words.contains { $0.hasPrefix(q) || alias.map($0.hasPrefix) == true }
    }
}

/// Whole calendar days from today to `date` (0 = today, 1 = tomorrow).
func daysUntil(_ date: Date, now: Date) -> Int {
    let cal = Calendar.current
    return cal.dateComponents([.day], from: cal.startOfDay(for: now), to: cal.startOfDay(for: date)).day ?? 0
}

/// Due in under 72 hours. A date-only deadline counts until the end of that day.
func isUrgent(_ date: Date, now: Date, dateOnly: Bool = false) -> Bool {
    let due = dateOnly ? endOfDay(date) : date
    let left = due.timeIntervalSince(now)
    return left >= 0 && left < 72 * 3600
}

/// "18 Dec", or "18 Dec 2030" when it isn't this year; optional weekday and time.
func dateText(_ date: Date, weekday: Bool = false, time: Bool = false, now: Date = .now) -> String {
    var style = Date.FormatStyle().day().month(.abbreviated)
    if weekday { style = style.weekday(.abbreviated) }
    if !Calendar.current.isDate(date, equalTo: now, toGranularity: .year) { style = style.year() }
    if time { style = style.hour().minute() }
    return date.formatted(style)
}

/// Colour for a date: red when urgent (under 72 hours, the same rule as the Urgent badge) or past, orange within a
/// week, otherwise teal. All are darker in light mode, so small dates stay readable (4.5:1 on a widget's background).
func dateColor(_ date: Date, now: Date, dateOnly: Bool = false) -> Color {
    if date < now || isUrgent(date, now: now, dateOnly: dateOnly) { return urgentColor }
    return daysUntil(date, now: now) <= 6 ? weekColor : laterColor
}
/// Made once, not per row and redraw. `weekColor` is also the "Roles closing this week" card's and the app's warnings'.
let weekColor = Color(light: 0xC2410C, dark: 0xFF9F0A)
/// Also the "Urgent" heading's. The system red is only 3.2:1 on a light widget and 4.2:1 on a dark one.
let urgentColor = Color(light: 0xC8102E, dark: 0xFF6961)
private let laterColor = Color(light: 0x0F766E, dark: 0x40C8E0)
