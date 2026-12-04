import AppKit
import Combine
import os

/// Tab Parking: tabs you haven't looked at for a while (any browser) are closed and kept in the
/// sidebar's Parked list, where they can be reopened, saved or pinned; they're forgotten after a month.
///
/// "Looked at" = the tab was in front in its window: the front browser is checked every 30 seconds
/// and every browser's tabs every 5 minutes (every 3 seconds while the sidebar is open).
final class TabParking {
    private unowned let state: AppState
    /// "bundleID|url" → last time the tab was in front (or first seen).
    private var lastSeen: [String: Date] = [:]
    private var subs: Set<AnyCancellable> = []
    private var timers: [Timer] = []
    private var dirty = false
    private var lastSweep = Date.distantPast
    private static let log = Logger(subsystem: "io.github.massan71.powabar", category: "parking")

    private var store: Store { state.store }
    private var fileURL: URL { Store.directory.appendingPathComponent("tab-activity.json") }

    init(state: AppState) { self.state = state }

    func start() {
        load()
        state.tabs.$tabs.dropFirst().sink { [weak self] tabs in self?.observe(tabs) }.store(in: &subs)
        let tick = Timer(timeInterval: 30, repeats: true) { [weak self] _ in self?.tick() }
        let hourly = Timer(timeInterval: 3600, repeats: true) { [weak self] _ in self?.expire() }
        for t in [tick, hourly] { RunLoop.main.add(t, forMode: .common) }
        timers = [tick, hourly]
        expire()
        if Prefs.parking { _ = Self.enabledSince }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { self.tick() }
    }

    /// Every 30 s: the front browser's tab; every few minutes, all tabs, parking the ones that qualify.
    private func tick() {
        checkFrontBrowser()
        let every = min(300, max(30, Prefs.parkAfterHours * 3600 / 4))
        if Prefs.parking, Prefs.liveTabs, Date().timeIntervalSince(lastSweep) >= every - 1 { sweep() }
    }

    /// When Tab Parking was turned on (set by Settings).
    static var enabledSince: Date {
        get {
            if let d = UserDefaults.standard.object(forKey: "parkingSince") as? Date { return d }
            let now = Date()
            UserDefaults.standard.set(now, forKey: "parkingSince")
            return now
        }
        set { UserDefaults.standard.set(newValue, forKey: "parkingSince") }
    }

    private func key(_ browserID: String, _ url: String) -> String { browserID + "|" + url }

    /// The tab in front of the browser you're using counts as looked at.
    private func checkFrontBrowser() {
        guard Prefs.liveTabs, let id = NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
              Browsers.info(id)?.supportsLiveTabs == true else { return }
        AppleScript.queue.async {
            guard let page = LiveTabsModel.activePage(in: id) else { return }
            DispatchQueue.main.async {
                self.lastSeen[self.key(id, page.url)] = Date()
                self.dirty = true
            }
        }
    }

    private func observe(_ tabs: [LiveTab]) {
        let now = Date()
        var present = Set<String>()
        for t in tabs {
            let k = key(t.browserID, t.url)
            present.insert(k)
            if t.active || lastSeen[k] == nil { lastSeen[k] = now; dirty = true }
        }
        // Forget tabs that were closed. A browser that quit keeps its entries: they come back
        // with the browser's restored session, still as old as they were.
        let reporting = Set(tabs.map(\.browserID))
        let before = lastSeen.count
        lastSeen = lastSeen.filter { k, _ in
            present.contains(k) || !reporting.contains(String(k.prefix { $0 != "|" }))
        }
        if lastSeen.count != before { dirty = true }
        if dirty { save() }
    }

    /// Tabs that would be parked now.
    func candidates(_ tabs: [LiveTab]) -> [LiveTab] {
        let limit = Date().addingTimeInterval(-Prefs.parkAfterHours * 3600)
        // Ages count from when parking was turned on: before that, nobody was watching closely.
        let since = Self.enabledSince
        let excluded = Prefs.parkExclude
        return tabs.filter { t in
            let host = (URL(string: t.url)?.host ?? "").lowercased()
            let skip = excluded.contains { host == $0 || host.hasSuffix("." + $0) }
            return !skip && !t.active && LiveTabsModel.isMovable(t) && !state.isPinned(t.url)
                && max(lastSeen[key(t.browserID, t.url)] ?? Date(), since) < limit
        }
    }

    /// Reads every browser's tabs afresh (a tab's index must be current when it is closed), then parks.
    private func fresh(_ then: @escaping ([LiveTab]) -> Void) {
        AppleScript.queue.async {
            let (tabs, errors) = LiveTabsModel.fetchAll()
            DispatchQueue.main.async {
                self.observe(tabs.filter { errors[$0.browserID] == nil })
                then(self.candidates(tabs))
            }
        }
    }

    private func sweep() {
        lastSweep = Date()
        fresh { list in
            guard Prefs.parking, !list.isEmpty else { return }
            if ProcessInfo.processInfo.arguments.contains("--park-dry-run") {
                Self.log.info("would park \(list.count): \(list.map(\.url).joined(separator: " "), privacy: .public)")
                return
            }
            self.park(list)
            self.notify(list.count)
        }
    }

    private func notify(_ count: Int) {
        guard Prefs.parkNotify else { return }
        let h = Prefs.parkAfterHours
        let after = h >= 24 ? "\(Int(h / 24)) day\(h >= 48 ? "s" : "")" : h >= 1 ? "\(Int(h.rounded())) hours" : "\(max(1, Int(h * 60))) min"
        Toast.show("Parked \(count) tab\(count == 1 ? "" : "s") unused for \(after)", symbol: "parkingsign.circle")
    }

    // MARK: Actions

    /// Settings › "Park Now": every tab that qualifies, right away.
    func parkNow(done: @escaping (Int) -> Void) {
        fresh { list in
            self.park(list)
            done(list.count)
        }
    }

    /// Keeps the tabs in the Parked list, then closes them.
    func park(_ list: [LiveTab]) {
        guard !list.isEmpty else { return }
        Self.log.info("parking \(list.count) tabs")
        store.update { lib in
            for t in list.reversed() {
                lib.parked.removeAll { $0.url == t.url }
                lib.parked.insert(ParkedTab(title: t.title, url: t.url, browserID: t.browserID), at: 0)
            }
        }
        for t in list { lastSeen[key(t.browserID, t.url)] = nil }
        save()
        state.tabs.closeAll(list)
    }

    /// Opens it again (in the browser it came from unless another is given) and takes it off the list.
    func reopen(_ p: ParkedTab, in browser: String? = nil) {
        guard let url = URL(string: p.url) else { return }
        let target = browser ?? (NSWorkspace.shared.urlForApplication(withBundleIdentifier: p.browserID) != nil ? p.browserID : nil)
        Browsers.open(url, bundleID: target)
        remove(p.id)
    }

    func reopenAll() {
        let all = store.library.parked
        for p in all.reversed() { reopen(p) }
    }

    func save(_ p: ParkedTab, spaceID: UUID) {
        guard let url = URL(string: p.url) else { return }
        state.addLink(url, name: p.displayTitle, spaceID: spaceID)
        remove(p.id)
    }

    func pin(_ p: ParkedTab) {
        guard let url = URL(string: p.url) else { return }
        state.pin(url, name: p.displayTitle)
        remove(p.id)
    }

    func remove(_ id: UUID) { store.update { $0.parked.removeAll { $0.id == id } } }

    func clear() { store.update { $0.parked = [] } }

    func expire() {
        let limit = Date().addingTimeInterval(-Prefs.parkKeepDays * 86400)
        guard store.library.parked.contains(where: { $0.parkedAt < limit }) else { return }
        store.update { $0.parked.removeAll { $0.parkedAt < limit } }
    }

    // MARK: Persistence (so a restart doesn't make every tab look new)

    private func load() {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        if let data = try? Data(contentsOf: fileURL), let m = try? d.decode([String: Date].self, from: data) { lastSeen = m }
    }

    private func save() {
        dirty = false
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        if let data = try? e.encode(lastSeen) { try? data.write(to: fileURL, options: .atomic) }
    }
}
