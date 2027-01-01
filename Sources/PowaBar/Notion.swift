import AppKit
import Combine

/// A Notion page or database.
struct NotionItem: Identifiable, Hashable {
    let id: String
    let title: String
    let url: String
    let isDatabase: Bool
}

/// Notion, through its public API and a key the user makes (Settings › Notion; kept in the Keychain).
/// The key only reaches pages the user connected it to in Notion.
///
/// - Save: the page in front, with the selected text quoted, as a new page in the chosen database or page.
/// - Search: Notion pages turn up in the sidebar's search box and the command panel.
final class Notion: ObservableObject {
    static let keyAccount = "notion-api-key"
    static let version = "2026-12-01"

    @Published private(set) var isConnected = false
    var isReady: Bool { isConnected && target != nil }

    /// Where pages are saved.
    struct Target: Codable, Equatable { var id: String; var title: String; var isDatabase: Bool }
    var target: Target? {
        get { try? JSONDecoder().decode(Target.self, from: Data(Prefs.notionTarget.utf8)) }
        set {
            let s = newValue.flatMap { try? JSONEncoder().encode($0) }.map { String(decoding: $0, as: UTF8.self) }
            UserDefaults.standard.set(s ?? "", forKey: "notionTarget")
            objectWillChange.send()
        }
    }

    private let base: URL
    private let session: URLSession
    private let key: () -> String?

    init(base: URL = URL(string: "https://api.notion.com/v1/")!, session: URLSession = .shared,
         key: @escaping () -> String? = { Keychain.get(Notion.keyAccount) }) {
        self.base = base; self.session = session; self.key = key
    }

    func start() { isConnected = key() != nil }

    /// Checks the key with Notion before keeping it.
    @MainActor
    func connect(_ newKey: String) async throws {
        let probe = Notion(base: base, session: session, key: { newKey })
        _ = try await probe.call("GET", "users/me")
        Keychain.set(Self.keyAccount, newKey)
        isConnected = true
    }

    func disconnect() {
        Keychain.set(Self.keyAccount, nil)
        target = nil
        isConnected = false
    }

    struct Failure: LocalizedError { let errorDescription: String? }

    private func call(_ method: String, _ path: String, _ body: [String: Any]? = nil) async throws -> [String: Any] {
        guard let key = key() else { throw Failure(errorDescription: "Connect Notion in Settings first.") }
        var req = URLRequest(url: URL(string: path, relativeTo: base)!, timeoutInterval: 20)
        req.httpMethod = method
        req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        req.setValue(Self.version, forHTTPHeaderField: "Notion-Version")
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, response) = try await session.data(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let json = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        guard status == 200 else {
            let text: String
            switch json["code"] as? String {
            case "unauthorized": text = "Notion doesn't accept this key."
            case "object_not_found": text = "Notion can't find the chosen page. Connect it to your key in Notion, or choose another in Settings."
            case "restricted_resource": text = "This Notion key isn't allowed to do that. Check its capabilities in Notion."
            case "rate_limited": text = "Notion is busy. Try again in a moment."
            default: text = "Notion: " + (json["message"] as? String ?? "error \(status)")
            }
            throw Failure(errorDescription: text)
        }
        return json
    }

    // MARK: Search

    /// Pages and databases the key can reach; with an empty text, the ones edited last.
    func search(_ text: String, only kind: String? = nil, limit: Int = 20) async throws -> [NotionItem] {
        var body: [String: Any] = ["page_size": limit]
        if text.isEmpty { body["sort"] = ["timestamp": "last_edited_time", "direction": "descending"] } else { body["query"] = text }
        if let kind { body["filter"] = ["property": "object", "value": kind] }
        let json = try await call("POST", "search", body)
        return ((json["results"] as? [[String: Any]]) ?? []).compactMap(Self.item)
    }

    static func item(_ r: [String: Any]) -> NotionItem? {
        guard let id = r["id"] as? String, r["in_trash"] as? Bool != true else { return nil }
        let isDatabase = r["object"] as? String == "data_source"
        let props = (r["properties"] as? [String: [String: Any]]) ?? [:]
        let rich = isDatabase ? r["title"] : props.values.first { $0["type"] as? String == "title" }?["title"]
        let title = ((rich as? [[String: Any]]) ?? []).compactMap { $0["plain_text"] as? String }.joined()
        return NotionItem(id: id, title: title.nilIfEmpty ?? "Untitled", url: r["url"] as? String ?? "", isDatabase: isDatabase)
    }

    // MARK: Saving

    /// Makes a page in the chosen place and returns its address.
    func save(title: String, url: String?, text: String?, quoted: Bool, code: Bool = false) async throws -> String {
        guard let target else { throw Failure(errorDescription: "Choose where to save in Settings › Notion.") }
        var properties: [String: Any] = [:]
        var children: [[String: Any]] = []
        let name = [["type": "text", "text": ["content": String(title.prefix(1900))]]]
        if target.isDatabase {
            // A database has its own names for the title and address columns.
            let schema = (try await call("GET", "data_sources/\(target.id)")["properties"] as? [String: [String: Any]]) ?? [:]
            func column(_ type: String) -> String? { schema.filter { $0.value["type"] as? String == type }.keys.sorted().first }
            properties[column("title") ?? "Name"] = ["title": name]
            if let url, url.utf16.count <= 2000, let c = column("url") { properties[c] = ["url": url] }
        } else {
            properties["title"] = ["title": name]
        }
        if let url, url.utf16.count <= 2000, url.hasPrefix("http") {
            children.append(["object": "block", "type": "bookmark", "bookmark": ["url": url]])
        }
        if let text { children += Self.blocks(text, type: code ? "code" : quoted ? "quote" : "paragraph") }
        let parent = target.isDatabase ? ["type": "data_source_id", "data_source_id": target.id] : ["type": "page_id", "page_id": target.id]
        let page = try await call("POST", "pages", ["parent": parent, "properties": properties, "children": Array(children.prefix(100))])
        return page["url"] as? String ?? ""
    }

    /// Notion takes at most 2000 characters per piece of text, 100 pieces per block and 500 KB per request.
    static func blocks(_ text: String, type: String) -> [[String: Any]] {
        var pieces: [String] = []
        var piece = "", size = 0
        for ch in text.prefix(150_000) {
            let n = ch.utf16.count
            if size + n > 2000 { pieces.append(piece); piece = ""; size = 0 }
            piece.append(ch); size += n
        }
        if !piece.isEmpty { pieces.append(piece) }
        return stride(from: 0, to: pieces.count, by: 100).map { i in
            var content: [String: Any] = ["rich_text": pieces[i..<min(i + 100, pieces.count)].map { ["type": "text", "text": ["content": $0]] }]
            if type == "code" { content["language"] = "plain text" }
            return ["object": "block", "type": type, type: content]
        }
    }

    func open(_ url: String) {
        guard let u = URL(string: url), u.scheme == "https" else { return }
        // The Notion app when it is there, else the browser.
        if NSWorkspace.shared.urlForApplication(withBundleIdentifier: "notion.id") != nil,
           let app = URL(string: "notion" + url.dropFirst("https".count)) {
            NSWorkspace.shared.open(app)
        } else {
            NSWorkspace.shared.open(u)
        }
    }
}

extension AppState {
    private func notionReady() -> Bool {
        guard !notion.isReady else { return true }
        Toast.show(notion.isConnected ? "Choose where to save in Settings › Notion" : "Connect Notion in Settings", symbol: "exclamationmark.circle")
        openSettings()
        return false
    }

    /// ⌘⌃M: the page in front, with the selected text, as a new Notion page.
    func saveFrontmostToNotion() {
        guard notionReady() else { return }
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        guard let bid = (front.flatMap { Browsers.info($0) != nil ? $0 : nil }) ?? lastBrowserID else {
            Toast.show("No browser page to save", symbol: "exclamationmark.circle"); return
        }
        Obsidian.captureSelection(wanted: true) { quote in
            AppleScript.queue.async {
                let page = LiveTabsModel.activePage(in: bid)
                DispatchQueue.main.async {
                    guard let page else {
                        Toast.show("Couldn't read the page from \(Browsers.name(bid))", symbol: "exclamationmark.circle"); return
                    }
                    self.saveToNotion(title: page.title.nilIfEmpty ?? page.url, url: page.url, text: quote, quoted: true)
                }
            }
        }
    }

    func saveToNotion(tab: LiveTab) {
        guard notionReady() else { return }
        saveToNotion(title: tab.displayTitle, url: tab.url, text: nil, quoted: false)
    }

    func sendToNotion(_ clip: Clip) {
        guard notionReady() else { return }
        saveToNotion(title: String(clip.title.prefix(100)), url: nil, text: clip.text, quoted: false, code: clip.isCode)
    }

    private func saveToNotion(title: String, url: String?, text: String?, quoted: Bool, code: Bool = false) {
        let place = notion.target?.title ?? "Notion"
        Task { @MainActor in
            do {
                let page = try await notion.save(title: title, url: url, text: text?.nilIfEmpty, quoted: quoted, code: code)
                Toast.show("Saved to \(place)", symbol: "checkmark.circle.fill")
                if Prefs.notionOpen { notion.open(page) }
            } catch {
                Toast.show(error.localizedDescription, symbol: "exclamationmark.circle")
            }
        }
    }
}
