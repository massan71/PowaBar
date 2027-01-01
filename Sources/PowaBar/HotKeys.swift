import Carbon
import AppKit

/// System-wide shortcuts via Carbon's RegisterEventHotKey (needs no Accessibility permission).
final class HotKeyCenter {
    static let shared = HotKeyCenter()

    private var handlers: [UInt32: () -> Void] = [:]
    private var refs: [UInt32: EventHotKeyRef] = [:]
    private var nextID: UInt32 = 1
    private var installed = false

    @discardableResult
    func register(keyCode: Int, modifiers: Int, _ handler: @escaping () -> Void) -> Bool {
        installIfNeeded()
        let id = nextID
        nextID += 1
        var ref: EventHotKeyRef?
        let hkID = EventHotKeyID(signature: OSType(0x4F53_4244), id: id) // 'OSBD'
        let status = RegisterEventHotKey(UInt32(keyCode), UInt32(modifiers), hkID, GetApplicationEventTarget(), 0, &ref)
        guard status == noErr, let ref else { return false }
        refs[id] = ref
        handlers[id] = handler
        return true
    }

    private func installIfNeeded() {
        guard !installed else { return }
        installed = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var hk = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &hk)
            let id = hk.id
            DispatchQueue.main.async { HotKeyCenter.shared.handlers[id]?() }
            return noErr
        }, 1, &spec, nil, nil)
    }
}

enum Shortcuts {
    static let all: [(keys: String, action: String)] = [
        ("⌘⇧Space", "Show / hide the sidebar"),
        ("⌘⌃K", "Command panel (search links, tabs, commands; ⌃↩ asks Claude)"),
        ("⌘⌃S", "Save the current browser page to the current space"),
        ("⌘⌃P", "Pin the current browser page"),
        ("⌘⌃N", "Note in Obsidian on the current page (with the selected text)"),
        ("⌘⌃C", "Keep the text on the clipboard as a clip"),
        ("⌘⌃M", "Save the current page to Notion (with the selected text)"),
        ("⌘⌃L", "Move the sidebar to the other side"),
        ("⌘⌃→ / ⌘⌃←", "Next / previous space"),
    ]

    static func registerAll(_ state: AppState) {
        let hk = HotKeyCenter.shared
        hk.register(keyCode: kVK_Space, modifiers: cmdKey | shiftKey) { state.sidebar.toggle() }
        hk.register(keyCode: kVK_ANSI_K, modifiers: cmdKey | controlKey) { state.command.toggle() }
        hk.register(keyCode: kVK_ANSI_S, modifiers: cmdKey | controlKey) { state.saveFrontmostPage() }
        hk.register(keyCode: kVK_ANSI_P, modifiers: cmdKey | controlKey) { state.pinFrontmostPage() }
        hk.register(keyCode: kVK_ANSI_N, modifiers: cmdKey | controlKey) { state.noteOnFrontmostPage() }
        hk.register(keyCode: kVK_ANSI_C, modifiers: cmdKey | controlKey) { state.clipFromClipboard() }
        hk.register(keyCode: kVK_ANSI_M, modifiers: cmdKey | controlKey) { state.saveFrontmostToNotion() }
        hk.register(keyCode: kVK_ANSI_L, modifiers: cmdKey | controlKey) { state.toggleSide() }
        hk.register(keyCode: kVK_RightArrow, modifiers: cmdKey | controlKey) { state.cycleSpace(1) }
        hk.register(keyCode: kVK_LeftArrow, modifiers: cmdKey | controlKey) { state.cycleSpace(-1) }
    }
}
