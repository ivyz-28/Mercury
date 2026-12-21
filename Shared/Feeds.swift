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

    /// Where "Open in Moodle/Canvas" goes: the event's own page if the feed gave one, else Moodle's calendar for that day,
    /// where each event has a "Go to activity" button to the submission page.
    /// shortcut: Moodle's export has no direct activity link, so this is one click away; the feed would need a URL field to skip it.
    var pageURL: URL? {
        if let link { return link }
        guard site == .moodle, let at = uid.firstIndex(of: "@") else { return nil }
        var c = URLComponents(string: "https://" + uid[uid.index(after: at)...] + "/calendar/view.php")
        c?.queryItems = [URLQueryItem(name: "view", value: "day"),
                         URLQueryItem(name: "time", value: String(Int(date.timeIntervalSince1970)))]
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
    static func parse(_ text: String) -> [Deadline] {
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
        var inEvent = false
        var summary = "", uid = ""
        var course: String?
        var link: URL?
        var start: Date?
        var allDay = false

        for line in lines {
            if line == "BEGIN:VEVENT" {
                inEvent = true; summary = ""; uid = ""; course = nil; link = nil; start = nil; allDay = false
                continue
            }
            if line == "END:VEVENT" {
                if let start {
                    // Keyed on the UID so a moved due date keeps its submitted tick. Recurring events share a UID,
                    // so for those (and events with no UID) the start time is part of the identity: see below.
                    let id = "\(uid.isEmpty ? summary : uid)|\(start.timeIntervalSince1970)"
                    // An all-day deadline is due by the end of its day, not at midnight before it.
                    out.append(Deadline(id: id, title: summary, course: course,
                                        date: allDay ? endOfDay(start) : start, allDay: allDay, uid: uid,
                                        link: link))
                }
                inEvent = false
                continue
            }
            guard inEvent, let colon = line.firstIndex(of: ":") else { continue }

            // "DTSTART;VALUE=DATE:2026..." -> key "DTSTART"
            let key = line[..<colon].split(separator: ";").first.map { String($0) } ?? ""
            let value = String(line[line.index(after: colon)...])

            switch key {
            case "SUMMARY":    summary = unescape(value)
            case "CATEGORIES": course = unescape(value)
            case "UID":        uid = value
            case "URL":        link = URL(string: value).flatMap { $0.scheme == "https" ? $0 : nil }   // web pages only
            case "DTSTART":    start = parseDate(value); allDay = !value.contains("T")
            default:           break
            }
        }
        // A UID used by only one start time is stable on its own; drop the time from those IDs.
        let startsPerUID = Dictionary(grouping: out.filter { !$0.uid.isEmpty }, by: \.uid).mapValues { Set($0.map(\.date)).count }
        return out.map { d in
            guard startsPerUID[d.uid] == 1 else { return d }
            var d = d
            d.id = d.uid
            return d
        }
    }

    private static func unescape(_ s: String) -> String {
        s.replacingOccurrences(of: "\\n", with: " ")
         .replacingOccurrences(of: "\\N", with: " ")
         .replacingOccurrences(of: "\\,", with: ",")
         .replacingOccurrences(of: "\\;", with: ";")
         .replacingOccurrences(of: "\\\\", with: "\\")
    }

    private static func parseDate(_ v: String) -> Date? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        if v.hasSuffix("Z") {
            f.timeZone = TimeZone(identifier: "UTC")
            f.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        } else if v.contains("T") {
            // shortcut: floating / TZID times are read as device-local time; fine unless you travel.
            f.dateFormat = "yyyyMMdd'T'HHmmss"
        } else {
            f.dateFormat = "yyyyMMdd"   // all-day event
        }
        return f.date(from: v)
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

/// HTTP responses must be 200; non-HTTP ones (debug data: URLs) have no status code.
private func isOK(_ response: URLResponse) -> Bool {
    (response as? HTTPURLResponse).map { $0.statusCode == 200 } ?? true
}


/// Shown when no link is set, in the app's Settings or the widget's own.
let noCalendarMessage = "Open Mercury, click Settings, and paste your Moodle or Canvas calendar link."
let noFeedMessage = "Open Mercury, click Settings, and paste the internships list link."

/// Calendar links pasted together, one per line or separated by spaces (not commas: debug data: links contain them).
func calendarLinks(_ string: String?) -> [String] {
    (string ?? "").split(whereSeparator: \.isWhitespace).map(String.init)
}

/// Loads every calendar link (Moodle and Canvas alike) and merges them, soonest first.
func loadDeadlines(urlString: String?, deadlinesOnly: Bool) async -> (events: [Deadline], message: String?) {
    var seenLinks = Set<String>()
    let links = calendarLinks(urlString).filter { seenLinks.insert($0).inserted }   // the same link pasted twice loads once
    guard !links.isEmpty else { return ([], noCalendarMessage) }
    let results = await withTaskGroup(of: (events: [Deadline], message: String?).self) { group in
        for link in links { group.addTask { await loadCalendar(link, deadlinesOnly: deadlinesOnly) } }
        return await group.reduce(into: []) { $0.append($1) }
    }
    var seenMessages = Set<String>(), seenEvents = Set<String>()
    let messages = results.compactMap(\.message).filter { seenMessages.insert($0).inserted }
    // Overlapping exports (two Moodle ranges, say) repeat the same events: keep one of each.
    let events = results.flatMap(\.events).filter { seenEvents.insert($0.id).inserted }.sorted { $0.date < $1.date }
    return (events, messages.isEmpty ? nil : messages.joined(separator: " "))
}

private func loadCalendar(_ link: String, deadlinesOnly: Bool) async -> (events: [Deadline], message: String?) {
    guard let url = feedURL(link) else { return ([], "One calendar link isn't a web address (it should start with https://).") }
    let site = CourseSite(url: url)
    return await FeedCache.load(url, offline: "Couldn't reach \(site.rawValue).",
                                broken: "\(site.rawValue) didn't return a calendar. Copy the link again and paste it.") {
        parseDeadlines($0, deadlinesOnly: deadlinesOnly, now: Date.now, site: site)
    }
}

/// The last good download of each link, kept in the shared store, so going offline (or a site having a bad day)
/// shows the old copy with "last updated X ago" instead of emptying the app and widgets.
enum FeedCache {
    /// Downloads `url` and parses it; if that fails, parses the saved copy and says how old it is.
    /// `parse` returns a message when the data is unusable, so a login page never replaces a good copy.
    static func load<T>(_ url: URL, offline: String, broken: String,
                        parse: (Data) -> (T, String?)) async -> (T, String?) {
        let fresh = try? await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 15))
        var problem = offline
        if let (data, response) = fresh {
            problem = broken
            if isOK(response) {
                let result = parse(data)
                guard let message = result.1 else { save(data, for: url); return result }
                problem = message
            }
        }
        guard let saved = SharedStore.defaults.dictionary(forKey: key(url)),
              let data = saved["data"] as? Data, let at = saved["at"] as? Date else {
            return (parse(Data()).0, problem)
        }
        return (parse(data).0, "Last updated \(at.formatted(.relative(presentation: .named))). \(problem)")
    }

    private static func save(_ data: Data, for url: URL) {
        guard url.scheme == "https" else { return }   // debug data: links are already on the device
        SharedStore.defaults.set(["data": data, "at": Date.now], forKey: key(url))
    }

    /// A hash, not the link itself: calendar links are private.
    private static func key(_ url: URL) -> String {
        "cache." + SHA256.hash(data: Data(url.absoluteString.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
    }
}

/// Everything after the download: also used by the debug test gallery.
func parseDeadlines(_ data: Data, deadlinesOnly: Bool, now: Date, site: CourseSite = .moodle) -> (events: [Deadline], message: String?) {
    guard let text = String(data: data, encoding: .utf8), text.contains("BEGIN:VCALENDAR") else {
        return ([], "\(site.rawValue) didn't return a calendar. Copy the link again and paste it.")
    }
    var seen = Set<String>()
    var events = ICS.parse(text).filter { $0.date > now && seen.insert($0.id).inserted }   // drop exact duplicates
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
                                 date: d.date, allDay: d.allDay, uid: d.uid, site: site, link: d.link)
                }
            }
            return d
        }
    if deadlinesOnly { events = events.filter(\.isDeadline) }
    return (events.sorted { $0.date < $1.date }, nil)
}

// MARK: - Model

struct Opening: Decodable, Identifiable {
    let firm: String
    let role: String
    let type: String?     // e.g. "Spring week", "Internship"
    let closes: Date?     // nil = rolling / no published deadline
    let posted: Date?     // when the role was listed (the auto feed has no deadlines)
    var location: String? = nil   // e.g. "London, UK" or "London, UK / Bristol, UK +1"
    var url: String? = nil        // application page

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
    private enum Keys: String, CodingKey { case firm, role, type, closes, posted, location, url }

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
                  url: try? c.decodeIfPresent(String.self, forKey: .url))
    }

    static let dayFormat: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
}

/// Decodes one list entry without failing the whole list.
private struct Lenient<T: Decodable>: Decodable {
    let value: T?
    init(from decoder: Decoder) throws { value = try? T(from: decoder) }
}

// MARK: - Fetching

func loadOpenings(urlString: String?, keyword: String?) async -> (openings: [Opening], message: String?) {
    guard let url = feedURL(urlString) else {
        return ([], noFeedMessage)
    }
    return await FeedCache.load(url, offline: "Couldn't reach the internships list.", broken: "The internships list link didn't work. Copy it again from the README.") {
        parseOpenings($0, keyword: keyword, now: Date.now)
    }
}

/// Everything after the download: also used by the debug test gallery.
func parseOpenings(_ data: Data, keyword: String?, now: Date) -> (openings: [Opening], message: String?) {
    // One bad entry (a typo in manual.json, say) is skipped; the rest still show.
    guard let entries = try? JSONDecoder().decode([Lenient<Opening>].self, from: data) else {
        return ([], "The internships list link doesn't point to a list of roles. Copy it again from the README.")
    }
    let all = entries.compactMap(\.value)
    if all.isEmpty && !entries.isEmpty { return ([], "None of the \(entries.count) roles in the internships list could be read.") }
    return (filterOpenings(all, keyword: keyword, now: now), nil)
}

/// Keeps roles still open (closing today or later, or rolling), matching the keyword; soonest deadline first.
func filterOpenings(_ all: [Opening], keyword: String?, now: Date) -> [Opening] {
    let today = Calendar.current.startOfDay(for: now)
    let k = keyword?.trimmingCharacters(in: .whitespaces).lowercased() ?? ""
    var seen = Set<String>()
    return all
        .filter { seen.insert($0.rowID).inserted }   // the same role listed twice shows once (but once per city)
        .filter { ($0.closes ?? .distantFuture) >= today }
        .filter { k.isEmpty || matchesSearch(k, in: "\($0.firm) \($0.role) \($0.type ?? "")") }
        .sorted { a, b in
            let ca = a.closes ?? .distantFuture, cb = b.closes ?? .distantFuture
            return ca != cb ? ca < cb : (a.posted ?? .distantPast) > (b.posted ?? .distantPast)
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
        case .moodle:      .indigo   // not red: red means Urgent
        case .canvas:      .brown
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
        if any(["software", "swe", "developer", "developers", "technology", "tech", "cyber", "cybersecurity", "devops",
                "frontend", "backend", "web", "computing", "computer"]) { return .software }
        if any(["ai", "ml", "data", "artificial"]) || pair("machine", "learning") { return .ai }
        if any(["hardware", "electronics", "electrical", "embedded", "fpga", "asic"]) { return .hardware }
        if any(["product"]) { return .product }
        if any(["marketing", "advertising", "brand", "relations", "pr"]) { return .marketing }   // before "public" and "strategy"
        if any(["policy", "government", "parliament", "parliamentary", "politics", "political"])
            || pair("civil", "service") || pair("public", "sector") || pair("public", "affairs") { return .policy }
        if any(["consulting", "consultancy", "consultant", "strategy"]) { return .consulting }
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

    /// Posted in the last 7 days (today and the 6 before). Roles with no posting date count only if they have a
    /// deadline (ones you added by hand); a job-board role with no dates would otherwise sit at the top for ever.
    func isRecent(now: Date) -> Bool { posted.map { daysUntil($0, now: now) >= -6 } ?? (closes != nil) }

    /// Posted within about a day. The feed only has dates, not times, so this means posted today or yesterday.
    func isNew(now: Date) -> Bool { posted.map { daysUntil($0, now: now) >= -1 } ?? false }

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
/// split at anything but letters, digits, + and # (so "C++" and "C#" stay words, and "AI/ML" is "ai" + "ml").
func searchTokens(_ s: String) -> [String] {
    s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        .split(whereSeparator: { !($0.isLetter || $0.isNumber || $0 == "+" || $0 == "#") }).map(String.init)
}

/// Every word of `query` starts a word of `text`, so "ai" finds AI roles but not "trainee", and "lon" finds London.
func matchesSearch(_ query: String, in text: String) -> Bool {
    let words = searchTokens(text)
    return searchTokens(query).allSatisfy { q in words.contains { $0.hasPrefix(q) } }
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

/// Colour for a date by calendar day: red today or tomorrow, orange within a week, otherwise teal.
func dateColor(_ date: Date, now: Date) -> Color {
    let days = daysUntil(date, now: now)
    return days <= 1 ? .red : days <= 6 ? .orange : .teal
}
