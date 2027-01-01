import AppKit
import SwiftUI

/// Borderless, non-activating panel: it takes keyboard focus without pulling the user's browser out of focus.
final class FloatingPanel: NSPanel {
    var onEscape: (() -> Void)?
    /// Keys nothing in the panel used (not called while typing in a field). True = handled.
    var onKey: ((NSEvent) -> Bool)?

    init() {
        super.init(contentRect: .zero, styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
                   backing: .buffered, defer: false)
        isFloatingPanel = true
        level = .floating
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        isMovable = false
        isReleasedWhenClosed = false
        becomesKeyOnlyIfNeeded = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .transient]
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func cancelOperation(_ sender: Any?) { onEscape?() }

    private var isTyping: Bool { firstResponder is NSText }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if !isTyping, onKey?(event) == true { return true }
        return super.performKeyEquivalent(with: event)
    }
    override func keyDown(with event: NSEvent) {
        if !isTyping, onKey?(event) == true { return }
        super.keyDown(with: event)
    }
}

final class SidebarController: NSObject {
    let state: AppState
    let panel = FloatingPanel()
    private(set) var isVisible = false
    private(set) var shownViaMouse = false
    /// Glued to a browser window (attach mode).
    private(set) var isAttached = false {
        didSet {
            if state.sidebarAttached != isAttached { state.sidebarAttached = isAttached }
            applyAppearance()
        }
    }
    /// Attach mode: the user put the sidebar away with ⌘⇧Space.
    var collapsed = UserDefaults.standard.bool(forKey: "collapsed") {
        didSet { UserDefaults.standard.set(collapsed, forKey: "collapsed") }
    }
    private var resizeAnchor: CGFloat?

    private var dwellStart: Date?
    private var leaveStart: Date?
    private var pollTimer: Timer?
    private var refreshTimer: Timer?
    private var clickMonitor: Any?

    init(state: AppState) {
        self.state = state
        super.init()
        let root = SidebarView()
            .environmentObject(state)
            .environmentObject(state.store)
            .environmentObject(state.tabs)
            .environmentObject(state.pinStatus)
            .environmentObject(state.obsidian)
            .environmentObject(state.clips)
            .environmentObject(state.clipHistory)
            .environmentObject(state.notion)
            .environmentObject(state.updates)
        let host = NSHostingView(rootView: root)
        host.sizingOptions = []
        panel.contentView = host
        panel.onEscape = { [weak self] in self?.escape() }
        panel.onKey = { [weak self] e in
            guard let self else { return false }
            let flags = e.modifierFlags.intersection([.command, .shift, .option, .control])
            if flags == .command, e.charactersIgnoringModifiers == "z" { self.state.undoLast(); return true }
            if flags.subtracting(.command).isEmpty, e.keyCode == 51 || e.keyCode == 117, !self.state.selection.isEmpty {  // ⌫ ⌦
                self.state.delete(self.state.selection); return true
            }
            return false
        }

        // Poll the pointer for the screen-edge trigger (global mouse monitors miss a pointer resting at the edge).
        let t = Timer(timeInterval: 1.0 / 20, repeats: true) { [weak self] _ in self?.poll() }
        RunLoop.main.add(t, forMode: .default)
        pollTimer = t

        // Clicks in other apps close the sidebar.
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            guard let self, self.isVisible, !self.isAttached, Prefs.hideOnOutsideClick else { return }
            let pt = NSEvent.mouseLocation
            if !self.panel.frame.contains(pt) && !(self.state.preview.frame?.contains(pt) ?? false) { self.hide() }
        }

        NotificationCenter.default.addObserver(self, selector: #selector(relayout),
                                               name: UserDefaults.didChangeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(relayout),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    private var screen: NSScreen? { panel.screen ?? NSScreen.main }

    private func screenUnderPointer() -> NSScreen? {
        let p = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(p, $0.frame, false) } ?? NSScreen.main
    }

    func targetFrame(on screen: NSScreen) -> NSRect {
        let vf = screen.visibleFrame
        let w = CGFloat(min(max(Prefs.width, 220), 560))
        let m: CGFloat = 6
        let x = Prefs.side == .left ? vf.minX + m : vf.maxX - w - m
        return NSRect(x: x, y: vf.minY + m, width: w, height: vf.height - 2 * m)
    }

    @objc private func relayout() {
        if isAttached { state.attach.tick(); return }
        guard isVisible, let s = screen else { return }
        let f = targetFrame(on: s)
        if f != panel.frame { panel.setFrame(f, display: true) }
    }

    /// Attached to a coloured browser toolbar: light or dark controls to match it.
    func applyAppearance() {
        var a: NSAppearance?
        if isAttached, Prefs.matchBrowserColor, let c = state.toolbarColor {
            a = NSAppearance(named: ToolbarColor.isDark(c) ? .darkAqua : .aqua)
        }
        if panel.appearance?.name != a?.name { panel.appearance = a }
    }

    func toggle() {
        if Prefs.attachMode && state.attach.hasTarget {
            collapsed.toggle()
            state.attach.collapseChanged()
            return
        }
        isVisible && !isBehind ? hide() : show(viaMouse: false)
    }

    /// Beside a browser that is behind another app: the shortcut and the screen edge still bring up the floating sidebar.
    private var isBehind: Bool { isAttached && !state.attach.hasTarget }

    func escape() {
        if !state.selection.isEmpty { state.clearSelection(); return }
        if isAttached { return }
        hide()
    }

    func show(viaMouse: Bool, on screen: NSScreen? = nil) {
        if Prefs.attachMode && state.attach.hasTarget && !viaMouse {
            if collapsed { collapsed = false; state.attach.collapseChanged() }
            panel.makeKey()
            return
        }
        guard let scr = screen ?? screenUnderPointer() else { return }
        isAttached = false
        state.sidebarJoined = false
        state.sidebarUnder = 0
        panel.hasShadow = true
        setDepth(.floating)
        present(targetFrame(on: scr), viaMouse: viaMouse)
    }

    /// Attach mode: place the sidebar next to the browser window (no animation once attached).
    /// `body` is the sidebar itself; the panel also reaches past the browser's edge, see PanelShape.
    func attach(to body: NSRect, joined: Bool, depth: Depth = .floating) {
        var under: CGFloat = 0
        if case .below = depth { under = Self.underReach }
        if state.sidebarJoined != joined { state.sidebarJoined = joined }
        if state.sidebarUnder != under { state.sidebarUnder = under }
        // A shadow would draw a line along the page.
        let shadow = !joined && under == 0
        if panel.hasShadow != shadow { panel.hasShadow = shadow }
        var frame = body
        let reach = joined ? state.windowRadius : under
        frame.size.width += reach
        if Prefs.side == .right { frame.origin.x -= reach }
        // Under the browser before growing, over it only after shrinking: the extra part never covers the page.
        if under > 0 { setDepth(depth) }
        if isVisible && isAttached {
            if panel.frame != frame { panel.setFrame(frame, display: true) }
        } else {
            isAttached = true
            present(frame, viaMouse: false, takeFocus: false)
        }
        setDepth(depth)
    }

    /// Where the attached sidebar sits among the windows.
    enum Depth: Equatable {
        case floating
        /// Right above this window of a browser that is behind other apps.
        case above(CGWindowID)
        /// Under this window, while it moves: the two apps' windows never move in the same instant, and this
        /// way the sidebar shows in between, not the desktop.
        case below(CGWindowID)
    }
    private var depth = Depth.floating
    static let underReach: CGFloat = 240

    /// The sidebar without the part that reaches past the browser's edge.
    var bodyFrame: NSRect {
        var f = panel.frame
        guard isAttached else { return f }
        let reach = state.sidebarJoined ? state.windowRadius : state.sidebarUnder
        f.size.width -= reach
        if Prefs.side == .right { f.origin.x += reach }
        return f
    }

    private func setDepth(_ new: Depth) {
        let changed = new != depth
        depth = new
        switch new {
        case .floating:
            guard changed else { return }
            panel.level = .floating
            panel.orderFrontRegardless()
        case .above(let window):
            if changed { panel.level = .normal }
            panel.order(.above, relativeTo: Int(window))
        case .below(let window):
            guard changed else { return }
            panel.level = .normal
            panel.order(.below, relativeTo: Int(window))
        }
    }

    func detach() {
        guard isAttached else { return }
        hide()
    }

    private func present(_ final: NSRect, viaMouse: Bool, takeFocus: Bool = true) {
        shownViaMouse = viaMouse
        leaveStart = nil
        state.store.reloadFromDisk()
        if Prefs.liveTabs { state.tabs.refresh() }
        startRefreshTimer()

        if isVisible {
            panel.setFrame(final, display: true)
            if !viaMouse && takeFocus { panel.makeKey() }
            return
        }
        isVisible = true
        var start = final
        start.origin.x += Prefs.side == .left ? -24 : 24
        panel.setFrame(start, display: false)
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        if !viaMouse && takeFocus { panel.makeKey() }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.16
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().setFrame(final, display: true)
            panel.animator().alphaValue = 1
        }
    }

    func hide() {
        state.preview.hide()
        guard isVisible else { return }
        isVisible = false
        isAttached = false
        refreshTimer?.invalidate()
        var end = panel.frame
        end.origin.x += Prefs.side == .left ? -24 : 24
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.12
            panel.animator().setFrame(end, display: true)
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            guard let self, !self.isVisible else { return }
            self.panel.orderOut(nil)
        })
    }

    private func startRefreshTimer() {
        refreshTimer?.invalidate()
        guard Prefs.liveTabs else { return }
        let t = Timer(timeInterval: 3, repeats: true) { [weak self] _ in
            guard let self, !self.isBehind else { return }
            self.state.tabs.refresh()
        }
        RunLoop.main.add(t, forMode: .common)
        refreshTimer = t
    }

    private func poll() {
        let p = NSEvent.mouseLocation
        let now = Date()
        if !isVisible || isBehind {
            guard Prefs.edgeTrigger, let scr = NSScreen.screens.first(where: { NSMouseInRect(p, $0.frame, false) }) else {
                dwellStart = nil; return
            }
            let atEdge = Prefs.side == .left ? p.x <= scr.frame.minX + 1 : p.x >= scr.frame.maxX - 2
            // Ignore the menu bar strip so the Apple menu corner keeps working.
            guard atEdge, p.y < scr.visibleFrame.maxY else { dwellStart = nil; return }
            if let s = dwellStart {
                if now.timeIntervalSince(s) >= Prefs.edgeDelay { dwellStart = nil; show(viaMouse: true, on: scr) }
            } else if Prefs.edgeDelay <= 0 {
                show(viaMouse: true, on: scr)
            } else {
                dwellStart = now
            }
        } else if shownViaMouse && Prefs.autoHide {
            let zone = panel.frame.insetBy(dx: -40, dy: -40)
            if zone.contains(p) || NSEvent.pressedMouseButtons != 0 {
                leaveStart = nil
            } else if let s = leaveStart {
                if now.timeIntervalSince(s) > 0.3 { leaveStart = nil; hide() }
            } else {
                leaveStart = now
            }
        }
    }

    /// Called by the resize handle while dragging.
    func resize(toPointerX x: CGFloat) {
        let f = panel.frame
        if resizeAnchor == nil { resizeAnchor = Prefs.side == .left ? f.minX : f.maxX }
        let a = resizeAnchor!
        let w = min(max(Prefs.side == .left ? x - a : a - x, 220), 560).rounded()
        if isAttached { state.attach.followResize(anchor: a, width: w) }
        UserDefaults.standard.set(Double(w), forKey: "width")
    }

    func endResize() { resizeAnchor = nil }
}

/// Transient confirmation bubble near the top of the screen.
enum Toast {
    private static var panel: FloatingPanel?
    private static var hideWork: DispatchWorkItem?

    static func show(_ text: String, symbol: String = "checkmark.circle.fill") {
        let p = panel ?? FloatingPanel()
        panel = p
        p.ignoresMouseEvents = true
        let host = NSHostingView(rootView: ToastView(text: text, symbol: symbol))
        p.contentView = host
        let size = host.fittingSize
        let scr = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
        guard let scr else { return }
        p.setFrame(NSRect(x: scr.frame.midX - size.width / 2, y: scr.visibleFrame.maxY - size.height - 20,
                          width: size.width, height: size.height), display: true)
        p.alphaValue = 1
        p.orderFrontRegardless()
        hideWork?.cancel()
        let w = DispatchWorkItem {
            NSAnimationContext.runAnimationGroup({ $0.duration = 0.3; p.animator().alphaValue = 0 },
                                                 completionHandler: { p.orderOut(nil) })
        }
        hideWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6, execute: w)
    }
}

struct ToastView: View {
    let text: String
    let symbol: String
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
            Text(text).lineLimit(1)
        }
        .font(.system(size: 13, weight: .medium))
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(VisualEffect(material: .hudWindow, radius: 18))
        .padding(4)
    }
}
