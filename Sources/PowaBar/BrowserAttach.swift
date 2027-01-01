import AppKit
import ApplicationServices
import ServiceManagement
import os.log

/// Attach mode: while a browser is frontmost, the sidebar sits glued to the side of its window
/// (like Arc), follows it when it moves or resizes, and stays beside it, behind the other windows,
/// when another app comes forward (or goes away, if the user prefers).
///
/// With Accessibility access the browser window is also nudged over so the sidebar never covers
/// the page; without it the sidebar follows the window read-only (via the window server).
final class BrowserAttach {
    unowned let state: AppState
    /// Flush with the window, like Arc: the sidebar reads as part of the browser.
    static let gap: CGFloat = 0

    private var target: NSRunningApplication?
    private var timer: Timer?
    private var lastWin: Win?
    private var lastColorSample = Date.distantPast
    private var sampling = false

    /// The browser is the app in front (or one of our own windows over it is).
    private var inFront = false
    private var behindTicks = 0
    /// Following the window frame by frame: while the mouse button is down in the browser, or it moves by itself.
    private var followLink: CADisplayLink?
    private var followed: CGWindowID = 0
    private var lastMove = Date.distantPast
    private var moving = false
    /// The browser frame the sidebar was last put beside.
    private var placedBeside: NSRect?
    private var mouseMonitor: Any?

    /// A browser to sit beside is in front.
    var hasTarget: Bool { target != nil && inFront }

    init(state: AppState) { self.state = state }

    struct Win {
        let frame: NSRect          // Cocoa coordinates (origin bottom-left of the primary screen)
        let ax: AXUIElement?
        let fullScreen: Bool
    }

    // MARK: Lifecycle

    func start() {
        let nc = NSWorkspace.shared.notificationCenter
        nc.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            self?.frontmostChanged(n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)
        }
        nc.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            if let self, app?.processIdentifier == self.target?.processIdentifier { self.stop() }
        }
        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            if !Prefs.attachMode && self.target != nil { self.stop() }
            if Prefs.attachMode && self.target == nil { self.frontmostChanged(NSWorkspace.shared.frontmostApplication) }
        }
        nc.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.behindTicks = 0
            self?.tick()
        }
        mouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] _ in self?.startFollowing() }
        if Prefs.attachMode { firstRunSetup() }
        frontmostChanged(NSWorkspace.shared.frontmostApplication)
    }

    /// Once: ask for Accessibility and start with the Mac, so the sidebar is there whenever the browser is.
    private func firstRunSetup() {
        let d = UserDefaults.standard
        if !d.bool(forKey: "didAskAccessibility") {
            d.set(true, forKey: "didAskAccessibility")
            Self.requestAccessibility()
        }
        if !d.bool(forKey: "didAskScreenRecording") {
            d.set(true, forKey: "didAskScreenRecording")
            Task { @MainActor in ToolbarColor.requestAccess() }
        }
        if !d.bool(forKey: "didRegisterLoginItem") {
            d.set(true, forKey: "didRegisterLoginItem")
            try? SMAppService.mainApp.register()
        }
    }

    static var isTrusted: Bool { AXIsProcessTrusted() }

    /// Diagnostics: `log stream --predicate 'subsystem == "io.github.massan71.powabar"'`
    static func log(_ msg: String) { os_log("%{public}@", log: osLog, type: .default, msg) }
    private static let osLog = OSLog(subsystem: "io.github.massan71.powabar", category: "attach")

    static func requestAccessibility() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    static func openAccessibilitySettings() {
        if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(u)
        }
    }

    private func isCandidate(_ app: NSRunningApplication) -> Bool {
        guard let id = app.bundleIdentifier, Browsers.info(id) != nil else { return false }
        let only = Prefs.attachBrowser
        return only.isEmpty || only == id
    }

    func frontmostChanged(_ app: NSRunningApplication?) {
        guard Prefs.attachMode else { return }
        // Our own alerts and settings window: keep whatever is showing.
        if app?.processIdentifier == ProcessInfo.processInfo.processIdentifier { return }
        guard let app, isCandidate(app) else {
            if target != nil { Self.log("\(app?.bundleIdentifier ?? "nil") is frontmost") }
            if Prefs.attachSticky, target != nil {
                inFront = false
                behindTicks = 0
                tick()
            } else { stop() }
            return
        }
        Self.log("target \(app.bundleIdentifier ?? "?") ax=\(Self.isTrusted)")
        let changed = target?.processIdentifier != app.processIdentifier
        target = app
        inFront = true
        state.attachedBrowserID = app.bundleIdentifier
        if timer == nil {
            let t = Timer(timeInterval: 1.0 / 20, repeats: true) { [weak self] _ in self?.tick() }
            RunLoop.main.add(t, forMode: .common)
            timer = t
        }
        if changed { lastWin = nil }
        tick()
        if Prefs.liveTabs { state.tabs.refresh() }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        stopFollowing()
        target = nil
        inFront = false
        lastWin = nil
        state.attachedBrowserID = nil
        state.sidebar.detach()
    }

    // MARK: Layout

    private var width: CGFloat { CGFloat(min(max(Prefs.width, 220), 560)) }

    /// Called when the user collapses or expands the attached sidebar (⌘⇧Space).
    func collapseChanged() {
        guard let win = lastWin ?? target.flatMap(frontWindow) else { return }
        if state.sidebar.collapsed {
            state.sidebar.detach()
            // Give the room back to the browser window if we took it.
            guard let ax = win.ax, let screen = screen(for: win.frame) else { return }
            let vf = screen.visibleFrame
            let room = width + Self.gap
            var f = win.frame
            if Prefs.side == .left, abs(f.minX - (vf.minX + room)) < 3 {
                f.origin.x = vf.minX; f.size.width += room
            } else if Prefs.side == .right, abs(f.maxX - (vf.maxX - room)) < 3 {
                f.size.width += room
            } else { return }
            Self.setFrame(ax, f)
        } else {
            tick()
        }
    }

    /// While the user drags the sidebar's inner edge, the browser window's edge moves with it.
    func followResize(anchor: CGFloat, width w: CGFloat) {
        guard let win = lastWin, let ax = win.ax else { return }
        var f = win.frame
        if Prefs.side == .left {
            let minX = anchor + w + Self.gap
            f.size.width = max(f.maxX - minX, 480); f.origin.x = minX
        } else {
            let maxX = anchor - w - Self.gap
            f.size.width = max(maxX - f.minX, 480)
        }
        Self.setFrame(ax, f)
    }

    func tick() {
        guard Prefs.attachMode, let app = target, followLink == nil else { return }
        if !inFront {
            guard Prefs.attachSticky else { stop(); return }
            // Brought up by hand over another app: leave it there until it is put away.
            if state.sidebar.isVisible && !state.sidebar.isAttached { return }
            // Nobody is moving a window behind others: look a few times a second only.
            behindTicks += 1
            guard behindTicks % 4 == 1 else { return }
        }
        guard let win = frontWindow(app) else {
            if lastWin != nil || state.sidebar.isAttached { Self.log("no window for \(app.bundleIdentifier ?? "?")") }
            lastWin = nil; state.sidebar.detach(); return
        }
        if lastWin == nil { Self.log("window \(win.frame) ax=\(win.ax != nil) collapsed=\(state.sidebar.collapsed)") }
        let movedByItself = inFront && state.sidebar.isAttached && lastWin != nil
            && win.frame != lastWin?.frame && win.frame != placedBeside
        lastWin = win
        guard let screen = screen(for: win.frame) else { return }
        // Tiling, shortcuts, window managers: no press in the browser, but it moves all the same.
        if movedByItself, !win.fullScreen, startFollowing(pressed: false) { return }
        if win.fullScreen || win.frame.equalTo(screen.frame) { state.sidebar.detach(); return }
        if state.sidebar.collapsed { return }

        let w = width, gap = Self.gap
        let vf = screen.visibleFrame
        // Behind other apps: gone with its window when that is hidden or on another desktop.
        let id = inFront ? nil : Self.windowID(app, win.frame)
        if !inFront && id == nil { state.sidebar.detach(); return }
        var frame = win.frame

        // Make room so the sidebar does not cover the page (only when the user is not dragging).
        if inFront, Prefs.attachMakeRoom, let ax = win.ax, NSEvent.pressedMouseButtons == 0 {
            var wanted = frame
            // Overlapping, or a few points short of the screen edge: snap so the sidebar meets the edge exactly.
            let snap: CGFloat = 24
            if Prefs.side == .left, abs(frame.minX - (vf.minX + w + gap)) > 0.5, frame.minX < vf.minX + w + gap + snap {
                wanted.origin.x = vf.minX + w + gap
                wanted.size.width = max(frame.maxX - wanted.minX, 480)
            } else if Prefs.side == .right, abs(frame.maxX - (vf.maxX - w - gap)) > 0.5, frame.maxX > vf.maxX - w - gap - snap {
                wanted.size.width = max(vf.maxX - w - gap - frame.minX, 480)
                wanted.origin.x = min(frame.minX, vf.maxX - w - gap - wanted.width)
            }
            if wanted != frame, Self.setFrame(ax, wanted) { frame = wanted }
        }

        place(beside: frame, on: screen, above: id)
        if inFront { sampleToolbarColor(app: app, frame: frame) }
    }

    private func place(beside frame: NSRect, on screen: NSScreen, above id: CGWindowID? = nil) {
        let w = width, gap = Self.gap
        var joined = true
        var side: NSRect
        if Prefs.side == .left {
            side = NSRect(x: frame.minX - w - gap, y: frame.minY, width: w, height: frame.height)
            if side.minX < screen.frame.minX - 2 { side.origin.x = frame.minX; joined = false }      // no room: overlay
        } else {
            side = NSRect(x: frame.maxX + gap, y: frame.minY, width: w, height: frame.height)
            if side.maxX > screen.frame.maxX + 2 { side.origin.x = frame.maxX - w; joined = false }  // no room: overlay
        }
        placedBeside = frame
        state.sidebar.attach(to: side.integral, joined: joined, depth: id.map { .above($0) } ?? .floating)
    }

    // MARK: Following

    /// A press in the browser may start moving or resizing its window: stay on it frame by frame until release.
    @discardableResult
    private func startFollowing(pressed: Bool = true) -> Bool {
        guard followLink == nil, inFront, let app = target, let win = lastWin, state.sidebar.isAttached,
              !pressed || win.frame.insetBy(dx: -8, dy: -8).contains(NSEvent.mouseLocation),
              let id = Self.windowID(app, win.frame), let view = state.sidebar.panel.contentView else { return false }
        followed = id
        moving = false
        lastMove = pressed ? .distantPast : Date()
        if !pressed { placeUnder(win.frame) }
        let link = view.displayLink(target: self, selector: #selector(follow))
        link.add(to: .main, forMode: .common)
        followLink = link
        return true
    }

    private func stopFollowing() {
        followLink?.invalidate()
        followLink = nil
        moving = false
    }

    @objc private func follow(_ link: CADisplayLink) {
        // Until release, and until the window has come to rest (it may still be animating).
        let busy = NSEvent.pressedMouseButtons & 1 != 0 || Date().timeIntervalSince(lastMove) < 0.25
        guard busy, target != nil, state.sidebar.isAttached, let frame = Self.bounds(of: followed) else {
            stopFollowing()
            tick()
            return
        }
        guard frame != lastWin?.frame else { return }
        lastWin = Win(frame: frame, ax: lastWin?.ax, fullScreen: false)
        lastMove = Date()
        placeUnder(frame)
    }

    /// Beside the window and on underneath it, whatever the room: nothing opens up between the two while it moves.
    private func placeUnder(_ frame: NSRect) {
        if !moving { moving = true; Self.log("following window \(followed)") }
        placedBeside = frame
        let x = Prefs.side == .left ? frame.minX - width : frame.maxX
        state.sidebar.attach(to: NSRect(x: x, y: frame.minY, width: width, height: frame.height).integral,
                             joined: false, depth: .below(followed))
    }

    private static func bounds(of id: CGWindowID) -> NSRect? {
        var ptr: UnsafeRawPointer? = UnsafeRawPointer(bitPattern: UInt(id))
        guard let ids = CFArrayCreate(nil, &ptr, 1, nil),
              let info = (CGWindowListCreateDescriptionFromArray(ids) as? [[String: Any]])?.first,
              let b = info[kCGWindowBounds as String] as? [String: Any],
              let r = CGRect(dictionaryRepresentation: b as CFDictionary) else { return nil }
        return flip(r)
    }

    /// The window server's id of an app's window on the current desktop.
    private static func windowID(_ app: NSRunningApplication, _ frame: NSRect) -> CGWindowID? {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        for info in list where (info[kCGWindowOwnerPID as String] as? pid_t) == app.processIdentifier
            && (info[kCGWindowLayer as String] as? Int) == 0 {
            guard let b = info[kCGWindowBounds as String] as? [String: Any],
                  let r = CGRect(dictionaryRepresentation: b as CFDictionary) else { continue }
            let f = flip(r)
            if abs(f.minX - frame.minX) < 2, abs(f.minY - frame.minY) < 2, abs(f.width - frame.width) < 2, abs(f.height - frame.height) < 2 {
                return info[kCGWindowNumber as String] as? CGWindowID
            }
        }
        return nil
    }

    /// About once a second (and right away for a new window) pick up the browser's toolbar colour.
    private func sampleToolbarColor(app: NSRunningApplication, frame: NSRect) {
        guard Prefs.matchBrowserColor, !sampling else { return }
        let fresh = state.toolbarColorSource != app.processIdentifier
        guard fresh || Date().timeIntervalSince(lastColorSample) > 1 else { return }
        lastColorSample = Date()
        sampling = true
        let pid = app.processIdentifier
        let cg = CGRect(x: frame.minX, y: Self.primaryHeight - frame.maxY, width: frame.width, height: frame.height)
        Task { @MainActor [weak self] in
            let look = await ToolbarColor.sample(pid: pid, cgFrame: cg, leftCorner: Prefs.side == .left)
            guard let self else { return }
            self.sampling = false
            guard let look, self.target?.processIdentifier == pid else { return }
            if let r = look.radius, r != self.state.windowRadius {
                Self.log("window corner radius \(r)")
                self.state.windowRadius = r
                self.tick()
            }
            if let color = look.color { self.state.setToolbarColor(color, from: pid) }
        }
    }

    private func screen(for frame: NSRect) -> NSScreen? {
        let c = NSPoint(x: frame.midX, y: frame.midY)
        return NSScreen.screens.first { NSMouseInRect(c, $0.frame, false) }
            ?? NSScreen.screens.max { $0.frame.intersection(frame).width * $0.frame.intersection(frame).height
                < $1.frame.intersection(frame).width * $1.frame.intersection(frame).height }
    }

    // MARK: Window discovery

    private static var primaryHeight: CGFloat { NSScreen.screens.first?.frame.height ?? 0 }

    /// Converts between the top-left origin used by AX / CGWindow and Cocoa's bottom-left origin.
    private static func flip(_ r: CGRect) -> NSRect {
        NSRect(x: r.minX, y: primaryHeight - r.minY - r.height, width: r.width, height: r.height)
    }

    func frontWindow(_ app: NSRunningApplication) -> Win? {
        if Self.isTrusted, let w = axFrontWindow(app) { return w }
        return cgFrontWindow(app)
    }

    private func axFrontWindow(_ app: NSRunningApplication) -> Win? {
        let axApp = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(axApp, 0.15)
        guard let win = Self.element(axApp, kAXFocusedWindowAttribute) ?? Self.element(axApp, kAXMainWindowAttribute) else {
            return nil
        }
        // Popups, extension bubbles, palettes: keep following the last real window.
        if let sub = Self.string(win, kAXSubroleAttribute), sub != (kAXStandardWindowSubrole as String) {
            return lastWin
        }
        if Self.bool(win, kAXMinimizedAttribute) == true { return nil }
        guard let p = Self.point(win, kAXPositionAttribute), let s = Self.size(win, kAXSizeAttribute) else { return nil }
        let frame = Self.flip(CGRect(origin: p, size: s))
        return Win(frame: frame, ax: win, fullScreen: Self.bool(win, "AXFullScreen") == true)
    }

    private func cgFrontWindow(_ app: NSRunningApplication) -> Win? {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return nil }
        for info in list {
            guard (info[kCGWindowOwnerPID as String] as? pid_t) == app.processIdentifier,
                  (info[kCGWindowLayer as String] as? Int) == 0,
                  let b = info[kCGWindowBounds as String] as? [String: Any],
                  let r = CGRect(dictionaryRepresentation: b as CFDictionary),
                  r.width > 300, r.height > 200 else { continue }
            return Win(frame: Self.flip(r), ax: nil, fullScreen: false)
        }
        return nil
    }

    @discardableResult
    static func setFrame(_ win: AXUIElement, _ frame: NSRect) -> Bool {
        var origin = CGPoint(x: frame.minX, y: primaryHeight - frame.maxY)
        var size = CGSize(width: frame.width, height: frame.height)
        guard let pv = AXValueCreate(.cgPoint, &origin), let sv = AXValueCreate(.cgSize, &size) else { return false }
        // Size, then position, then size again: avoids the window being clamped by the screen edge mid-move.
        AXUIElementSetAttributeValue(win, kAXSizeAttribute as CFString, sv)
        let ok = AXUIElementSetAttributeValue(win, kAXPositionAttribute as CFString, pv) == .success
        AXUIElementSetAttributeValue(win, kAXSizeAttribute as CFString, sv)
        return ok
    }

    // MARK: AX helpers

    private static func value(_ el: AXUIElement, _ attr: String) -> CFTypeRef? {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, attr as CFString, &v) == .success else { return nil }
        return v
    }

    private static func element(_ el: AXUIElement, _ attr: String) -> AXUIElement? {
        guard let v = value(el, attr), CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
        return (v as! AXUIElement)
    }

    private static func string(_ el: AXUIElement, _ attr: String) -> String? { value(el, attr) as? String }

    private static func bool(_ el: AXUIElement, _ attr: String) -> Bool? { (value(el, attr) as? NSNumber)?.boolValue }

    private static func point(_ el: AXUIElement, _ attr: String) -> CGPoint? {
        guard let v = value(el, attr), CFGetTypeID(v) == AXValueGetTypeID() else { return nil }
        var p = CGPoint.zero
        return AXValueGetValue(v as! AXValue, .cgPoint, &p) ? p : nil
    }

    private static func size(_ el: AXUIElement, _ attr: String) -> CGSize? {
        guard let v = value(el, attr), CFGetTypeID(v) == AXValueGetTypeID() else { return nil }
        var s = CGSize.zero
        return AXValueGetValue(v as! AXValue, .cgSize, &s) ? s : nil
    }
}
