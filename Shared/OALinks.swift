import Foundation
import WidgetKit

/// Links roles to two kinds of prep page, one per stage of the process:
/// online-assessment questions (the step right after applying) and interview questions (LeetCode problems asked
/// by that company). The app shows each as its own button; a widget row opens one, so it takes the earlier stage.
enum OALinks {
    struct Source {
        let name: String          // button title in the app
        let icon: String          // SF Symbol, also used on widget rows
        let apiURL: String        // GitHub trees API for the folder that holds one folder per company (the contents API stops at 1,000)
        let key: String           // cache key in the shared store
        let page: (String) -> String
    }

    struct PrepLink: Hashable { let name: String; let icon: String; let url: URL }

    static let sources = [
        Source(name: "Online test questions", icon: "doc.text.magnifyingglass",
               apiURL: "https://api.github.com/repos/kevin-2023-code/Tech-OA-Questions/git/trees/main:companies",
               key: "oa.companies",
               page: { "https://github.com/kevin-2023-code/Tech-OA-Questions/blob/main/companies/\($0)/README.md" }),
        Source(name: "Interview questions", icon: "bubble.left.and.text.bubble.right",
               apiURL: "https://api.github.com/repos/snehasishroy/leetcode-companywise-interview-questions/git/trees/master",
               key: "leetcode.companies",
               page: { "https://github.com/snehasishroy/leetcode-companywise-interview-questions/blob/master/\($0)/all.csv" }),
    ]

    /// Role types where an online assessment is the norm.
    static let kinds: Set<ItemKind> = [.software, .ai, .quant]

    private static let dateKey = "oa.fetchedAt"
    /// Words dropped before matching: "JPMorgan Chase & Co." and "J.P. Morgan" both become "jpmorgan".
    private static let suffixes: Set<String> = ["inc", "corp", "corporation", "llc", "ltd", "limited", "plc", "group",
                                                "holdings", "co", "chase", "the", "company"]

    /// Company folder names per source (same order as `sources`), cached in the shared store.
    /// The app refreshes them; widgets only read them.
    static var cached: [[String]] { sources.map { SharedStore.defaults.stringArray(forKey: $0.key) ?? [] } }

    /// Every prep page for a role, in process order (OA, then interview) (empty if the type doesn't fit or no repo has the company).
    static func links(firm: String, kind: ItemKind, companies: [[String]] = cached) -> [PrepLink] {
        guard kinds.contains(kind) else { return [] }
        let key = normalize(firm)
        guard !key.isEmpty else { return [] }
        return zip(sources, lookup(companies)).compactMap { source, names in
            guard let slug = names[key],
                  let url = URL(string: source.page(slug)) else { return nil }
            return PrepLink(name: source.name, icon: source.icon, url: url)
        }
    }

    /// The single page a widget row opens: the earliest stage there is a page for.
    static func first(firm: String, kind: ItemKind, companies: [[String]] = cached) -> PrepLink? {
        links(firm: firm, kind: kind, companies: companies).first
    }

    /// Normalised name → folder name for each source, built once per company list instead of on every lookup
    /// (normalising ~900 names for each of ~300 roles on every redraw made filtering slow).
    private static var index: (lists: [[String]], maps: [[String: String]]) = ([], [])
    private static func lookup(_ companies: [[String]]) -> [[String: String]] {
        if index.lists != companies {   // same list as last time: compared by storage, so this is cheap
            index = (companies, companies.map { names in
                Dictionary(names.map { (normalize($0), $0) }, uniquingKeysWith: { first, _ in first })   // first match wins, as before
            })
        }
        return index.maps
    }

    static func normalize(_ s: String) -> String {
        let cleaned = s.lowercased().replacingOccurrences(of: "&", with: " and ").replacingOccurrences(of: ".", with: "")
        let words = cleaned.split(whereSeparator: { !($0.isLetter || $0.isNumber) }).map(String.init)
        var kept = words.filter { !suffixes.contains($0) }
        if kept.isEmpty { kept = words }
        while kept.count > 1, kept.last == "and" { kept.removeLast() }
        return kept.joined()
    }

    private struct Tree: Decodable {
        struct Entry: Decodable { let path: String; let type: String }
        let tree: [Entry]
    }

    /// Fetches the company lists at most once a day; keeps a source's old list if GitHub can't be reached.
    static func refreshIfStale() async {
        let d = SharedStore.defaults
        if let last = d.object(forKey: dateKey) as? Date, Date.now.timeIntervalSince(last) < 86400,
           !cached.contains(where: \.isEmpty) { return }
        var changed = false
        for source in sources {
            var request = URLRequest(url: URL(string: source.apiURL)!, timeoutInterval: 15)
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            guard let result = try? await URLSession.shared.data(for: request),
                  (result.1 as? HTTPURLResponse)?.statusCode == 200,
                  let entries = try? JSONDecoder().decode(Tree.self, from: result.0).tree else { continue }
            let names = entries.filter { $0.type == "tree" }.map(\.path)
            guard !names.isEmpty else { continue }
            d.set(names, forKey: source.key)
            changed = true
        }
        if changed {
            d.set(Date.now, forKey: dateKey)
            WidgetCenter.shared.reloadAllTimelines()
        }
    }
}
