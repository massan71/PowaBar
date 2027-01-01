import AppKit
import Carbon
import Combine
import os

/// A Markdown note in the Obsidian vault.
struct VaultNote: Identifiable, Hashable {
    let path: String          // absolute
    let title: String         // file name without .md
    let folder: String        // relative to the vault, "" at the root
    let urls: [String]        // pages it is about (frontmatter source / url / link)
    var id: String { path }
}

/// Obsidian integration. A vault is just a folder of Markdown files, so PowaBar reads and writes them
/// directly (no plugin, no API) and opens them in Obsidian with obsidian:// links.
///
/// - Page notes: "Note on This Page" creates (or adds to) a note about the page in front, with its
///   address in the frontmatter (`source:`, like Obsidian Web Clipper) and the selected text quoted.
///   Pages that have a note show it in the sidebar.
/// - Search: notes show up in the sidebar's search box and the command panel.
final class Obsidian: ObservableObject {
    @Published private(set) var notes: [VaultNote] = []
    @Published private(set) var vault: URL?
    private var byURL: [String: [VaultNote]] = [:]
    private var stream: FSEventStreamRef?
    private var pending: DispatchWorkItem?
    private var subs: Set<AnyCancellable> = []
    private let queue = DispatchQueue(label: "powabar.obsidian", qos: .utility)
    private static let log = Logger(subsystem: "io.github.massan71.powabar", category: "obsidian")

    var isReady: Bool { vault != nil }

    func start() {
        apply()
        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .debounce(for: .milliseconds(400), scheduler: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else { return }
                if Self.chosenVault() != self.vault { self.apply() }
            }
            .store(in: &subs)
    }

    // MARK: Vault

    /// Vaults Obsidian knows about, the open one first.
    static func knownVaults() -> [URL] {
        let file = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/obsidian/obsidian.json")
        guard let data = try? Data(contentsOf: file),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let vaults = json["vaults"] as? [String: [String: Any]] else { return [] }
        return vaults.values
            .sorted { ($0["open"] as? Bool == true ? 1 : 0, $0["ts"] as? Double ?? 0) > ($1["open"] as? Bool == true ? 1 : 0, $1["ts"] as? Double ?? 0) }
            .compactMap { ($0["path"] as? String).map { URL(fileURLWithPath: $0, isDirectory: true) } }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// Settings › Obsidian, else the vault open in Obsidian. nil when turned off or there is none.
    static func chosenVault() -> URL? {
        guard Prefs.obsidian else { return nil }
        if !Prefs.obsidianVault.isEmpty {
            let u = URL(fileURLWithPath: (Prefs.obsidianVault as NSString).expandingTildeInPath, isDirectory: true)
            return FileManager.default.fileExists(atPath: u.path) ? u : nil
        }
        return knownVaults().first
    }

    private func apply() {
        vault = Self.chosenVault()
        watch()
        rebuild()
    }

    // MARK: Index

    func rebuild() {
        guard let vault else { notes = []; byURL = [:]; return }
        queue.async {
            let found = Self.scan(vault)
            DispatchQueue.main.async {
                guard self.vault == vault else { return }
                self.notes = found
                var map: [String: [VaultNote]] = [:]
                for n in found { for u in n.urls { if let k = Self.key(u) { map[k, default: []].append(n) } } }
                self.byURL = map
                Self.log.info("indexed \(found.count) notes, \(map.count) pages")
            }
        }
    }

    private static func scan(_ vault: URL) -> [VaultNote] {
        let fm = FileManager.default
        guard let e = fm.enumerator(at: vault, includingPropertiesForKeys: [.isDirectoryKey],
                                    options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        let base = vault.standardizedFileURL.path
        var out: [VaultNote] = []
        for case let url as URL in e where url.pathExtension.lowercased() == "md" {
            let path = url.standardizedFileURL.path
            var rel = String(path.dropFirst(base.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            rel = (rel as NSString).deletingLastPathComponent
            out.append(VaultNote(path: path, title: url.deletingPathExtension().lastPathComponent,
                                 folder: rel, urls: frontmatterURLs(url)))
        }
        return out.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    /// `source:`, `url:` or `link:` in the YAML frontmatter, as a value or a list.
    static func frontmatterURLs(_ file: URL) -> [String] {
        guard let h = try? FileHandle(forReadingFrom: file) else { return [] }
        defer { try? h.close() }
        guard let data = try? h.read(upToCount: 8192), let text = String(data: data, encoding: .utf8),
              text.hasPrefix("---") else { return [] }
        var urls: [String] = []
        var inKey = false
        for raw in text.split(separator: "\n", omittingEmptySubsequences: false).dropFirst() {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line == "---" { break }
            func clean(_ s: Substring) -> String { s.trimmingCharacters(in: CharacterSet(charactersIn: " \"'")) }
            if line.hasPrefix("- "), inKey {
                let v = clean(line.dropFirst(2))
                if v.hasPrefix("http") { urls.append(v) }
                continue
            }
            inKey = false
            guard let colon = line.firstIndex(of: ":") else { continue }
            let k = line[..<colon].lowercased()
            guard ["source", "url", "link", "source_url"].contains(k) else { continue }
            let v = clean(line[line.index(after: colon)...])
            if v.isEmpty { inKey = true } else if v.hasPrefix("http") { urls.append(v) }
        }
        return urls
    }

    /// Same page = same host (without www), path (without trailing /) and query; the #fragment is ignored.
    static func key(_ s: String) -> String? {
        guard let c = URLComponents(string: s), var host = c.host?.lowercased(), !host.isEmpty else { return nil }
        if host.hasPrefix("www.") { host.removeFirst(4) }
        var path = c.path
        while path.hasSuffix("/") { path.removeLast() }
        return host + path + (c.percentEncodedQuery.map { "?" + $0 } ?? "")
    }

    func notes(for url: String?) -> [VaultNote] {
        guard let url, let k = Self.key(url) else { return [] }
        return byURL[k] ?? []
    }

    // MARK: Watching

    private func watch() {
        if let s = stream { FSEventStreamStop(s); FSEventStreamInvalidate(s); FSEventStreamRelease(s); stream = nil }
        guard let vault else { return }
        var ctx = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                       retain: nil, release: nil, copyDescription: nil)
        let cb: FSEventStreamCallback = { _, info, _, _, _, _ in
            guard let info else { return }
            Unmanaged<Obsidian>.fromOpaque(info).takeUnretainedValue().changed()
        }
        guard let s = FSEventStreamCreate(nil, cb, &ctx, [vault.path] as CFArray,
                                          FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 1.0,
                                          FSEventStreamCreateFlags(kFSEventStreamCreateFlagNone)) else { return }
        FSEventStreamSetDispatchQueue(s, .main)
        FSEventStreamStart(s)
        stream = s
    }

    private func changed() {
        pending?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.rebuild() }
        pending = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: w)
    }

    // MARK: Opening

    func open(_ note: VaultNote) { Self.openInObsidian(note.path) }

    static func openInObsidian(_ path: String) {
        var c = URLComponents()
        c.scheme = "obsidian"
        c.host = "open"
        c.queryItems = [URLQueryItem(name: "path", value: path)]
        if let u = c.url, NSWorkspace.shared.urlForApplication(toOpen: u) != nil {
            NSWorkspace.shared.open(u)
        } else {
            NSWorkspace.shared.open(URL(fileURLWithPath: path))
        }
    }

    // MARK: Writing

    /// Creates a note about the page, or adds the quote to the note it already has; returns its path.
    @discardableResult
    func notePage(title: String, url: String, quote: String?) throws -> String {
        guard let vault else { throw NoteError(message: "Choose your Obsidian vault in Settings › Obsidian.") }
        let fm = FileManager.default
        let now = Date()
        let q = quote?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        let stamp = Self.format("yyyy-MM-dd HH:mm", now)

        if let existing = notes(for: url).first {
            if let q {
                let add = "\n\n## \(stamp)\n\n" + Self.blockquote(q) + "\n"
                let h = try FileHandle(forWritingTo: URL(fileURLWithPath: existing.path))
                defer { try? h.close() }
                try h.seekToEnd()
                try h.write(contentsOf: Data(add.utf8))
            }
            return existing.path
        }

        let folder = Prefs.obsidianFolder.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        let dir = folder.isEmpty ? vault : vault.appendingPathComponent(folder, isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? Browsers.host(url)
        var name = Self.fileName(cleanTitle)
        var file = dir.appendingPathComponent(name + ".md")
        var n = 2
        while fm.fileExists(atPath: file.path) {
            name = Self.fileName(cleanTitle) + " \(n)"
            file = dir.appendingPathComponent(name + ".md")
            n += 1
        }
        var body = """
        ---
        source: \(url)
        title: "\(cleanTitle.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\""))"
        created: \(stamp)
        tags:
          - web
        ---

        # \(cleanTitle)

        [\(Browsers.host(url))](\(url))

        """
        if let q { body += "\n" + Self.blockquote(q) + "\n" }
        try Data(body.utf8).write(to: file, options: .withoutOverwriting)
        rebuild()
        return file.path
    }

    struct NoteError: Error, LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    private static func blockquote(_ s: String) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false).map { "> " + $0 }.joined(separator: "\n")
    }

    /// Obsidian forbids \ / : and treats # ^ [ ] | as link syntax.
    private static func fileName(_ title: String) -> String {
        let bad = CharacterSet(charactersIn: "\\/:*?\"<>|#^[]\n\r\t")
        let s = title.components(separatedBy: bad).joined(separator: " ")
            .replacingOccurrences(of: "  ", with: " ").trimmingCharacters(in: .whitespaces)
        let cut = String(s.prefix(80)).trimmingCharacters(in: CharacterSet(charactersIn: " ."))
        return cut.isEmpty ? "Web note" : cut
    }

    private static func format(_ f: String, _ d: Date) -> String {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = f
        return df.string(from: d)
    }

    // MARK: Selected text

    /// The text selected in the browser in front: copies it with ⌘C, reads it, then puts back what
    /// the clipboard held. Needs Accessibility access (to send the keystroke); nil without it.
    static func captureSelection(wanted: Bool = Prefs.obsidianQuote, _ done: @escaping (String?) -> Void) {
        guard wanted, AXIsProcessTrusted(),
              let front = NSWorkspace.shared.frontmostApplication,
              Browsers.info(front.bundleIdentifier ?? "") != nil else { done(nil); return }
        let pb = NSPasteboard.general
        let saved: [[(NSPasteboard.PasteboardType, Data)]] = (pb.pasteboardItems ?? []).map { item in
            item.types.compactMap { t in item.data(forType: t).map { (t, $0) } }
        }
        let before = pb.changeCount
        AppState.shared.clipHistory.paused = true
        let src = CGEventSource(stateID: .hidSystemState)
        let down = CGEvent(keyboardEventSource: src, virtualKey: CGKeyCode(kVK_ANSI_C), keyDown: true)
        let up = CGEvent(keyboardEventSource: src, virtualKey: CGKeyCode(kVK_ANSI_C), keyDown: false)
        down?.flags = .maskCommand
        up?.flags = .maskCommand
        down?.postToPid(front.processIdentifier)
        up?.postToPid(front.processIdentifier)

        var tries = 0
        func check() {
            if pb.changeCount != before || tries >= 12 {
                let text = pb.changeCount != before ? pb.string(forType: .string) : nil
                if pb.changeCount != before {
                    pb.clearContents()
                    let items = saved.map { pairs -> NSPasteboardItem in
                        let it = NSPasteboardItem()
                        for (t, d) in pairs { it.setData(d, forType: t) }
                        return it
                    }
                    if !items.isEmpty { pb.writeObjects(items) }
                }
                AppState.shared.clipHistory.paused = false
                done(text)
                return
            }
            tries += 1
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { check() }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { check() }
    }
}

extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
