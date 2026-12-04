import AppKit

enum BrowserFamily {
    /// Scriptable like Safari (tabs have `name`, windows have `current tab`).
    case safari
    /// Scriptable like Chrome (tabs have `title`, windows have `active tab`).
    case chromium
    /// Not scriptable for tabs (Firefox and forks, some newer browsers): links open, live tabs unavailable.
    case other
}

struct BrowserInfo: Identifiable, Hashable {
    let bundleID: String
    let name: String
    let family: BrowserFamily
    var id: String { bundleID }
    var supportsLiveTabs: Bool { family != .other }
}

enum Browsers {
    static let arcID = "company.thebrowser.Browser"

    static let known: [BrowserInfo] = [
        .init(bundleID: "com.apple.Safari", name: "Safari", family: .safari),
        .init(bundleID: "com.apple.SafariTechnologyPreview", name: "Safari Technology Preview", family: .safari),
        .init(bundleID: "com.google.Chrome", name: "Google Chrome", family: .chromium),
        .init(bundleID: "com.google.Chrome.beta", name: "Chrome Beta", family: .chromium),
        .init(bundleID: "com.google.Chrome.dev", name: "Chrome Dev", family: .chromium),
        .init(bundleID: "com.google.Chrome.canary", name: "Chrome Canary", family: .chromium),
        .init(bundleID: "org.chromium.Chromium", name: "Chromium", family: .chromium),
        .init(bundleID: arcID, name: "Arc", family: .chromium),
        .init(bundleID: "com.brave.Browser", name: "Brave", family: .chromium),
        .init(bundleID: "com.brave.Browser.beta", name: "Brave Beta", family: .chromium),
        .init(bundleID: "com.microsoft.edgemac", name: "Microsoft Edge", family: .chromium),
        .init(bundleID: "com.vivaldi.Vivaldi", name: "Vivaldi", family: .chromium),
        .init(bundleID: "com.operasoftware.Opera", name: "Opera", family: .chromium),
        .init(bundleID: "company.thebrowser.dia", name: "Dia", family: .other),
        .init(bundleID: "net.imput.helium", name: "Helium", family: .other),
        .init(bundleID: "com.kagi.kagimacOS", name: "Orion", family: .other),
        .init(bundleID: "org.mozilla.firefox", name: "Firefox", family: .other),
        .init(bundleID: "org.mozilla.firefoxdeveloperedition", name: "Firefox Developer Edition", family: .other),
        .init(bundleID: "app.zen-browser.zen", name: "Zen", family: .other),
        .init(bundleID: "org.mozilla.librewolf", name: "LibreWolf", family: .other),
        .init(bundleID: "com.duckduckgo.macos.browser", name: "DuckDuckGo", family: .other),
    ]

    static func info(_ bundleID: String) -> BrowserInfo? { known.first { $0.bundleID == bundleID } }

    static var installed: [BrowserInfo] {
        known.filter { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0.bundleID) != nil }
    }

    static func isRunning(_ bundleID: String) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
    }

    static var systemDefaultID: String? {
        guard let probe = URL(string: "https://example.com"),
              let app = NSWorkspace.shared.urlForApplication(toOpen: probe) else { return nil }
        return Bundle(url: app)?.bundleIdentifier
    }

    static func name(_ bundleID: String) -> String {
        info(bundleID)?.name
            ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)?.deletingPathExtension().lastPathComponent
            ?? bundleID
    }

    static func icon(_ bundleID: String) -> NSImage? {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        return NSWorkspace.shared.icon(forFile: url.path)
    }

    /// Opens `url`, in a specific browser when one is given and installed.
    static func open(_ url: URL, bundleID: String?) {
        if let bundleID, !bundleID.isEmpty,
           let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            let cfg = NSWorkspace.OpenConfiguration()
            cfg.activates = true
            NSWorkspace.shared.open([url], withApplicationAt: app, configuration: cfg)
        } else {
            NSWorkspace.shared.open(url)
        }
    }

    /// Blocking variant for the MCP server, which has no run loop to finish an asynchronous open.
    static func openSync(_ url: URL, bundleID: String?) {
        guard let bundleID, !bundleID.isEmpty,
              let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            NSWorkspace.shared.open(url); return
        }
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.activates = true
        let sem = DispatchSemaphore(value: 0)
        NSWorkspace.shared.open([url], withApplicationAt: app, configuration: cfg) { _, _ in sem.signal() }
        _ = sem.wait(timeout: .now() + 15)
    }

    /// Turns "example.com/x" into "https://example.com/x"; nil when it does not look like a URL.
    static func normalizedURL(_ raw: String) -> URL? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty, !s.contains(" ") else { return nil }
        if let u = URL(string: s), let scheme = u.scheme, !scheme.isEmpty,
           s.contains("://") || scheme == "mailto" || scheme == "about" {
            return u
        }
        let hostPart = s.split(separator: "/").first.map(String.init) ?? s
        let looksLikeHost = hostPart.contains(".") || hostPart.hasPrefix("localhost")
        guard looksLikeHost, let u = URL(string: "https://" + s), u.host != nil else { return nil }
        return u
    }

    static func host(_ urlString: String?) -> String {
        guard let s = urlString, let h = URL(string: s)?.host else { return "" }
        return h.hasPrefix("www.") ? String(h.dropFirst(4)) : h
    }
}
