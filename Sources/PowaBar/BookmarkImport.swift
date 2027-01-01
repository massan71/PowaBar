import AppKit
import UniformTypeIdentifiers

/// Reads other browsers' bookmarks: Safari's Bookmarks.plist, the Bookmarks file of Chrome and its
/// relatives, and the HTML file every browser can export.
enum BookmarkImport {
    struct Source: Identifiable {
        let name: String
        let file: URL
        var id: String { file.path }
    }

    private static let chromiumFolders: [(id: String, path: String)] = [
        ("com.google.Chrome", "Google/Chrome"), ("com.google.Chrome.beta", "Google/Chrome Beta"),
        ("com.google.Chrome.dev", "Google/Chrome Dev"), ("com.google.Chrome.canary", "Google/Chrome Canary"),
        ("org.chromium.Chromium", "Chromium"), ("com.brave.Browser", "BraveSoftware/Brave-Browser"),
        ("com.microsoft.edgemac", "Microsoft Edge"), ("com.vivaldi.Vivaldi", "Vivaldi"),
        ("com.operasoftware.Opera", "com.operasoftware.Opera"),
    ]

    /// Browsers with bookmarks on this Mac; Chromium browsers once per profile.
    static func sources(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [Source] {
        let fm = FileManager.default
        var out: [Source] = []
        let safari = home.appendingPathComponent("Library/Safari/Bookmarks.plist")
        if Browsers.installed.contains(where: { $0.bundleID == "com.apple.Safari" }) { out.append(Source(name: "Safari", file: safari)) }
        for (id, path) in chromiumFolders {
            let base = home.appendingPathComponent("Library/Application Support/\(path)", isDirectory: true)
            let profiles = [""] + ((try? fm.contentsOfDirectory(atPath: base.path)) ?? []).sorted()
            let files = profiles.map { $0.isEmpty ? base.appendingPathComponent("Bookmarks") : base.appendingPathComponent("\($0)/Bookmarks") }
                .filter { fm.fileExists(atPath: $0.path) }
            for f in files {
                let profile = f.deletingLastPathComponent().lastPathComponent
                out.append(Source(name: Browsers.name(id) + (files.count > 1 ? " (\(profile))" : ""), file: f))
            }
        }
        return out
    }

    struct Failure: LocalizedError { let errorDescription: String? }

    /// Any of the three formats, told apart by what is in the file.
    static func read(_ data: Data) throws -> [Node] {
        let nodes: [Node]
        if let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any], plist["Children"] != nil {
            nodes = safari(plist)
        } else if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let roots = json["roots"] as? [String: Any] {
            nodes = chromium(roots)
        } else {
            let text = String(decoding: data, as: UTF8.self)
            guard text.range(of: "<a\\s[^>]*href", options: [.regularExpression, .caseInsensitive]) != nil else {
                throw Failure(errorDescription: "This file doesn't look like bookmarks.")
            }
            nodes = html(text)
        }
        guard !nodes.flattenedLinks().isEmpty else { throw Failure(errorDescription: "There are no bookmarks in it.") }
        return nodes
    }

    private static func link(_ name: String?, _ url: String?) -> Node? {
        guard let url, let u = URL(string: url), let scheme = u.scheme?.lowercased(), scheme != "javascript", scheme != "data" else { return nil }
        let title = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return .link(title.isEmpty ? (Browsers.host(url).nilIfEmpty ?? url) : title, url: url)
    }
    private static func folder(_ name: String, _ children: [Node]) -> Node? {
        guard !children.isEmpty else { return nil }
        var f = Node.folder(name.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? "Folder", children: children)
        f.expanded = false
        return f
    }

    private static func safari(_ item: [String: Any]) -> [Node] {
        ((item["Children"] as? [[String: Any]]) ?? []).compactMap { c in
            switch c["WebBookmarkType"] as? String {
            case "WebBookmarkTypeLeaf":
                return link((c["URIDictionary"] as? [String: Any])?["title"] as? String, c["URLString"] as? String)
            case "WebBookmarkTypeList":
                let names = ["BookmarksBar": "Favourites", "BookmarksMenu": "Bookmarks Menu", "com.apple.ReadingList": "Reading List"]
                let title = c["Title"] as? String ?? ""
                return folder(names[title] ?? title, safari(c))
            default: return nil     // History and other stand-ins
            }
        }
    }

    private static func chromium(_ roots: [String: Any]) -> [Node] {
        func convert(_ n: [String: Any]) -> Node? {
            if n["type"] as? String == "url" { return link(n["name"] as? String, n["url"] as? String) }
            return folder(n["name"] as? String ?? "", ((n["children"] as? [[String: Any]]) ?? []).compactMap(convert))
        }
        let order = ["bookmark_bar", "other", "synced"]
        let keys = order.filter { roots[$0] != nil } + roots.keys.filter { !order.contains($0) }.sorted()
        return keys.compactMap { (roots[$0] as? [String: Any]).flatMap(convert) }
    }

    /// The Netscape bookmark file: <DL> opens a list, <H3> names the next one, <A> is a bookmark.
    private static func html(_ text: String) -> [Node] {
        let re = try! NSRegularExpression(pattern: "<h3[^>]*>(.*?)</h3>|<a\\s([^>]*)>(.*?)</a>|<dl[^>]*>|</dl>",
                                          options: [.caseInsensitive, .dotMatchesLineSeparators])
        let ns = text as NSString
        var stack: [(name: String, nodes: [Node])] = [("", [])]
        var pending = ""
        func group(_ m: NSTextCheckingResult, _ i: Int) -> String? {
            m.range(at: i).location == NSNotFound ? nil : ns.substring(with: m.range(at: i))
        }
        func close() {
            let done = stack.removeLast()
            if done.name.isEmpty { stack[stack.count - 1].nodes += done.nodes }
            else if let f = folder(done.name, done.nodes) { stack[stack.count - 1].nodes.append(f) }
        }
        for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            if let name = group(m, 1) {
                pending = plain(name)
            } else if let attrs = group(m, 2) {
                let a = attrs as NSString
                let href = try! NSRegularExpression(pattern: "href\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)')", options: .caseInsensitive)
                if let h = href.firstMatch(in: attrs, range: NSRange(location: 0, length: a.length)) {
                    let r = h.range(at: 1).location != NSNotFound ? h.range(at: 1) : h.range(at: 2)
                    if let n = link(plain(group(m, 3) ?? ""), plain(a.substring(with: r))) { stack[stack.count - 1].nodes.append(n) }
                }
            } else if ns.substring(with: m.range).hasPrefix("</") {
                if stack.count > 1 { close() }
            } else {
                stack.append((pending, []))
                pending = ""
            }
        }
        while stack.count > 1 { close() }
        return stack[0].nodes
    }

    private static func plain(_ s: String) -> String {
        var t = s.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        for (k, v) in [("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&#x27;", "'"), ("&apos;", "'"), ("&nbsp;", " "), ("&amp;", "&")] {
            t = t.replacingOccurrences(of: k, with: v)
        }
        return t
    }
}

extension AppState {
    func importBookmarks(from source: BookmarkImport.Source) {
        DispatchQueue.main.async {
            do {
                self.finishImport(try BookmarkImport.read(Data(contentsOf: source.file)), from: source.name)
            } catch let e as BookmarkImport.Failure {
                Prompt.alert("Couldn't import from \(source.name)", message: e.localizedDescription)
            } catch {
                // Safari's own folder is closed to other apps.
                guard source.name == "Safari" else {
                    Prompt.alert("Couldn't read \(source.name)'s bookmarks", message: error.localizedDescription); return
                }
                if Prompt.confirm("macOS keeps Safari's bookmarks private",
                                  message: "In Safari, choose File › Export › Bookmarks (or Export Bookmarks), save the file, then pick it here.",
                                  button: "Choose File…") { self.importBookmarksFile(named: "Safari") }
            }
        }
    }

    func importBookmarksFile(named name: String? = nil) {
        DispatchQueue.main.async {
            NSApp.activate()
            let p = NSOpenPanel()
            p.allowedContentTypes = [.html, .propertyList, .json, .data]
            p.message = "Choose a bookmarks file exported from a browser"
            p.level = .floating + 1
            guard p.runModal() == .OK, let u = p.url else { return }
            do { self.finishImport(try BookmarkImport.read(Data(contentsOf: u)), from: name ?? u.deletingPathExtension().lastPathComponent) }
            catch { Prompt.alert("Couldn't import this file", message: error.localizedDescription) }
        }
    }

    /// Everything goes in one folder of the current space, so it is easy to sort out (or undo).
    private func finishImport(_ nodes: [Node], from name: String) {
        guard let space = currentSpace else { return }
        let n = nodes.flattenedLinks().count
        guard Prompt.confirm("Import \(n) bookmark\(n == 1 ? "" : "s") from \(name)?",
                             message: "They go in a new folder in “\(space.name)”. Your browser's own bookmarks are not changed.", button: "Import") else { return }
        add(Node.folder("From \(name)", children: nodes), to: space.id, label: "Import from \(name)")
        Toast.show("Imported \(n) bookmarks", symbol: "square.and.arrow.down")
    }
}
