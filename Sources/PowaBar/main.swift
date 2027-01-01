import AppKit

LegacyMigration.run()

if CommandLine.arguments.contains("--mcp") {
    MCPServer.run()
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let state = AppState.shared
        state.start()
        Shortcuts.registerAll(state)
        setUpStatusItem()
        // Handy during development: open a panel right away.
        if CommandLine.arguments.contains("--show-sidebar") { state.sidebar.show(viaMouse: false) }
        // Dev: ⌘⌃N without the keyboard.
        if CommandLine.arguments.contains("--note-page") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { state.noteOnFrontmostPage() }
        }
        // Dev: preview the first pinned page (the pointer can't be scripted).
        if CommandLine.arguments.contains("--peek"), let first = state.store.library.pinned.first {
            state.sidebar.show(viaMouse: false)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { state.preview.peek(first) }
        }
        // Menu-bar-only apps are easy to lose: say hello on a normal launch.
        if !CommandLine.arguments.contains("--show-command") {
            if Prefs.attachMode {
                if !state.attach.hasTarget { Toast.show("PowaBar will appear next to your browser", symbol: "sidebar.left") }
            } else {
                state.sidebar.show(viaMouse: false)
                Toast.show("PowaBar is running — ⌘⇧Space or the screen edge", symbol: "sidebar.left")
            }
        }
        if CommandLine.arguments.contains("--show-command") { state.command.show() }
    }

    /// Opening the app again (Finder, Spotlight, `open`) shows the sidebar.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        AppState.shared.sidebar.show(viaMouse: false)
        return false
    }

    private func setUpStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let icon = Bundle.main.image(forResource: "MenuBarIcon")
            ?? NSImage(systemSymbolName: "sidebar.left", accessibilityDescription: "PowaBar")
        icon?.isTemplate = true   // follows light/dark menu bar automatically
        icon?.accessibilityDescription = "PowaBar"
        item.button?.image = icon
        let menu = NSMenu()
        menu.addItem(withTitle: "Show / Hide Sidebar   ⌘⇧Space", action: #selector(toggleSidebar), keyEquivalent: "")
        menu.addItem(withTitle: "Command Panel   ⌘⌃K", action: #selector(showCommand), keyEquivalent: "")
        menu.addItem(withTitle: "Keep Clipboard as Clip   ⌘⌃C", action: #selector(keepClip), keyEquivalent: "")
        menu.addItem(withTitle: "Save Current Page   ⌘⌃S", action: #selector(savePage), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit PowaBar", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        for i in menu.items where i.action != #selector(NSApplication.terminate(_:)) { i.target = self }
        item.menu = menu
        statusItem = item
    }

    @objc private func toggleSidebar() { AppState.shared.sidebar.toggle() }
    @objc private func showCommand() { AppState.shared.command.show() }
    @objc private func savePage() { AppState.shared.saveFrontmostPage() }
    @objc private func keepClip() { AppState.shared.clipFromClipboard() }
    @objc private func openSettings() { AppState.shared.openSettings() }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
