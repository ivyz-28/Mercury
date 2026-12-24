import Foundation

/// Filters on where, when and for whom a role is. Saved in the shared store, so new-role notifications follow them
/// with no window open. Like the colour key's filter they're for the app's lists; widgets have their own filter.
struct RoleFilters: Codable, Equatable {
    static let key = "roleFilters"

    enum Facet: String, CaseIterable, Identifiable {
        case location = "Location", season = "Season", degree = "Degree", visa = "Visa sponsorship"
        var id: String { rawValue }
    }

    private(set) var chosen: [String: [String]] = [:]   // Facet raw value → the values ticked, in the order you ticked them
    /// Many roles don't say (all of Reed's, and every visa entry in the UK list so far), so they're kept unless you ask.
    var hideUnknown = false

    init() {}
    /// From the saved text; anything unreadable means no filters, never hidden roles.
    init(_ raw: String) { self = (try? JSONDecoder().decode(Self.self, from: Data(raw.utf8))) ?? .init() }
    var raw: String { (try? JSONEncoder().encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? "" }
    static var saved: RoleFilters { .init(SharedStore.defaults.string(forKey: key) ?? "") }

    var isActive: Bool { !chosen.isEmpty }
    func values(_ f: Facet) -> [String] { chosen[f.rawValue] ?? [] }

    mutating func toggle(_ value: String, in f: Facet) {
        var v = values(f)
        if let i = v.firstIndex(of: value) { v.remove(at: i) } else { v.append(value) }
        chosen[f.rawValue] = v.isEmpty ? nil : v
    }

    /// Any of the values ticked in each group, and every group.
    func allows(_ o: Opening) -> Bool {
        chosen.isEmpty || Facet.allCases.allSatisfy { f in
            let wanted = values(f)
            guard !wanted.isEmpty else { return true }
            let said = o.values(f)
            return said.contains(where: wanted.contains) || (!hideUnknown && (said.isEmpty || f == .location && o.hasUnlistedPlaces))
        }
    }

    /// e.g. "London, Summer 2027"
    var summary: String { Facet.allCases.flatMap(values).joined(separator: ", ") }

    /// What the list offers in each group: seasons in date order, the rest most common first.
    static func options(in openings: [Opening]) -> [Facet: [String]] {
        Dictionary(uniqueKeysWithValues: Facet.allCases.map { f in
            var counts: [String: Int] = [:]
            for o in openings { for v in Set(o.values(f)) { counts[v, default: 0] += 1 } }
            return (f, counts.keys.sorted { a, b in
                if f == .season { return (seasonOrder(a), a) < (seasonOrder(b), b) }
                return counts[a]! != counts[b]! ? counts[a]! > counts[b]! : a < b
            })
        })
    }

    /// "Fall 2027" → 20273. The list uses American names, and winter is the start of its year.
    private static func seasonOrder(_ s: String) -> Int {
        let words = s.split(separator: " ")
        let part = ["Winter", "Spring", "Summer", "Fall"].firstIndex { words.first.map(String.init) == $0 } ?? 4
        return (words.last.flatMap { Int($0) } ?? 9999) * 10 + part
    }
}

extension Opening {
    /// What the list says about this role; empty when it doesn't say ("N/A", "Other" and "Incomplete" are how the source writes that).
    func values(_ f: RoleFilters.Facet) -> [String] {
        switch f {
        case .location:
            // The city: "London, UK" and "London" are the same place. Only "UK" says nothing about where.
            return (locations ?? (location ?? "").components(separatedBy: " / ")).compactMap { place in
                let city = place.components(separatedBy: " +")[0].split(separator: ",").first?.trimmingCharacters(in: .whitespaces) ?? ""
                return ["", "UK", "United Kingdom"].contains(city) ? nil : city
            }
        case .season: return (terms ?? []).filter { $0 != "N/A" }
        case .degree: return (degrees ?? []).filter { $0 != "Incomplete" }
        case .visa: return [sponsorship].compactMap { $0 }.filter { $0 != "Other" && !$0.isEmpty }
        }
    }

    /// "London, UK / Bristol, UK +1" without the full list: it may also be in the place you want.
    var hasUnlistedPlaces: Bool { locations == nil && location?.contains(" +") == true }
}
