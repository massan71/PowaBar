import Foundation
import AppKit

/// `PowaBar --mcp`: a Model Context Protocol server over stdio (newline-delimited JSON-RPC).
/// It edits the same library.json the app watches, so changes show up in the sidebar immediately.
enum MCPServer {
    static let version = "0.1.0"

    static func run() -> Never {
        let store = Store(watch: false)
        setvbuf(stdout, nil, _IOLBF, 0)
        while let line = readLine(strippingNewline: true) {
            guard !line.isEmpty, let msg = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else {
                continue
            }
            guard let id = msg["id"] else { continue }   // notifications need no reply
            let method = msg["method"] as? String ?? ""
            let params = msg["params"] as? [String: Any] ?? [:]
            var response: [String: Any] = ["jsonrpc": "2.0", "id": id]
            switch method {
            case "initialize":
                response["result"] = [
                    "protocolVersion": params["protocolVersion"] as? String ?? "2025-06-18",
                    "capabilities": ["tools": [String: Any]()],
                    "serverInfo": ["name": "powabar", "version": version],
                    "instructions": "Manage the user's PowaBar: spaces contain folders, saved links and clips (kept pieces of text). Use ids returned by list_items to move, rename or delete. get_open_tabs reads live browser tabs.",
                ]
            case "ping":
                response["result"] = [String: Any]()
            case "tools/list":
                response["result"] = ["tools": tools]
            case "tools/call":
                store.reloadFromDisk()
                let name = params["name"] as? String ?? ""
                let args = params["arguments"] as? [String: Any] ?? [:]
                let (text, isError) = call(name, args, store)
                response["result"] = ["content": [["type": "text", "text": text]], "isError": isError]
            default:
                response["error"] = ["code": -32601, "message": "Method not found: \(method)"]
            }
            if let data = try? JSONSerialization.data(withJSONObject: response, options: [.withoutEscapingSlashes]),
               let s = String(data: data, encoding: .utf8) {
                print(s)
            }
        }
        exit(0)
    }

    // MARK: Tools

    private static func schema(_ props: [String: [String: Any]], required: [String] = []) -> [String: Any] {
        ["type": "object", "properties": props, "required": required]
    }
    private static let str: [String: Any] = ["type": "string"]
    private static func str(_ d: String) -> [String: Any] { ["type": "string", "description": d] }
    private static let spaceArg = str("Space name or id. Defaults to the current space.")

    static let tools: [[String: Any]] = [
        ["name": "list_spaces", "description": "List all spaces with their ids and link counts.",
         "inputSchema": schema([:])],
        ["name": "list_items", "description": "Show the folders and links of a space as a tree, with ids.",
         "inputSchema": schema(["space": spaceArg])],
        ["name": "search", "description": "Fuzzy-search saved links (name, URL, folder path) across all spaces, and optionally open browser tabs.",
         "inputSchema": schema(["query": str("Text to look for"),
                                "include_open_tabs": ["type": "boolean", "description": "Also search tabs open in the browsers"]],
                               required: ["query"])],
        ["name": "add_link", "description": "Save a link. Without a name, the page title is fetched.",
         "inputSchema": schema(["url": str("The address"), "name": str("Display name"), "space": spaceArg,
                                "folder": str("Folder name or id inside the space. Created at the root of the space if it does not exist.")],
                               required: ["url"])],
        ["name": "create_folder", "description": "Create a folder in a space, optionally inside another folder.",
         "inputSchema": schema(["name": str("Folder name"), "space": spaceArg, "parent_folder": str("Parent folder name or id")],
                               required: ["name"])],
        ["name": "create_space", "description": "Create a new space.",
         "inputSchema": schema(["name": str("Space name"), "color": str("Hex color like #2BA6FF"),
                                "symbol": str("SF Symbol name, e.g. briefcase")], required: ["name"])],
        ["name": "move_space", "description": "Change the order of the spaces (as shown at the bottom of the sidebar).",
         "inputSchema": schema(["space": str("Space name or id"),
                                "position": ["type": "integer", "description": "New 1-based position"]], required: ["space", "position"])],
        ["name": "move_item", "description": "Move a link or folder to another space and/or folder.",
         "inputSchema": schema(["id": str("Item id"), "space": spaceArg, "folder": str("Target folder name or id; omit for the space root")],
                               required: ["id"])],
        ["name": "rename_item", "description": "Rename a link or folder.",
         "inputSchema": schema(["id": str("Item id"), "name": str("New name")], required: ["id", "name"])],
        ["name": "delete_item", "description": "Delete a link or a folder (with its contents).",
         "inputSchema": schema(["id": str("Item id")], required: ["id"])],
        ["name": "list_pinned", "description": "List the pinned pages (the tiles at the top of the sidebar, shared by all spaces), in order, with ids.",
         "inputSchema": schema([:])],
        ["name": "pin_url", "description": "Pin a page to the top of the sidebar. Without a name, the page title is fetched.",
         "inputSchema": schema(["url": str("The address"), "name": str("Display name"),
                                "position": ["type": "integer", "description": "1-based position; omit to add at the end"]],
                               required: ["url"])],
        ["name": "unpin", "description": "Remove a pinned page, by its id or its address.",
         "inputSchema": schema(["id": str("Pinned page id"), "url": str("Pinned page address")])],
        ["name": "open_url", "description": "Open an address in the user's browser.",
         "inputSchema": schema(["url": str("The address"), "browser": str("Browser name, e.g. Safari, Arc, Google Chrome. Optional.")],
                               required: ["url"])],
        ["name": "get_open_tabs", "description": "List the tabs open in running Safari and Chromium-based browsers.",
         "inputSchema": schema([:])],
        ["name": "move_tabs", "description": "Move open tabs to another browser: they open there and close where they were. Pick tabs by address/title text, or all tabs of one browser.",
         "inputSchema": schema(["to": str("Target browser name, e.g. Safari, Google Chrome"),
                                "match": str("Move tabs whose address or title contains this text"),
                                "from": str("Only tabs from this browser"),
                                "all": ["type": "boolean", "description": "Move every tab of the 'from' browser"]],
                               required: ["to"])],
        ["name": "list_parked", "description": "List the parked tabs (tabs PowaBar closed because they weren't used; they wait in the sidebar's Parked list), newest first.",
         "inputSchema": schema([:])],
        ["name": "park_tabs", "description": "Park open tabs now: close them and keep them in the Parked list. Pick tabs by address/title text.",
         "inputSchema": schema(["match": str("Park tabs whose address or title contains this text"),
                                "browser": str("Only tabs from this browser")], required: ["match"])],
        ["name": "reopen_parked", "description": "Reopen parked tabs (and take them off the list), by id or by address/title text.",
         "inputSchema": schema(["id": str("Parked tab id"), "match": str("Reopen parked tabs whose address or title contains this text")])],
        ["name": "list_clips", "description": "List the clips (pieces of text kept in the sidebar) of a space, or find them by text in all spaces. Long ones are cut short; use get_clip for the whole text.",
         "inputSchema": schema(["space": spaceArg, "query": str("Only clips containing this text, in any space")])],
        ["name": "get_clip", "description": "The whole text of a clip.",
         "inputSchema": schema(["id": str("Clip id")], required: ["id"])],
        ["name": "add_clip", "description": "Keep a piece of text as a clip in the sidebar.",
         "inputSchema": schema(["text": str("The text"), "name": str("Display name"), "space": spaceArg], required: ["text"])],
        ["name": "delete_clip", "description": "Delete a clip.",
         "inputSchema": schema(["id": str("Clip id")], required: ["id"])],
        ["name": "save_open_tabs", "description": "Save every open tab (optionally of one browser) into a new folder.",
         "inputSchema": schema(["folder_name": str("Name of the folder to create"), "space": spaceArg,
                                "browser": str("Only tabs from this browser")], required: ["folder_name"])],
    ]

    private struct ToolError: Error { let message: String }

    private static func call(_ name: String, _ a: [String: Any], _ store: Store) -> (String, Bool) {
        do {
            return (try dispatch(name, a, store), false)
        } catch let e as ToolError {
            return (e.message, true)
        } catch {
            return (error.localizedDescription, true)
        }
    }

    private static func dispatch(_ name: String, _ a: [String: Any], _ store: Store) throws -> String {
        func arg(_ k: String) -> String? {
            (a[k] as? String).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : $0 }
        }
        func need(_ k: String) throws -> String {
            guard let v = arg(k) else { throw ToolError(message: "Missing argument: \(k)") }
            return v
        }

        switch name {
        case "list_spaces":
            let current = store.currentSpace?.id
            return store.library.spaces.map { s in
                "- \(s.name)\(s.id == current ? " (current)" : "") — \(s.items.flattenedLinks().count) links — id: \(s.id.uuidString)"
            }.joined(separator: "\n")

        case "list_items":
            let s = try space(arg("space"), store)
            let body = s.items.isEmpty ? "(empty)" : tree(s.items, depth: 0)
            return "Space: \(s.name) (id: \(s.id.uuidString))\n\(body)"

        case "search":
            let q = try need("query")
            var hits: [(Int, String)] = []
            for s in store.library.spaces {
                for (n, path) in s.items.flattenedLinks() {
                    let hay = ([s.name] + path + [n.name]).joined(separator: " › ")
                    let score = [Fuzzy.score(q, n.name), Fuzzy.score(q, n.url ?? "").map { $0 - 100 },
                                 Fuzzy.score(q, hay).map { $0 - 150 }].compactMap { $0 }.max()
                    if let score { hits.append((score, "- [saved] \(n.name) — \(n.url ?? "") — in \(([s.name] + path).joined(separator: " › ")) — id: \(n.id.uuidString)")) }
                }
            }
            if a["include_open_tabs"] as? Bool == true {
                for t in LiveTabsModel.fetchAll().0 {
                    let score = [Fuzzy.score(q, t.title), Fuzzy.score(q, t.url).map { $0 - 100 }].compactMap { $0 }.max()
                    if let score { hits.append((score, "- [open tab, \(Browsers.name(t.browserID))] \(t.displayTitle) — \(t.url)")) }
                }
            }
            let lines = hits.sorted { $0.0 > $1.0 }.prefix(25).map(\.1)
            return lines.isEmpty ? "No matches for “\(q)”." : lines.joined(separator: "\n")

        case "add_link":
            guard let url = Browsers.normalizedURL(try need("url")) else { throw ToolError(message: "Not a valid URL.") }
            let s = try space(arg("space"), store)
            var folderID: UUID?
            if let f = arg("folder") {
                if let existing = folder(f, in: s) { folderID = existing.id }
                else {
                    let nf = Node.folder(f)
                    store.update { lib in lib.spaces[lib.spaceIndex(s.id)!].items.append(nf) }
                    folderID = nf.id
                }
            }
            let title = arg("name") ?? blocking { await PageTitle.fetch(url) } ?? Browsers.host(url.absoluteString)
            let node = Node.link(title, url: url.absoluteString)
            store.update { lib in
                guard let i = lib.spaceIndex(s.id) else { return }
                if !lib.spaces[i].items.insertNode(node, intoFolder: folderID) { lib.spaces[i].items.append(node) }
            }
            return "Saved “\(title)” in \(s.name)\(arg("folder").map { " › \($0)" } ?? ""). id: \(node.id.uuidString)"

        case "create_folder":
            let nameArg = try need("name")
            let s = try space(arg("space"), store)
            var parent: UUID?
            if let p = arg("parent_folder") {
                guard let pf = folder(p, in: s) else { throw ToolError(message: "Folder “\(p)” not found in \(s.name).") }
                parent = pf.id
            }
            let nf = Node.folder(nameArg)
            store.update { lib in
                guard let i = lib.spaceIndex(s.id) else { return }
                lib.spaces[i].items.insertNode(nf, intoFolder: parent)
            }
            return "Created folder “\(nameArg)” in \(s.name). id: \(nf.id.uuidString)"

        case "create_space":
            let nameArg = try need("name")
            var sp = Space(name: nameArg)
            if let c = arg("color") { sp.colorHex = c }
            if let sym = arg("symbol") { sp.symbol = sym }
            store.update { $0.spaces.append(sp) }
            return "Created space “\(nameArg)”. id: \(sp.id.uuidString)"

        case "move_item":
            guard let id = UUID(uuidString: try need("id")), store.library.locate(id) != nil else {
                throw ToolError(message: "No item with that id.")
            }
            let s = try space(arg("space"), store)
            var target: UUID?
            if let f = arg("folder") {
                guard let tf = folder(f, in: s) else { throw ToolError(message: "Folder “\(f)” not found in \(s.name).") }
                target = tf.id
            }
            var ok = false
            store.update { ok = $0.moveNode(id, toSpace: s.id, folder: target) }
            if !ok { throw ToolError(message: "Could not move the item there (a folder cannot go inside itself).") }
            return "Moved to \(s.name)\(arg("folder").map { " › \($0)" } ?? "")."

        case "rename_item":
            guard let id = UUID(uuidString: try need("id")) else { throw ToolError(message: "Invalid id.") }
            let newName = try need("name")
            var ok = false
            store.update { ok = $0.mutateNode(id) { $0.name = newName } }
            if !ok { throw ToolError(message: "No item with that id.") }
            return "Renamed to “\(newName)”."

        case "delete_item":
            guard let id = UUID(uuidString: try need("id")) else { throw ToolError(message: "Invalid id.") }
            var removed: Node?
            store.update { removed = $0.removeNode(id) }
            guard let removed else { throw ToolError(message: "No item with that id.") }
            return "Deleted “\(removed.name)”."

        case "list_pinned":
            let pins = store.library.pinned
            if pins.isEmpty { return "No pinned pages." }
            return pins.enumerated().map { "\($0.offset + 1). \($0.element.name) — \($0.element.url ?? "") — id: \($0.element.id.uuidString)" }
                .joined(separator: "\n")

        case "pin_url":
            guard let url = Browsers.normalizedURL(try need("url")) else { throw ToolError(message: "Not a valid URL.") }
            if let existing = store.library.pinned.first(where: { AppState.sameURL($0.url, url.absoluteString) }) {
                return "Already pinned as “\(existing.name)”. id: \(existing.id.uuidString)"
            }
            let title = arg("name") ?? blocking { await PageTitle.fetch(url) } ?? Browsers.host(url.absoluteString)
            let node = Node.link(title, url: url.absoluteString)
            let position = (a["position"] as? Int) ?? (a["position"] as? Double).map(Int.init)
            store.update { lib in
                if let p = position { lib.pinned.insert(node, at: min(max(p - 1, 0), lib.pinned.count)) } else { lib.pinned.append(node) }
            }
            return "Pinned “\(title)”. id: \(node.id.uuidString)"

        case "unpin":
            let id = arg("id").flatMap(UUID.init(uuidString:))
            let address = arg("url")
            guard id != nil || address != nil else { throw ToolError(message: "Give the id or the url of the pinned page.") }
            var removed: Node?
            store.update { lib in
                if let i = lib.pinned.firstIndex(where: { $0.id == id || (address != nil && AppState.sameURL($0.url, address)) }) {
                    removed = lib.pinned.remove(at: i)
                }
            }
            guard let removed else { throw ToolError(message: "No pinned page matches.") }
            return "Unpinned “\(removed.name)”."

        case "move_space":
            let sp = try space(try need("space"), store)
            guard let pos = (a["position"] as? Int) ?? (a["position"] as? Double).map(Int.init) else {
                throw ToolError(message: "Missing argument: position")
            }
            store.update { lib in
                guard let i = lib.spaceIndex(sp.id) else { return }
                let moved = lib.spaces.remove(at: i)
                lib.spaces.insert(moved, at: min(max(pos - 1, 0), lib.spaces.count))
            }
            return "Spaces: " + store.library.spaces.map(\.name).joined(separator: ", ")

        case "open_url":
            guard let url = Browsers.normalizedURL(try need("url")) else { throw ToolError(message: "Not a valid URL.") }
            var bid: String?
            if let b = arg("browser") {
                guard let match = Browsers.installed.first(where: { $0.name.localizedCaseInsensitiveContains(b) || $0.bundleID == b }) else {
                    throw ToolError(message: "Browser “\(b)” is not installed. Installed: \(Browsers.installed.map(\.name).joined(separator: ", "))")
                }
                bid = match.bundleID
            }
            Browsers.openSync(url, bundleID: bid ?? (Prefs.defaultBrowser.isEmpty ? nil : Prefs.defaultBrowser))
            return "Opened \(url.absoluteString)."

        case "get_open_tabs":
            let (tabs, errors) = LiveTabsModel.fetchAll()
            var out = tabs.map { "- [\(Browsers.name($0.browserID))\($0.active ? ", active" : "")] \($0.displayTitle) — \($0.url)" }
            out += errors.map { "! \(Browsers.name($0.key)): \($0.value)" }
            return out.isEmpty ? "No open tabs found in running Safari or Chromium browsers." : out.joined(separator: "\n")

        case "move_tabs":
            func browser(_ name: String) throws -> String {
                guard let b = Browsers.installed.first(where: { $0.name.localizedCaseInsensitiveContains(name) || $0.bundleID == name }) else {
                    throw ToolError(message: "Browser “\(name)” is not installed. Installed: \(Browsers.installed.map(\.name).joined(separator: ", "))")
                }
                return b.bundleID
            }
            let to = try browser(try need("to"))
            let from = try arg("from").map(browser)
            let match = arg("match")
            guard match != nil || (a["all"] as? Bool == true && from != nil) else {
                throw ToolError(message: "Give 'match', or 'all': true with 'from'.")
            }
            let (all, _) = LiveTabsModel.fetchAll()
            let picked = all.filter { t in
                t.browserID != to && (from == nil || t.browserID == from)
                    && (match.map { t.url.localizedCaseInsensitiveContains($0) || t.title.localizedCaseInsensitiveContains($0) } ?? true)
            }
            guard !picked.isEmpty else { return "No matching tabs." }
            let moved = LiveTabsModel.moveSync(picked, to: to)
            return moved > 0 ? "Moved \(moved) tab(s) to \(Browsers.name(to))." : "Could not move the tabs (browser pages like about: or chrome:// can't move)."

        case "list_parked":
            let parked = store.library.parked
            if parked.isEmpty { return "No parked tabs." }
            let f = ISO8601DateFormatter()
            return parked.map { "- \($0.displayTitle) — \($0.url) [from \(Browsers.name($0.browserID)), parked \(f.string(from: $0.parkedAt))] id: \($0.id.uuidString)" }
                .joined(separator: "\n")

        case "park_tabs":
            let match = try need("match")
            let b = arg("browser")
            let picked = LiveTabsModel.fetchAll().0.filter { t in
                LiveTabsModel.isMovable(t)
                    && (t.url.localizedCaseInsensitiveContains(match) || t.title.localizedCaseInsensitiveContains(match))
                    && (b.map { Browsers.name(t.browserID).localizedCaseInsensitiveContains($0) } ?? true)
            }
            guard !picked.isEmpty else { return "No matching tabs." }
            store.update { lib in
                for t in picked.reversed() {
                    lib.parked.removeAll { $0.url == t.url }
                    lib.parked.insert(ParkedTab(title: t.title, url: t.url, browserID: t.browserID), at: 0)
                }
            }
            LiveTabsModel.closeSync(picked)
            return "Parked \(picked.count) tab(s)."

        case "reopen_parked":
            let id = arg("id").flatMap(UUID.init(uuidString:))
            let match = arg("match")
            guard id != nil || match != nil else { throw ToolError(message: "Give 'id' or 'match'.") }
            let picked = store.library.parked.filter { p in
                p.id == id || (match.map { p.url.localizedCaseInsensitiveContains($0) || p.title.localizedCaseInsensitiveContains($0) } ?? false)
            }
            guard !picked.isEmpty else { return "No parked tab matches." }
            for p in picked.reversed() {
                guard let url = URL(string: p.url) else { continue }
                let installed = NSWorkspace.shared.urlForApplication(withBundleIdentifier: p.browserID) != nil
                Browsers.openSync(url, bundleID: installed ? p.browserID : nil)
            }
            let ids = Set(picked.map(\.id))
            store.update { $0.parked.removeAll { ids.contains($0.id) } }
            return "Reopened \(picked.count) tab(s)."

        case "list_clips":
            let clips = ClipStore(watch: false)
            let found: [Clip]
            if let q = arg("query") {
                found = clips.clips.filter { $0.text.localizedCaseInsensitiveContains(q) || $0.name?.localizedCaseInsensitiveContains(q) == true }
            } else {
                found = clips.clips(in: try space(arg("space"), store).id, of: store.library.spaces)
            }
            guard !found.isEmpty else { return "No clips." }
            return found.map { c in
                let text = c.text.count > 200 ? String(c.text.prefix(200)) + "… (\(c.text.count) characters)" : c.text
                return "- \(c.name.map { "“\($0)” " } ?? "")id: \(c.id.uuidString)\n\(text)"
            }.joined(separator: "\n")

        case "get_clip":
            let id = UUID(uuidString: try need("id"))
            guard let c = ClipStore(watch: false).clips.first(where: { $0.id == id }) else { throw ToolError(message: "No clip with that id.") }
            return c.text

        case "add_clip":
            guard let text = a["text"] as? String else { throw ToolError(message: "Missing argument: text") }
            let s = try space(arg("space"), store)
            switch ClipStore(watch: false).add(text, name: arg("name"), to: s.id) {
            case .new(let c): return "Kept in \(s.name). id: \(c.id.uuidString)"
            case .known(let c): return "Already in \(s.name). id: \(c.id.uuidString)"
            case .empty: throw ToolError(message: "The text is empty.")
            case .tooLong: throw ToolError(message: "Too long: at most \(ClipStore.maxLength) characters.")
            }

        case "delete_clip":
            let id = UUID(uuidString: try need("id"))
            let clips = ClipStore(watch: false)
            guard let c = clips.clips.first(where: { $0.id == id }) else { throw ToolError(message: "No clip with that id.") }
            clips.update { $0.removeAll { $0.id == id } }
            return "Deleted “\(c.title)”."

        case "save_open_tabs":
            let folderName = try need("folder_name")
            let s = try space(arg("space"), store)
            var tabs = LiveTabsModel.fetchAll().0.filter { !$0.url.isEmpty }
            if let b = arg("browser") {
                tabs = tabs.filter { Browsers.name($0.browserID).localizedCaseInsensitiveContains(b) }
            }
            guard !tabs.isEmpty else { throw ToolError(message: "No open tabs to save.") }
            var nf = Node.folder(folderName, children: tabs.map { Node.link($0.displayTitle, url: $0.url) })
            nf.tabSet = true
            store.update { lib in lib.spaces[lib.spaceIndex(s.id)!].items.append(nf) }
            return "Saved \(tabs.count) tabs into “\(folderName)” in \(s.name)."

        default:
            throw ToolError(message: "Unknown tool: \(name)")
        }
    }

    // MARK: Helpers

    private static func space(_ ref: String?, _ store: Store) throws -> Space {
        guard let ref else {
            guard let s = store.currentSpace else { throw ToolError(message: "No spaces.") }
            return s
        }
        if let s = store.library.spaces.first(where: { $0.id.uuidString.caseInsensitiveCompare(ref) == .orderedSame
            || $0.name.caseInsensitiveCompare(ref) == .orderedSame }) {
            return s
        }
        throw ToolError(message: "Space “\(ref)” not found. Spaces: \(store.library.spaces.map(\.name).joined(separator: ", "))")
    }

    private static func folder(_ ref: String, in s: Space) -> Node? {
        let folders = s.items.flattenedFolders().map(\.node)
        return folders.first { $0.id.uuidString.caseInsensitiveCompare(ref) == .orderedSame }
            ?? folders.first { $0.name.caseInsensitiveCompare(ref) == .orderedSame }
    }

    private static func tree(_ nodes: [Node], depth: Int) -> String {
        nodes.map { n in
            let pad = String(repeating: "  ", count: depth)
            if n.kind == .folder {
                let head = "\(pad)- 📁 \(n.name) (id: \(n.id.uuidString))"
                let kids = n.children ?? []
                return kids.isEmpty ? head : head + "\n" + tree(kids, depth: depth + 1)
            }
            return "\(pad)- \(n.name) — \(n.url ?? "") (id: \(n.id.uuidString))"
        }.joined(separator: "\n")
    }

    private final class Box<T> { var value: T?; }

    private static func blocking<T>(_ f: @escaping () async -> T?) -> T? {
        let sem = DispatchSemaphore(value: 0)
        let box = Box<T>()
        Task.detached {
            box.value = await f()
            sem.signal()
        }
        sem.wait()
        return box.value
    }
}
