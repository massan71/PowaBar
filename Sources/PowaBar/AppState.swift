import AppKit
import SwiftUI
import Combine

/// Central place for actions shared by the sidebar, the command panel and the menu bar.
final class AppState: ObservableObject {
    static let shared = AppState()

    let store = Store.shared
    let tabs = LiveTabsModel()
    lazy var sidebar = SidebarController(state: self)
    lazy var command = CommandPanelController(state: self)
    lazy var attach = BrowserAttach(state: self)
    lazy var backup = BackupManager(store: store, clips: clips)
    lazy var pinStatus = PinStatus(store: store)
    lazy var context = ContextSpaces(store: store)
    lazy var parking = TabParking(state: self)
    lazy var preview = PinPreview(state: self)
    let obsidian = Obsidian()
    let undo = UndoHistory()
    let clips = ClipStore(watch: true)
    let clipHistory = ClipHistory()
    let notion: Notion
    let updates = UpdateCheck()
    /// Items picked with ⌘-click and ⇧-click in the sidebar.
    @Published var selection: Set<UUID> = []
    private var selectionAnchor: UUID?
    /// Browser the sidebar is currently glued to (attach mode).
    @Published var attachedBrowserID: String?
    /// The sidebar is currently glued to a browser window (drives the native look).
    @Published var sidebarAttached = false
    /// Attached with its edge against the browser window (not laid over it for lack of room).
    @Published var sidebarJoined = false
    /// While the browser window moves: how far the sidebar goes on underneath it.
    @Published var sidebarUnder: CGFloat = 0
    /// Corner radius of the browser window, measured with its toolbar colour. 16 is the standard one.
    @Published var windowRadius: CGFloat = 16
    /// Colour of the attached browser's toolbar (needs Screen Recording); nil = use the system material.
    @Published private(set) var toolbarColor: NSColor?
    private(set) var toolbarColorSource: pid_t?

    func setToolbarColor(_ c: NSColor?, from pid: pid_t?) {
        toolbarColorSource = pid
        if c != toolbarColor && !(c != nil && toolbarColor != nil && c!.isEqual(toolbarColor!)) {
            toolbarColor = c
            BrowserAttach.log("toolbar colour \(c.map { String(describing: $0) } ?? "none")")
        }
        sidebar.applyAppearance()
    }

    /// The last browser that was frontmost, so "save current page" works even after PowaBar took focus.
    private(set) var lastBrowserID: String?
    private var settingsWindow: NSWindow?
    private var cleanUpWindow: NSWindow?
    private var rulesWindows: [UUID: NSWindow] = [:]
    private var bag: Set<AnyCancellable> = []

    init(notion: Notion = Notion()) { self.notion = notion }

    func start() {
        _ = sidebar
        _ = command
        backup.start()
        pinStatus.start()
        context.start()
        parking.start()
        obsidian.start()
        clipHistory.start()
        notion.start()
        updates.start()
        if let id = NSWorkspace.shared.frontmostApplication?.bundleIdentifier, Browsers.info(id) != nil { lastBrowserID = id }
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didActivateApplicationNotification)
            .compactMap { ($0.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier }
            .sink { [weak self] id in if Browsers.info(id) != nil { self?.lastBrowserID = id } }
            .store(in: &bag)
        attach.start()
        // Forward store changes so views observing AppState also refresh.
        store.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }.store(in: &bag)
        undo.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }.store(in: &bag)
    }

    // MARK: Spaces

    var currentSpace: Space? { store.currentSpace }

    func selectSpace(_ id: UUID) { store.currentSpaceID = id; clearSelection() }

    func cycleSpace(_ delta: Int) {
        let spaces = store.library.spaces
        guard !spaces.isEmpty else { return }
        let i = spaces.firstIndex { $0.id == currentSpace?.id } ?? 0
        let next = spaces[(i + delta + spaces.count) % spaces.count]
        selectSpace(next.id)
        if !sidebar.isVisible { Toast.show(next.name, symbol: next.symbol) }
    }

    func promptNewSpace() {
        later {
            guard let name = Prompt.text("New space", placeholder: "Name") else { return }
            let palette = ["#7C5CFF", "#2BA6FF", "#22C55E", "#F59E0B", "#EF4444", "#EC4899", "#14B8A6", "#64748B"]
            let space = Space(name: name, colorHex: palette[self.store.library.spaces.count % palette.count])
            self.store.update { $0.spaces.append(space) }
            self.store.currentSpaceID = space.id
        }
    }

    func renameSpace(_ id: UUID) {
        later {
            guard let s = self.store.library.spaces.first(where: { $0.id == id }),
                  let name = Prompt.text("Rename space", value: s.name) else { return }
            self.updateSpace(id) { $0.name = name }
        }
    }

    func deleteSpace(_ id: UUID) {
        later {
            guard let s = self.store.library.spaces.first(where: { $0.id == id }) else { return }
            guard self.store.library.spaces.count > 1 else { NSSound.beep(); return }
            let count = s.items.flattenedLinks().count
            let clipCount = self.clips.clips.filter { $0.space == id }.count
            guard Prompt.confirm("Delete the space “\(s.name)”?",
                                 message: count + clipCount > 0 ? "Its \(count) saved links and \(clipCount) clips will be deleted too." : "",
                                 button: "Delete") else { return }
            guard let index = self.store.library.spaceIndex(id) else { return }
            let gone = self.store.library.spaces[index]
            let goneClips = self.clips.clips.filter { $0.space == id }
            self.clips.update { $0.removeAll { $0.space == id } }
            self.store.update { $0.spaces.removeAll { $0.id == id } }
            self.undo.add("Delete “\(gone.name)”", offered: true) { [store = self.store, clips = self.clips] in
                clips.update { $0 += goneClips }
                store.update { lib in
                    guard lib.spaceIndex(id) == nil else { return }
                    lib.spaces.insert(gone, at: min(index, lib.spaces.count))
                }
            }
            if self.store.currentSpaceID == id { self.store.currentSpaceID = self.store.library.spaces.first?.id }
        }
    }

    /// Puts a space before another one (nil = at the end).
    func moveSpace(_ id: UUID, before target: UUID?) {
        guard id != target else { return }
        store.update { lib in
            guard let from = lib.spaceIndex(id) else { return }
            let sp = lib.spaces.remove(at: from)
            if let target, let to = lib.spaceIndex(target) { lib.spaces.insert(sp, at: to) } else { lib.spaces.append(sp) }
        }
    }

    /// Moves a space one place left (-1) or right (+1).
    func moveSpace(_ id: UUID, by delta: Int) {
        store.update { lib in
            guard let i = lib.spaceIndex(id) else { return }
            let j = i + delta
            guard lib.spaces.indices.contains(j) else { return }
            lib.spaces.swapAt(i, j)
        }
    }

    func updateSpace(_ id: UUID, _ f: @escaping (inout Space) -> Void) {
        store.update { lib in
            if let i = lib.spaceIndex(id) { f(&lib.spaces[i]) }
        }
    }

    // MARK: Items

    func open(node: Node, spaceID: UUID?) {
        guard let s = node.url, let url = URL(string: s) else { return }
        open(url, spaceID: spaceID)
    }

    func open(_ url: URL, spaceID: UUID? = nil, browser: String? = nil) {
        let space = spaceID.flatMap { id in store.library.spaces.first { $0.id == id } } ?? currentSpace
        let target = browser ?? space?.browserBundleID ?? (Prefs.defaultBrowser.isEmpty ? nil : Prefs.defaultBrowser)
        Browsers.open(url, bundleID: target)
        if Prefs.autoHide && sidebar.shownViaMouse { sidebar.hide() }
    }

    func openAll(in folder: Node, spaceID: UUID) {
        for (n, _) in (folder.children ?? []).flattenedLinks() {
            if let s = n.url, let u = URL(string: s) { open(u, spaceID: spaceID) }
        }
    }

    func toggleFolder(_ id: UUID) {
        store.update { $0.mutateNode(id) { $0.expanded.toggle() } }
    }

    /// Adds a link; when no name is given it starts as the host and is replaced by the page title once fetched.
    /// `beside` puts it next to an existing item instead of at the end.
    @discardableResult
    func addLink(_ url: URL, name: String? = nil, spaceID: UUID? = nil, folder: UUID? = nil,
                 beside: (id: UUID, after: Bool)? = nil) -> UUID? {
        guard let sid = spaceID ?? currentSpace?.id else { return nil }
        let placeholder = Browsers.host(url.absoluteString).isEmpty ? url.absoluteString : Browsers.host(url.absoluteString)
        let node = Node.link(name ?? placeholder, url: url.absoluteString)
        store.update { lib in
            guard let i = lib.spaceIndex(sid) else { return }
            if let beside, lib.spaces[i].items.insertNode(node, beside: beside.id, after: beside.after) { return }
            if !lib.spaces[i].items.insertNode(node, intoFolder: folder) { lib.spaces[i].items.append(node) }
        }
        undo.add("Add “\(node.name)”") { [store] in store.update { $0.removeNode(node.id) } }
        guard name == nil else { return node.id }
        Task { @MainActor in
            guard let title = await PageTitle.fetch(url) else { return }
            self.store.update { lib in
                lib.mutateNode(node.id) { n in if n.name == placeholder { n.name = title } }
            }
        }
        return node.id
    }

    func promptNewLink(spaceID: UUID? = nil, folder: UUID? = nil) {
        later {
            let clip = NSPasteboard.general.string(forType: .string).flatMap(Browsers.normalizedURL)
            guard let raw = Prompt.text("New link", value: clip?.absoluteString ?? "", placeholder: "https://…") else { return }
            guard let url = Browsers.normalizedURL(raw) else { NSSound.beep(); return }
            self.addLink(url, spaceID: spaceID, folder: folder)
        }
    }

    func pasteLink() {
        guard let s = NSPasteboard.general.string(forType: .string), let url = Browsers.normalizedURL(s) else {
            Toast.show("No link on the clipboard", symbol: "exclamationmark.circle"); return
        }
        addLink(url)
        Toast.show("Link saved", symbol: "link")
    }

    func promptNewFolder(spaceID: UUID? = nil, parent: UUID? = nil) {
        later {
            guard let name = Prompt.text("New folder", placeholder: "Name"),
                  let sid = spaceID ?? self.currentSpace?.id else { return }
            self.store.update { lib in
                guard let i = lib.spaceIndex(sid) else { return }
                lib.spaces[i].items.insertNode(.folder(name), intoFolder: parent)
            }
        }
    }

    func rename(_ node: Node) {
        later {
            guard let name = Prompt.text(node.kind == .folder ? "Rename folder" : "Rename link", value: node.name) else { return }
            self.change(node, "Rename “\(node.name)”", \.name, to: name)
        }
    }

    func editURL(_ node: Node) {
        later {
            guard let raw = Prompt.text("Edit link address", value: node.url ?? ""),
                  let url = Browsers.normalizedURL(raw) else { return }
            self.change(node, "Edit “\(node.name)”", \.url, to: url.absoluteString)
        }
    }

    /// Changes one thing about a saved item, in a way that can be undone.
    func change<V>(_ node: Node, _ label: String, _ key: WritableKeyPath<Node, V>, to value: V) {
        guard let old = store.library.locate(node.id)?.node[keyPath: key] else { return }
        store.update { $0.mutateNode(node.id) { $0[keyPath: key] = value } }
        undo.add(label) { [store] in store.update { $0.mutateNode(node.id) { $0[keyPath: key] = old } } }
    }

    /// No confirmation: it can be undone.
    func delete(_ node: Node) { delete([node.id]) }

    func delete(_ ids: Set<UUID>) {
        let nodes = store.library.outermost(ids)
        guard !nodes.isEmpty else { return }
        rearrange(nodes, nodes.count == 1 ? "Delete “\(nodes[0].name)”" : "Delete \(nodes.count) items", offered: true) { lib in
            for n in nodes { lib.removeNode(n.id) }
        }
        clearSelection()
    }

    func move(_ id: UUID, toSpace: UUID, folder: UUID? = nil) { move([id], toSpace: toSpace, folder: folder) }

    func move(_ ids: Set<UUID>, toSpace: UUID, folder: UUID? = nil) {
        let nodes = store.library.outermost(ids)
        guard !nodes.isEmpty else { return }
        rearrange(nodes, Self.moveLabel(nodes)) { lib in
            for n in nodes { lib.moveNode(n.id, toSpace: toSpace, folder: folder) }
        }
    }

    private static func moveLabel(_ nodes: [Node]) -> String {
        nodes.count == 1 ? "Move “\(nodes[0].name)”" : "Move \(nodes.count) items"
    }

    /// Moves or removes items and remembers where they were.
    func rearrange(_ nodes: [Node], _ label: String, offered: Bool = false, _ f: (inout Library) -> Void) {
        let before = nodes.compactMap { n in store.library.place(of: n.id).map { (n, $0) } }
        store.update(f)
        undo.add(label, offered: offered) { [store] in
            // Last first, so the item each one sat above is already back.
            store.update { lib in for (n, place) in before.reversed() { lib.restore(n, to: place) } }
        }
    }

    // MARK: Undo

    func undoLast() {
        if let what = undo.undo() { Toast.show("Undone: \(what)", symbol: "arrow.uturn.backward") } else { NSSound.beep() }
    }

    // MARK: Several items

    /// A click with ⌘ (adds or removes one) or ⇧ (everything from the last one). False for a plain click.
    func selectClick(_ id: UUID, in space: UUID, flags: NSEvent.ModifierFlags) -> Bool {
        if flags.contains(.shift), let from = selectionAnchor,
           let order = store.library.spaces.first(where: { $0.id == space })?.items.visibleIDs(),
           let a = order.firstIndex(of: from), let b = order.firstIndex(of: id) {
            selection.formUnion(order[min(a, b)...max(a, b)])
            return true
        }
        guard flags.contains(.command) || flags.contains(.shift) else { clearSelection(); return false }
        if selection.remove(id) == nil { selection.insert(id) }
        selectionAnchor = id
        return true
    }

    func clearSelection() {
        if !selection.isEmpty { selection = [] }
        selectionAnchor = nil
    }

    /// The items an action on this one is about: the whole selection when it is part of it.
    func targets(of id: UUID) -> Set<UUID> { selection.contains(id) ? selection : [id] }

    func openSelection() {
        for (i, s) in store.library.spaces.enumerated() {
            for n in store.library.outermost(selection) where store.library.locate(n.id)?.spaceIndex == i {
                if n.kind == .folder { openAll(in: n, spaceID: s.id) } else { open(node: n, spaceID: s.id) }
            }
        }
        clearSelection()
    }

    /// Puts the selected items in a new folder, where the first of them was.
    func groupSelection() {
        let ids = selection
        later {
            let nodes = self.store.library.outermost(ids)
            guard let first = nodes.first, let name = Prompt.text("New folder with \(nodes.count) items", placeholder: "Name") else { return }
            let folder = Node.folder(name)
            self.rearrange(nodes, "New folder “\(name)”") { lib in
                guard let at = lib.locate(first.id)?.spaceIndex,
                      lib.spaces[at].items.insertNode(folder, beside: first.id, after: false) else { return }
                let space = lib.spaces[at].id
                for n in nodes { lib.moveNode(n.id, toSpace: space, folder: folder.id) }
            }
            // Undoing it also takes the folder away again, if nothing else was put in it.
            if let step = self.undo.last {
                self.undo.replaceLast { [store = self.store] in
                    step.undo()
                    store.update { lib in
                        if lib.locate(folder.id)?.node.children?.isEmpty == true { lib.removeNode(folder.id) }
                    }
                }
            }
            self.clearSelection()
        }
    }

    // MARK: Tab sets

    /// Saves the browser window in front (of the browser the sidebar is with) as a folder.
    func saveWindow(_ tab: LiveTab? = nil) {
        let bid = tab?.browserID ?? attachedBrowserID ?? lastBrowserID
        guard let window = tab?.windowID ?? tabs.tabs.first(where: { $0.browserID == bid })?.windowID, let sid = currentSpace?.id else {
            Toast.show("No browser window to save", symbol: "exclamationmark.circle"); return
        }
        let list = tabs.tabs.filter { $0.browserID == bid && $0.windowID == window && LiveTabsModel.isMovable($0) }
        guard !list.isEmpty else { Toast.show("This window has no pages to save", symbol: "exclamationmark.circle"); return }
        later {
            let f = DateFormatter()
            f.dateStyle = .medium
            f.timeStyle = .short
            guard let name = Prompt.text("Save \(list.count) tab\(list.count == 1 ? "" : "s") as a folder", value: "Tabs, \(f.string(from: Date()))") else { return }
            var folder = Node.folder(name, children: list.map { Node.link($0.displayTitle, url: $0.url) })
            folder.tabSet = true
            folder.expanded = false
            self.add(folder, to: sid, label: "Save window")
            Toast.show("Window saved", symbol: "macwindow")
        }
    }

    /// Adds a ready-made item to a space; undoing removes it.
    func add(_ node: Node, to space: UUID, label: String) {
        store.update { lib in if let i = lib.spaceIndex(space) { lib.spaces[i].items.append(node) } }
        undo.add(label) { [store] in store.update { $0.removeNode(node.id) } }
    }

    /// Opens every link of a folder in a browser window of its own.
    func openWindow(_ folder: Node, spaceID: UUID) {
        let urls = (folder.children ?? []).flattenedLinks().compactMap { $0.node.url.flatMap(URL.init(string:)) }
        guard !urls.isEmpty else { return }
        let space = store.library.spaces.first { $0.id == spaceID }
        let bid = space?.browserBundleID ?? (Prefs.defaultBrowser.isEmpty ? attachedBrowserID ?? Browsers.systemDefaultID : Prefs.defaultBrowser)
        guard let bid, let script = LiveTabsModel.windowScript(urls, in: bid) else {
            openAll(in: folder, spaceID: spaceID); return
        }
        AppleScript.queue.async {
            let error = AppleScript.run(script).1
            DispatchQueue.main.async {
                if let error {
                    BrowserAttach.log("new window: \(error)")
                    Toast.show("Couldn't open a window in \(Browsers.name(bid))", symbol: "exclamationmark.circle")
                }
                self.tabs.refresh()
            }
        }
    }

    /// Handles strings dropped on the sidebar: internal node moves, or URLs (links dragged from a browser, live tabs).
    /// With `beside` they land right before or after that item; otherwise at the end of the folder or space.
    @discardableResult
    func handleDrop(_ drop: Dropped, spaceID: UUID?, folder: UUID?, beside: (id: UUID, after: Bool)? = nil) -> Bool {
        guard let sid = spaceID ?? currentSpace?.id else { return false }
        var handled = false
        var spot = beside
        // Several items dropped together keep their order.
        func placed(_ id: UUID?) {
            handled = true
            if spot != nil, let id { spot = (id, true) }
        }
        for item in drop.items {
            let ids = DragID.nodeIDs(item)
            if !ids.isEmpty {
                let nodes = store.library.outermost(ids)
                guard !nodes.isEmpty else { continue }
                if spot != nil {
                    rearrange(nodes, Self.moveLabel(nodes)) { lib in
                        for n in nodes { if let s = spot, lib.moveNode(n.id, beside: s.id, after: s.after) { placed(n.id) } }
                    }
                } else {
                    move(ids, toSpace: sid, folder: folder)
                    handled = true
                }
                clearSelection()
            } else if item.hasPrefix(DragID.pinPrefix), let id = UUID(uuidString: String(item.dropFirst(DragID.pinPrefix.count))),
                      let p = store.library.pinned.first(where: { $0.id == id }), let s = p.url, let url = URL(string: s) {
                // A pinned tile dropped on a space: save a copy there, the pin stays.
                placed(addLink(url, name: p.name, spaceID: sid, folder: folder, beside: spot))
            } else {
                let lines = item.split(whereSeparator: \.isNewline).filter { !$0.allSatisfy(\.isWhitespace) }
                var links = lines.compactMap { Browsers.normalizedURL(String($0)) }
                // Text that isn't just links becomes a clip.
                if links.count < lines.count { links = [] }
                if links.isEmpty, !DragID.isInternal(item) { handled = addClip(item, to: sid) || handled }
                for url in links {
                    placed(addLink(url, name: drop.names[item], spaceID: sid, folder: folder, beside: spot))
                }
            }
        }
        return handled
    }

    // MARK: Pinned pages

    /// Pins a page (no duplicates); without a name it starts as the host and becomes the page title once fetched.
    func pin(_ url: URL, name: String? = nil, before: UUID? = nil) {
        let address = url.absoluteString
        if let existing = store.library.pinned.first(where: { Self.sameURL($0.url, address) }) {
            if let before { movePin(existing.id, before: before) }
            return
        }
        let placeholder = Browsers.host(address).isEmpty ? address : Browsers.host(address)
        let node = Node.link(name ?? placeholder, url: address)
        store.update { lib in
            if let before, let i = lib.pinned.firstIndex(where: { $0.id == before }) {
                lib.pinned.insert(node, at: i)
            } else {
                lib.pinned.append(node)
            }
        }
        guard name == nil else { return }
        Task { @MainActor in
            guard let title = await PageTitle.fetch(url) else { return }
            self.store.update { lib in
                if let i = lib.pinned.firstIndex(where: { $0.id == node.id }), lib.pinned[i].name == placeholder {
                    lib.pinned[i].name = title
                }
            }
        }
    }

    func pin(node: Node) {
        guard let s = node.url, let url = URL(string: s) else { return }
        pin(url, name: node.name)
    }

    func pin(tab: LiveTab) {
        guard let url = URL(string: tab.url) else { return }
        pin(url, name: tab.title.isEmpty ? nil : tab.title)
    }

    func unpin(_ id: UUID) {
        guard let i = store.library.pinned.firstIndex(where: { $0.id == id }) else { return }
        let node = store.library.pinned[i]
        store.update { $0.pinned.removeAll { $0.id == id } }
        undo.add("Unpin “\(node.name)”", offered: true) { [store] in
            store.update { lib in
                guard !lib.pinned.contains(where: { $0.id == id }) else { return }
                lib.pinned.insert(node, at: min(i, lib.pinned.count))
            }
        }
    }

    func isPinned(_ url: String?) -> Bool { store.library.pinned.contains { Self.sameURL($0.url, url) } }

    func movePin(_ id: UUID, before target: UUID?) {
        guard id != target else { return }
        store.update { lib in
            guard let from = lib.pinned.firstIndex(where: { $0.id == id }) else { return }
            let node = lib.pinned.remove(at: from)
            if let target, let to = lib.pinned.firstIndex(where: { $0.id == target }) {
                lib.pinned.insert(node, at: to)
            } else {
                lib.pinned.append(node)
            }
        }
    }

    func renamePinned(_ node: Node) {
        later {
            guard let name = Prompt.text("Rename", value: node.name), !name.isEmpty else { return }
            self.store.update { lib in
                if let i = lib.pinned.firstIndex(where: { $0.id == node.id }) { lib.pinned[i].name = name }
            }
        }
    }

    func editPinnedURL(_ node: Node) {
        later {
            guard let s = Prompt.text("Address", value: node.url ?? ""), let url = Browsers.normalizedURL(s) else { return }
            self.store.update { lib in
                if let i = lib.pinned.firstIndex(where: { $0.id == node.id }) { lib.pinned[i].url = url.absoluteString }
            }
        }
    }

    /// The open tab showing a pinned page: same address first, otherwise a tab on the same site
    /// (preferring the browser the sidebar is attached to).
    func tab(for pinned: Node) -> LiveTab? {
        guard let s = pinned.url else { return nil }
        let pool = tabs.tabs.sorted { a, b in
            (a.browserID == attachedBrowserID ? 0 : 1, a.active ? 0 : 1) < (b.browserID == attachedBrowserID ? 0 : 1, b.active ? 0 : 1)
        }
        if let t = pool.first(where: { Self.sameURL($0.url, s) }) { return t }
        let host = Browsers.host(s)
        guard !host.isEmpty else { return nil }
        return pool.first { Browsers.host($0.url) == host }
    }

    /// Clicking a pinned page switches to its tab when it is already open, like Arc; otherwise opens it
    /// in the browser the sidebar is attached to.
    func openPinned(_ node: Node) {
        if let t = tab(for: node) { tabs.activate(t); return }
        guard let s = node.url, let url = URL(string: s) else { return }
        open(url, browser: attachedBrowserID)
    }

    /// Drops on the pinned area: reorder tiles, pin a saved link (it stays in its space), or pin dragged URLs.
    func handlePinDrop(_ drop: Dropped, before: UUID?) -> Bool {
        var handled = false
        for item in drop.items {
            if item.hasPrefix(DragID.pinPrefix), let id = UUID(uuidString: String(item.dropFirst(DragID.pinPrefix.count))) {
                movePin(id, before: before); handled = true
            } else if !DragID.nodeIDs(item).isEmpty {
                for node in store.library.outermost(DragID.nodeIDs(item)) where node.kind == .link {
                    if let s = node.url, let url = URL(string: s) { pin(url, name: node.name, before: before); handled = true }
                }
                clearSelection()
            } else {
                for line in item.split(whereSeparator: \.isNewline) {
                    if let url = Browsers.normalizedURL(String(line)) { pin(url, name: drop.names[item], before: before); handled = true }
                }
            }
        }
        return handled
    }

    func pinFrontmostPage() {
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        guard let bid = (front.flatMap { Browsers.info($0) != nil ? $0 : nil }) ?? lastBrowserID else {
            Toast.show("No browser to pin from", symbol: "exclamationmark.circle"); return
        }
        AppleScript.queue.async {
            let page = LiveTabsModel.activePage(in: bid)
            DispatchQueue.main.async {
                guard let page, let url = URL(string: page.url) else {
                    Toast.show("Couldn't read the page from \(Browsers.name(bid))", symbol: "exclamationmark.circle"); return
                }
                self.pin(url, name: page.title.isEmpty ? nil : page.title)
                Toast.show("Pinned", symbol: "pin.fill")
            }
        }
    }

    /// Same page, ignoring the scheme's trailing slash and a "www." prefix.
    static func sameURL(_ a: String?, _ b: String?) -> Bool {
        func norm(_ s: String?) -> String {
            guard var s = s?.lowercased() else { return "" }
            for p in ["https://", "http://"] where s.hasPrefix(p) { s.removeFirst(p.count) }
            if s.hasPrefix("www.") { s.removeFirst(4) }
            while s.hasSuffix("/") { s.removeLast() }
            return s
        }
        let x = norm(a)
        return !x.isEmpty && x == norm(b)
    }

    // MARK: Browser

    func saveFrontmostPage() {
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        guard let bid = (front.flatMap { Browsers.info($0) != nil ? $0 : nil }) ?? lastBrowserID else {
            Toast.show("No browser to save from", symbol: "exclamationmark.circle"); return
        }
        let spaceID = currentSpace?.id
        let spaceName = currentSpace?.name ?? ""
        AppleScript.queue.async {
            let page = LiveTabsModel.activePage(in: bid)
            DispatchQueue.main.async {
                guard let page, let url = URL(string: page.url) else {
                    Toast.show("Couldn't read the page from \(Browsers.name(bid))", symbol: "exclamationmark.circle"); return
                }
                self.addLink(url, name: page.title.isEmpty ? nil : page.title, spaceID: spaceID)
                Toast.show("Saved to \(spaceName)", symbol: "checkmark.circle.fill")
            }
        }
    }

    /// ⌘⌃N: a note in Obsidian about the page in front, with the selected text quoted.
    func noteOnFrontmostPage() {
        guard obsidian.isReady else {
            Toast.show("Choose your Obsidian vault in Settings", symbol: "exclamationmark.circle")
            openSettings(); return
        }
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        guard let bid = (front.flatMap { Browsers.info($0) != nil ? $0 : nil }) ?? lastBrowserID else {
            Toast.show("No browser page to take a note on", symbol: "exclamationmark.circle"); return
        }
        Obsidian.captureSelection { quote in
            AppleScript.queue.async {
                let page = LiveTabsModel.activePage(in: bid)
                DispatchQueue.main.async {
                    guard let page else {
                        Toast.show("Couldn't read the page from \(Browsers.name(bid))", symbol: "exclamationmark.circle"); return
                    }
                    self.writeNote(title: page.title, url: page.url, quote: quote)
                }
            }
        }
    }

    func openObsidian() {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "md.obsidian") else { return }
        NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration())
    }

    /// From a tab's menu: no selection to quote (the tab may not be in front).
    func noteOn(tab: LiveTab) {
        guard obsidian.isReady else { openSettings(); return }
        writeNote(title: tab.title, url: tab.url, quote: nil)
    }

    private func writeNote(title: String, url: String, quote: String?) {
        let existed = !obsidian.notes(for: url).isEmpty
        do {
            let path = try obsidian.notePage(title: title, url: url, quote: quote)
            let name = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
            let what = existed ? (quote == nil ? "Note" : "Added to note") : "New note"
            Toast.show("\(what): \(name)", symbol: "note.text")
            if Prefs.obsidianOpen { Obsidian.openInObsidian(path) }
        } catch {
            Toast.show(error.localizedDescription, symbol: "exclamationmark.circle")
        }
    }

    func saveTab(_ tab: LiveTab, spaceID: UUID? = nil) {
        guard let url = URL(string: tab.url) else { return }
        addLink(url, name: tab.title.isEmpty ? nil : tab.title, spaceID: spaceID)
    }

    /// Short description of the page in front, given to Claude as context.
    func currentPageContext() -> String? {
        guard Prefs.aiShareCurrentPage, let bid = lastBrowserID,
              let t = tabs.tabs.first(where: { $0.browserID == bid && $0.active }) else { return nil }
        return "Current page in \(Browsers.name(bid)): \(t.title) — \(t.url)"
    }

    // MARK: Windows

    func toggleSide() {
        UserDefaults.standard.set(Prefs.side == .left ? "right" : "left", forKey: "side")
        if !sidebar.isVisible { sidebar.show(viaMouse: false) }
    }

    func openSettings() {
        if settingsWindow == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 600),
                             styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
            w.title = "PowaBar Settings"
            w.contentView = NSHostingView(rootView: SettingsView().environmentObject(self))
            w.isReleasedWhenClosed = false
            w.center()
            settingsWindow = w
        }
        sidebar.hide()
        NSApp.activate()
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    /// Duplicates and dead links.
    func openCleanUp() {
        later {
            if self.cleanUpWindow == nil {
                let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 620),
                                 styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
                w.title = "Clean Up Links"
                w.contentView = NSHostingView(rootView: CleanUpView().environmentObject(self).environmentObject(self.store))
                w.isReleasedWhenClosed = false
                w.center()
                self.cleanUpWindow = w
            }
            self.sidebar.hide()
            NSApp.activate()
            self.cleanUpWindow?.makeKeyAndOrderFront(nil)
        }
    }

    /// The "Switch Automatically…" window of a space.
    func editSpaceRules(_ id: UUID) {
        later {
            guard let sp = self.store.library.spaces.first(where: { $0.id == id }) else { return }
            let w = self.rulesWindows[id] ?? {
                let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 560),
                                 styleMask: [.titled, .closable], backing: .buffered, defer: false)
                w.contentView = NSHostingView(rootView: SpaceRulesView(context: self.context, spaceID: id)
                    .environmentObject(self).environmentObject(self.store))
                w.isReleasedWhenClosed = false
                w.center()
                self.rulesWindows[id] = w
                return w
            }()
            w.title = "\(sp.name) — Switch Automatically"
            self.sidebar.hide()
            NSApp.activate()
            w.makeKeyAndOrderFront(nil)
        }
    }

    /// Runs UI work (alerts) after the current event/menu finishes.
    private func later(_ f: @escaping () -> Void) { DispatchQueue.main.async(execute: f) }
}

enum DragID {
    static let prefix = "powabar-node:"
    static func make(_ id: UUID) -> String { make([id]) }
    static func make(_ ids: Set<UUID>) -> String { prefix + ids.map(\.uuidString).joined(separator: ",") }
    static func nodeIDs(_ s: String) -> Set<UUID> {
        s.hasPrefix(prefix) ? Set(s.dropFirst(prefix.count).split(separator: ",").compactMap { UUID(uuidString: String($0)) }) : []
    }
    /// Pinned tiles being reordered.
    static let pinPrefix = "powabar-pin:"
    static func pin(_ id: UUID) -> String { pinPrefix + id.uuidString }
    /// Space buttons being reordered.
    static let spacePrefix = "powabar-space:"
    static func space(_ id: UUID) -> String { spacePrefix + id.uuidString }
    static func isInternal(_ s: String) -> Bool { [prefix, pinPrefix, spacePrefix].contains(where: s.hasPrefix) }
    static func spaceID(_ s: String) -> UUID? {
        s.hasPrefix(spacePrefix) ? UUID(uuidString: String(s.dropFirst(spacePrefix.count))) : nil
    }
}

/// Small modal prompts. The sidebar does not auto-hide while one is open (the app is in a modal loop).
enum Prompt {
    static func text(_ title: String, message: String = "", value: String = "", placeholder: String = "") -> String? {
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        let tf = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        tf.stringValue = value
        tf.placeholderString = placeholder
        alert.accessoryView = tf
        alert.window.initialFirstResponder = tf
        alert.layout()
        alert.window.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
        let r = alert.runModal()
        let s = tf.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return r == .alertFirstButtonReturn && !s.isEmpty ? s : nil
    }

    /// Several lines; spaces and line breaks are kept as typed.
    static func longText(_ title: String, value: String, code: Bool) -> String? {
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = title
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        let scroll = NSTextView.scrollableTextView()
        scroll.frame = NSRect(x: 0, y: 0, width: 460, height: 240)
        scroll.borderType = .bezelBorder
        guard let tv = scroll.documentView as? NSTextView else { return nil }
        tv.isRichText = false
        tv.allowsUndo = true
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticTextReplacementEnabled = false
        tv.font = code ? .monospacedSystemFont(ofSize: 12, weight: .regular) : .systemFont(ofSize: 13)
        tv.string = value
        alert.accessoryView = scroll
        alert.window.initialFirstResponder = tv
        alert.layout()
        alert.window.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
        let r = alert.runModal()
        return r == .alertFirstButtonReturn && !tv.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? tv.string : nil
    }

    static func confirm(_ title: String, message: String = "", button: String) -> Bool {
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = .warning
        alert.addButton(withTitle: button)
        alert.addButton(withTitle: "Cancel")
        alert.layout()
        alert.window.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
        return alert.runModal() == .alertFirstButtonReturn
    }

    static func alert(_ title: String, message: String = "") {
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.layout()
        alert.window.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
        alert.runModal()
    }
}
