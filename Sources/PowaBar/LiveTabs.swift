import AppKit
import Combine

struct LiveTab: Identifiable, Hashable {
    let browserID: String
    let windowID: String
    let index: Int
    let active: Bool
    let title: String
    let url: String
    var id: String { "\(browserID)|\(windowID)|\(index)" }
    var displayTitle: String { title.isEmpty ? (url.isEmpty ? "Untitled" : url) : title }
}

/// Reads and drives browser tabs through AppleScript (Automation permission).
/// Only browsers that are already running are queried, so nothing gets launched by accident.
final class LiveTabsModel: ObservableObject {
    @Published private(set) var tabs: [LiveTab] = []
    @Published private(set) var errors: [String: String] = [:]   // browser bundle id -> message

    private var refreshing = false

    struct Group: Identifiable { let browser: BrowserInfo; let tabs: [LiveTab]; var id: String { browser.id } }

    var groups: [Group] {
        var order: [String] = []
        var byBrowser: [String: [LiveTab]] = [:]
        for t in tabs {
            if byBrowser[t.browserID] == nil { order.append(t.browserID) }
            byBrowser[t.browserID, default: []].append(t)
        }
        return order.compactMap { id in Browsers.info(id).map { Group(browser: $0, tabs: byBrowser[id] ?? []) } }
    }

    func refresh() {
        guard !refreshing else { return }
        refreshing = true
        AppleScript.queue.async {
            let (tabs, errors) = LiveTabsModel.fetchAll()
            DispatchQueue.main.async {
                if tabs != self.tabs { self.tabs = tabs }
                if errors != self.errors { self.errors = errors }
                self.refreshing = false
            }
        }
    }

    func activate(_ tab: LiveTab) {
        AppleScript.queue.async {
            _ = AppleScript.run(LiveTabsModel.activateScript(tab))
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self.refresh() }
        }
    }

    func close(_ tab: LiveTab) {
        tabs.removeAll { $0.id == tab.id }
        AppleScript.queue.async {
            _ = AppleScript.run("tell application id \"\(tab.browserID)\" to close tab \(tab.index) of window id \(Self.windowRef(tab.windowID))")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { self.refresh() }
        }
    }

    /// Tabs that can live in another browser (web pages and files; not about:, chrome:// and the like).
    static func isMovable(_ t: LiveTab) -> Bool {
        guard let scheme = URL(string: t.url)?.scheme?.lowercased() else { return false }
        return ["http", "https", "file"].contains(scheme)
    }

    /// Moves tabs to another browser: opens them there (in order) and, only once that browser has
    /// accepted them, closes them where they were. Tabs that can't move (about:, chrome://…) stay.
    func move(_ list: [LiveTab], to bundleID: String, done: ((Int) -> Void)? = nil) {
        let movable = list.filter { Self.isMovable($0) && $0.browserID != bundleID }
        let urls = movable.compactMap { URL(string: $0.url) }
        guard !urls.isEmpty, let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            done?(0); return
        }
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.activates = true
        NSWorkspace.shared.open(urls, withApplicationAt: app, configuration: cfg) { _, error in
            DispatchQueue.main.async {
                guard error == nil else { done?(0); return }
                self.closeAll(movable)
                done?(movable.count)
            }
        }
    }

    func closeAll(_ list: [LiveTab]) {
        let ids = Set(list.map(\.id))
        tabs.removeAll { ids.contains($0.id) }
        AppleScript.queue.async {
            Self.closeSync(list)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self.refresh() }
        }
    }

    /// Closes several tabs; per window from the last index down, so earlier indexes stay valid.
    static func closeSync(_ list: [LiveTab]) {
        let ordered = list.sorted { ($0.browserID, $0.windowID, -$0.index) < ($1.browserID, $1.windowID, -$1.index) }
        for t in ordered {
            _ = AppleScript.run("tell application id \"\(t.browserID)\" to close tab \(t.index) of window id \(windowRef(t.windowID))")
        }
    }

    /// Blocking variant for the MCP server (no main run loop there). Returns how many tabs moved.
    static func moveSync(_ list: [LiveTab], to bundleID: String) -> Int {
        let movable = list.filter { isMovable($0) && $0.browserID != bundleID }
        let urls = movable.compactMap { URL(string: $0.url) }
        guard !urls.isEmpty, let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return 0 }
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.activates = true
        let sem = DispatchSemaphore(value: 0)
        var ok = false
        NSWorkspace.shared.open(urls, withApplicationAt: app, configuration: cfg) { _, error in ok = error == nil; sem.signal() }
        guard sem.wait(timeout: .now() + 20) == .success, ok else { return 0 }
        closeSync(movable)
        return movable.count
    }

    // MARK: - Synchronous helpers (call off the main thread, or from the MCP server)

    static func fetchAll() -> ([LiveTab], [String: String]) {
        var all: [LiveTab] = []
        var errors: [String: String] = [:]
        for b in Browsers.installed where b.supportsLiveTabs && Browsers.isRunning(b.bundleID) {
            let (out, err) = AppleScript.run(listScript(b))
            if let err { errors[b.bundleID] = err; continue }
            all += parse(out ?? "", browserID: b.bundleID)
        }
        return (all, errors)
    }

    /// Title and URL of the active tab in the given browser's front window.
    static func activePage(in bundleID: String) -> (title: String, url: String)? {
        guard let b = Browsers.info(bundleID), b.supportsLiveTabs, Browsers.isRunning(bundleID) else { return nil }
        let tabRef = b.family == .safari ? "current tab of front window" : "active tab of front window"
        let titleProp = b.family == .safari ? "name" : "title"
        let src = """
        tell application id "\(bundleID)"
            set t to \(tabRef)
            return ((\(titleProp) of t) as text) & (character id 31) & ((URL of t) as text)
        end tell
        """
        guard let out = AppleScript.run(src).0 else { return nil }
        let parts = out.components(separatedBy: "\u{1F}")
        guard parts.count == 2, !parts[1].isEmpty, parts[1] != "missing value" else { return nil }
        return (parts[0], parts[1])
    }

    private static func parse(_ out: String, browserID: String) -> [LiveTab] {
        out.split(separator: "\u{1E}", omittingEmptySubsequences: true).compactMap { rec in
            let f = rec.split(separator: "\u{1F}", omittingEmptySubsequences: false).map(String.init)
            guard f.count >= 5, let idx = Int(f[1]) else { return nil }
            let url = f[4] == "missing value" ? "" : f[4]
            return LiveTab(browserID: browserID, windowID: f[0], index: idx, active: f[2] == "true", title: f[3], url: url)
        }
    }

    static func windowRef(_ id: String) -> String { Int(id) != nil ? id : "\"\(id)\"" }

    private static func listScript(_ b: BrowserInfo) -> String {
        let safari = b.family == .safari
        return """
        set us to character id 31
        set rs to character id 30
        set out to ""
        tell application id "\(b.bundleID)"
            repeat with w in windows
                try
                    set wid to (id of w) as text
                    \(safari ? "set ai to index of current tab of w" : "set aid to id of active tab of w")
                    set ti to 0
                    repeat with t in tabs of w
                        set ti to ti + 1
                        set tt to ""
                        set tu to ""
                        try
                            set tt to (\(safari ? "name" : "title") of t) as text
                        end try
                        try
                            set tu to (URL of t) as text
                        end try
                        \(safari ? "set isA to (ti is ai)" : "set isA to ((id of t) is aid)")
                        set out to out & wid & us & ti & us & (isA as text) & us & tt & us & tu & rs
                    end repeat
                end try
            end repeat
        end tell
        return out
        """
    }

    /// Opens the addresses in a new window; nil for browsers that can't be scripted.
    static func windowScript(_ urls: [URL], in bundleID: String) -> String? {
        guard let b = Browsers.info(bundleID), b.supportsLiveTabs, let first = urls.first else { return nil }
        func quoted(_ u: URL) -> String {
            "\"" + u.absoluteString.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
        }
        let open = b.family == .safari
            ? "make new document with properties {URL:\(quoted(first))}"
            : "make new window\n    set URL of active tab of front window to \(quoted(first))"
        let more = urls.dropFirst().map { "    tell front window to make new tab with properties {URL:\(quoted($0))}" }
        return """
        tell application id "\(bundleID)"
            activate
            \(open)
        \(more.joined(separator: "\n"))
        end tell
        """
    }

    private static func activateScript(_ t: LiveTab) -> String {
        let w = "window id \(windowRef(t.windowID))"
        if Browsers.info(t.browserID)?.family == .safari {
            return """
            tell application id "\(t.browserID)"
                set w to \(w)
                set current tab of w to tab \(t.index) of w
                set index of w to 1
                activate
            end tell
            """
        }
        if t.browserID == Browsers.arcID {
            return """
            tell application id "\(t.browserID)"
                tell tab \(t.index) of \(w) to select
                activate
            end tell
            """
        }
        return """
        tell application id "\(t.browserID)"
            set w to \(w)
            set active tab index of w to \(t.index)
            set index of w to 1
            activate
        end tell
        """
    }
}

enum AppleScript {
    /// NSAppleScript is not thread-safe: every script runs on this one queue.
    static let queue = DispatchQueue(label: "powabar.applescript", qos: .userInitiated)

    static func run(_ source: String) -> (String?, String?) {
        var err: NSDictionary?
        guard let script = NSAppleScript(source: source) else { return (nil, "Invalid script") }
        let result = script.executeAndReturnError(&err)
        if let err {
            let code = err[NSAppleScript.errorNumber] as? Int ?? 0
            if code == -1743 {
                return (nil, "Not allowed. Enable PowaBar in System Settings › Privacy & Security › Automation.")
            }
            return (nil, err[NSAppleScript.errorMessage] as? String ?? "AppleScript error \(code)")
        }
        return (result.stringValue, nil)
    }
}
