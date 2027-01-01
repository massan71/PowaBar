import AppKit
import Combine

/// One row under the sidebar's web search box.
struct Suggestion: Identifiable, Equatable {
    enum Kind: Equatable {
        case pinned(Node)
        case link(Node)
        case tab(LiveTab)
        case parked(ParkedTab)
        case note(VaultNote)
        case notion(NotionItem)
        case clip(Clip)
        case web(String)
    }
    let kind: Kind

    var id: String {
        switch kind {
        case .pinned(let n): return "pin." + n.id.uuidString
        case .link(let n): return "link." + n.id.uuidString
        case .tab(let t): return "tab." + t.id
        case .parked(let p): return "parked." + p.id.uuidString
        case .note(let n): return "note." + n.path
        case .notion(let n): return "notion." + n.id
        case .clip(let c): return "clip." + c.id.uuidString
        case .web(let s): return "web." + s
        }
    }
    var title: String {
        switch kind {
        case .pinned(let n), .link(let n): return n.name
        case .tab(let t): return t.displayTitle
        case .parked(let p): return p.displayTitle
        case .note(let n): return n.title
        case .notion(let n): return n.title
        case .clip(let c): return c.title
        case .web(let s): return s
        }
    }
    var url: String? {
        switch kind {
        case .pinned(let n), .link(let n): return n.url
        case .tab(let t): return t.url
        case .parked(let p): return p.url
        case .note(let n): return n.urls.first
        case .notion(let n): return n.url
        case .web, .clip: return nil
        }
    }
    /// Drawn instead of a site icon.
    var symbol: String? {
        switch kind {
        case .note: return "note.text"
        case .notion(let n): return n.isDatabase ? "tablecells" : "doc.text"
        case .clip: return "doc.on.clipboard"
        default: return nil
        }
    }
    var badge: String? {
        switch kind {
        case .pinned: return "Pinned"
        case .link: return "Saved"
        case .tab: return "Tab"
        case .parked: return "Parked"
        case .note: return "Note"
        case .notion: return "Notion"
        case .clip: return "Copy"
        case .web: return nil
        }
    }
}

/// Suggestions while typing in the web search box: the user's own pages first (pinned, saved,
/// open tabs), then the search engine's suggestions (optional, Settings › Browsers).
@MainActor
final class SuggestModel: ObservableObject {
    @Published private(set) var items: [Suggestion] = []
    /// Highlighted row; nil = the text as typed.
    @Published var selection: Int?

    private var webTask: Task<Void, Never>?
    private var local: [Suggestion] = []
    private var web: [Suggestion] = []
    private var notion: [Suggestion] = []
    private var notionTask: Task<Void, Never>?

    func update(_ text: String, state: AppState) {
        let q = text.trimmingCharacters(in: .whitespacesAndNewlines)
        webTask?.cancel()
        notionTask?.cancel()
        selection = nil
        guard !q.isEmpty else { local = []; web = []; notion = []; publish(); return }
        notion = notion.filter { Fuzzy.score(q, $0.title) != nil }
        if Prefs.notionSearch, state.notion.isConnected, q.count >= 2 {
            notionTask = Task { [weak self, api = state.notion] in
                try? await Task.sleep(nanoseconds: 300_000_000)     // Notion allows about 3 requests a second
                guard !Task.isCancelled, let found = try? await api.search(q, limit: 3), !Task.isCancelled, let self else { return }
                self.notion = found.map { Suggestion(kind: .notion($0)) }
                self.publish()
            }
        }
        local = Self.localMatches(q, state: state)
        web = web.filter { $0.title.lowercased().hasPrefix(q.lowercased()) && $0.title.lowercased() != q.lowercased() }
        publish()

        guard Prefs.searchSuggestions, let provider = Self.provider(for: Prefs.searchURL) else { return }
        webTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 120_000_000)     // debounce typing
            guard !Task.isCancelled else { return }
            let phrases = await Self.fetch(provider, q)
            guard !Task.isCancelled, let self else { return }
            self.web = phrases.filter { $0.lowercased() != q.lowercased() }.prefix(5).map { Suggestion(kind: .web($0)) }
            self.publish()
        }
    }

    func clear() {
        webTask?.cancel()
        notionTask?.cancel()
        local = []; web = []; notion = []; selection = nil
        publish()
    }

    func move(_ delta: Int) {
        guard !items.isEmpty else { selection = nil; return }
        let next = (selection ?? -1) + delta
        selection = next < 0 ? nil : min(next, items.count - 1)
    }

    private func publish() {
        let all = local + notion + web
        if all != items { items = all }
        if let s = selection, s >= items.count { selection = nil }
    }

    // MARK: Local

    private static func localMatches(_ q: String, state: AppState) -> [Suggestion] {
        var scored: [(Suggestion, Int)] = []
        var seen = Set<String>()
        func consider(_ s: Suggestion, _ text: String, bonus: Int) {
            guard let sc = [Fuzzy.score(q, text), Fuzzy.score(q, Browsers.host(s.url)).map { $0 - 50 }].compactMap({ $0 }).max(),
                  sc >= 900 || q.count <= 2 && sc > 0 else { return }  // substring matches; very short queries anything that fits
            // A note about a page is its own result, not a duplicate of the page.
            let key: String = { if s.symbol != nil { return s.id }; return s.url.map(normalized) ?? s.id }()
            guard seen.insert(key).inserted else { return }
            scored.append((s, sc + bonus))
        }
        for n in state.store.library.pinned { consider(Suggestion(kind: .pinned(n)), n.name, bonus: 120) }
        let attached = state.attachedBrowserID
        for t in state.tabs.tabs where attached == nil || t.browserID == attached {
            consider(Suggestion(kind: .tab(t)), t.displayTitle, bonus: 60)
        }
        if Prefs.obsidianSearch {
            for n in state.obsidian.notes {
                consider(Suggestion(kind: .note(n)), n.folder.isEmpty ? n.title : n.title + " " + n.folder, bonus: 10)
            }
        }
        for c in state.clips.clips { consider(Suggestion(kind: .clip(c)), c.title, bonus: 5) }
        for p in state.store.library.parked { consider(Suggestion(kind: .parked(p)), p.displayTitle, bonus: 20) }
        for space in state.store.library.spaces {
            for (n, _) in space.items.flattenedLinks() { consider(Suggestion(kind: .link(n)), n.name, bonus: 0) }
        }
        return scored.sorted { $0.1 > $1.1 }.prefix(4).map(\.0)
    }

    private static func normalized(_ url: String) -> String {
        var s = url.lowercased()
        for p in ["https://", "http://"] where s.hasPrefix(p) { s.removeFirst(p.count) }
        if s.hasPrefix("www.") { s.removeFirst(4) }
        while s.hasSuffix("/") { s.removeLast() }
        return s
    }

    // MARK: Web

    enum Provider { case google, bing, duckduckgo, brave }

    /// Suggestions come from the same engine the box searches with; Google for engines without an API.
    static func provider(for searchURL: String) -> Provider? {
        let host = URL(string: searchURL.replacingOccurrences(of: "%s", with: "x"))?.host?.lowercased() ?? ""
        if host.contains("duckduckgo") { return .duckduckgo }
        if host.contains("bing") { return .bing }
        if host.contains("brave") { return .brave }
        return .google
    }

    nonisolated private static func endpoint(_ p: Provider, _ q: String) -> URL? {
        var c: URLComponents?
        switch p {
        case .google:
            c = URLComponents(string: "https://suggestqueries.google.com/complete/search")
            c?.queryItems = [URLQueryItem(name: "client", value: "firefox"), URLQueryItem(name: "q", value: q)]
        case .bing:
            c = URLComponents(string: "https://api.bing.com/osjson.aspx")
            c?.queryItems = [URLQueryItem(name: "query", value: q)]
        case .duckduckgo:
            c = URLComponents(string: "https://duckduckgo.com/ac/")
            c?.queryItems = [URLQueryItem(name: "q", value: q), URLQueryItem(name: "type", value: "list")]
        case .brave:
            c = URLComponents(string: "https://search.brave.com/api/suggest")
            c?.queryItems = [URLQueryItem(name: "q", value: q)]
        }
        return c?.url
    }

    /// All four speak the OpenSearch suggestions format: ["query", ["suggestion", …], …].
    nonisolated private static func fetch(_ p: Provider, _ q: String) async -> [String] {
        guard let url = endpoint(p, q),
              let (data, _) = try? await LocalTrustDelegate.session.data(from: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [Any],
              json.count > 1, let list = json[1] as? [String] else { return [] }
        return list
    }
}
