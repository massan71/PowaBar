import AppKit
import SwiftUI
import Combine

enum Fuzzy {
    /// Higher is better; nil when not every query character appears in order.
    static func score(_ query: String, _ text: String) -> Int? {
        let q = query.lowercased(), t = text.lowercased()
        if q.isEmpty { return 0 }
        if let r = t.range(of: q) {
            let start = t.distance(from: t.startIndex, to: r.lowerBound)
            let wordStart = start == 0 || !(t[t.index(before: r.lowerBound)].isLetter || t[t.index(before: r.lowerBound)].isNumber)
            return 1000 + (wordStart ? 300 : 0) - min(start, 200) - min(t.count / 4, 100)
        }
        let qa = Array(q), ta = Array(t)
        var qi = 0, score = 0, streak = 0
        for (i, c) in ta.enumerated() where qi < qa.count {
            if c == qa[qi] {
                let boundary = i == 0 || !(ta[i - 1].isLetter || ta[i - 1].isNumber)
                streak += 1
                score += 10 + streak * 5 + (boundary ? 25 : 0)
                qi += 1
            } else {
                streak = 0
            }
        }
        return qi == qa.count ? score - min(ta.count, 100) : nil
    }
}

struct CommandItem: Identifiable {
    enum Icon { case favicon(String?), symbol(String), app(String) }
    let id: String
    let title: String
    let subtitle: String
    let icon: Icon
    let badge: String
    let action: () -> Void
}

final class CommandModel: ObservableObject {
    enum Mode { case search, ai }

    @Published var query = "" { didSet { if mode == .search { rebuild(); searchNotion() } } }
    @Published var selection = 0
    @Published var results: [CommandItem] = []
    @Published var mode: Mode = .search
    @Published var askedQuestion = ""
    @Published var answer = ""
    @Published var aiError: String?
    @Published var aiRunning = false
    @Published var focusTick = 0

    unowned let state: AppState
    private var aiTask: Task<Void, Never>?
    private var notionTask: Task<Void, Never>?
    private var notionFound: [NotionItem] = []

    init(state: AppState) { self.state = state }

    func reset() {
        aiTask?.cancel()
        mode = .search
        answer = ""
        aiError = nil
        aiRunning = false
        query = ""
        rebuild()
        focusTick += 1
    }

    func move(_ delta: Int) {
        guard !results.isEmpty else { return }
        selection = max(0, min(results.count - 1, selection + delta))
    }

    func runSelected() {
        guard results.indices.contains(selection) else { return }
        run(results[selection])
    }

    func run(_ item: CommandItem) {
        if item.id != "ai" { state.command.hide() }
        item.action()
    }

    func webSearch() {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty, let u = Prefs.webSearchURL(q) else { return }
        state.command.hide()
        state.open(u)
    }

    func ask() {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        aiTask?.cancel()
        mode = .ai
        askedQuestion = q
        answer = ""
        aiError = nil
        aiRunning = true
        query = ""
        let context = state.currentPageContext()
        aiTask = Task { @MainActor [weak self] in
            do {
                try await ClaudeClient.stream(question: q, context: context) { text in self?.answer += text }
            } catch is CancellationError {
            } catch let e as URLError where e.code == .cancelled {
            } catch {
                self?.aiError = error.localizedDescription
            }
            self?.aiRunning = false
        }
    }

    func backToSearch() {
        aiTask?.cancel()
        aiRunning = false
        mode = .search
        rebuild()
    }

    /// Notion answers over the network: its pages join the list when they arrive.
    private func searchNotion() {
        notionTask?.cancel()
        let q = query.trimmingCharacters(in: .whitespaces)
        guard Prefs.notionSearch, state.notion.isConnected, q.count >= 2 else { notionFound = []; return }
        notionTask = Task { @MainActor [weak self, api = state.notion] in
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled, let found = try? await api.search(q, limit: 8), !Task.isCancelled,
                  let self, self.mode == .search else { return }
            self.notionFound = found
            let picked = self.results.indices.contains(self.selection) ? self.results[self.selection].id : nil
            self.rebuild()
            if let i = self.results.firstIndex(where: { $0.id == picked }) { self.selection = i }
        }
    }

    // MARK: Results

    func rebuild() {
        let q = query.trimmingCharacters(in: .whitespaces)
        var scored: [(CommandItem, Int)] = []
        let state = self.state

        func consider(_ item: CommandItem, bonus: Int) {
            if q.isEmpty { scored.append((item, bonus)); return }
            let a = Fuzzy.score(q, item.title)
            let b = Fuzzy.score(q, item.subtitle).map { $0 - 150 }
            if let s = [a, b].compactMap({ $0 }).max() { scored.append((item, s + bonus)) }
        }

        for node in state.store.library.pinned {
            consider(CommandItem(id: "pin." + node.id.uuidString, title: node.name, subtitle: "Pinned  ·  " + Browsers.host(node.url),
                                 icon: .favicon(node.url), badge: "Pinned") {
                state.openPinned(node)
            }, bonus: q.isEmpty ? 60 : 40)
        }
        for space in state.store.library.spaces {
            for (node, path) in space.items.flattenedLinks() {
                let sub = ([space.name] + path).joined(separator: " › ") + "  ·  " + Browsers.host(node.url)
                consider(CommandItem(id: "link." + node.id.uuidString, title: node.name, subtitle: sub,
                                     icon: .favicon(node.url), badge: "Saved") {
                    state.open(node: node, spaceID: space.id)
                }, bonus: q.isEmpty ? 0 : 30)
            }
        }
        for tab in state.tabs.tabs {
            consider(CommandItem(id: "tab." + tab.id, title: tab.displayTitle,
                                 subtitle: Browsers.host(tab.url) + "  ·  " + Browsers.name(tab.browserID),
                                 icon: .favicon(tab.url), badge: "Tab") {
                state.tabs.activate(tab)
            }, bonus: q.isEmpty ? 50 : 20)
        }
        if Prefs.obsidianSearch && !q.isEmpty {
            for n in state.obsidian.notes {
                let sub = "Obsidian" + (n.folder.isEmpty ? "" : "  ·  " + n.folder)
                consider(CommandItem(id: "note." + n.path, title: n.title, subtitle: sub,
                                     icon: .symbol("note.text"), badge: "Note") {
                    state.obsidian.open(n)
                }, bonus: 0)
            }
        }
        for c in state.clips.clips where !q.isEmpty {
            // Found by its name or anything in it.
            let inside = c.text.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) != nil
            let item = CommandItem(id: "clip." + c.id.uuidString, title: c.title, subtitle: "Clip  ·  ↩ copies it",
                                   icon: .symbol("doc.on.clipboard"), badge: "Clip") { state.copyClip(c.text) }
            if let s = Fuzzy.score(q, c.title) ?? (inside ? 800 : nil) { scored.append((item, s + 10)) }
        }
        if !q.isEmpty {
            for (i, n) in notionFound.enumerated() {
                scored.append((CommandItem(id: "notion." + n.id, title: n.title, subtitle: n.isDatabase ? "Notion database" : "Notion",
                                           icon: .symbol(n.isDatabase ? "tablecells" : "doc.text"), badge: "Notion") { state.notion.open(n.url) },
                               max(Fuzzy.score(q, n.title) ?? 0, 700) - i))
            }
        }
        for space in state.store.library.spaces {
            consider(CommandItem(id: "space." + space.id.uuidString, title: "Go to space: \(space.name)", subtitle: "Space",
                                 icon: .symbol(space.symbol), badge: "Space") {
                state.selectSpace(space.id)
                state.sidebar.show(viaMouse: false)
            }, bonus: q.isEmpty ? -100 : 0)
        }
        let commands: [(String, String, () -> Void)] = [
            ("Show / Hide Sidebar", "sidebar.left", { state.sidebar.toggle() }),
            ("Save Current Browser Page", "square.and.arrow.down", { state.saveFrontmostPage() }),
            ("Pin Current Browser Page", "pin", { state.pinFrontmostPage() }),
            ("Note in Obsidian on Current Page", "square.and.pencil", { state.noteOnFrontmostPage() }),
            ("Save Current Page to Notion", "square.and.arrow.up", { state.saveFrontmostToNotion() }),
            ("Keep Clipboard as Clip", "doc.on.clipboard", { state.clipFromClipboard() }),
            ("Save Window as Folder…", "macwindow.badge.plus", { state.saveWindow() }),
            ("Undo", "arrow.uturn.backward", { state.undoLast() }),
            ("Import Bookmarks from a File…", "square.and.arrow.down.on.square", { state.importBookmarksFile() }),
            ("Clean Up Links…", "sparkle.magnifyingglass", { state.openCleanUp() }),
            ("New Link…", "link.badge.plus", { state.promptNewLink() }),
            ("New Folder…", "folder.badge.plus", { state.promptNewFolder() }),
            ("New Space…", "plus.square.on.square", { state.promptNewSpace() }),
            ("Move Sidebar to Other Side", "arrow.left.arrow.right", { state.toggleSide() }),
            ("Settings…", "gearshape", { state.openSettings() }),
        ]
        for (i, c) in commands.enumerated() {
            let action = c.2
            consider(CommandItem(id: "cmd.\(i)", title: c.0, subtitle: "Command", icon: .symbol(c.1), badge: "Command",
                                 action: action), bonus: q.isEmpty ? -200 : -20)
        }

        var items = scored.sorted { $0.1 > $1.1 }.prefix(q.isEmpty ? 12 : 40).map(\.0)

        if !q.isEmpty {
            if let url = Browsers.normalizedURL(q) {
                items.insert(CommandItem(id: "open-url", title: "Open \(url.absoluteString)", subtitle: "Open in browser",
                                         icon: .symbol("arrow.up.right.square"), badge: "↩") { state.open(url) }, at: 0)
            }
            if let u = Prefs.webSearchURL(q) {
                items.append(CommandItem(id: "web", title: "Search the web for “\(q)”", subtitle: "⇧↩",
                                         icon: .symbol("magnifyingglass"), badge: "Web") { state.open(u) })
            }
            items.append(CommandItem(id: "ai", title: "Ask Claude: “\(q)”", subtitle: "⌃↩",
                                     icon: .symbol("sparkles"), badge: "AI") { [weak self] in self?.ask() })
        }
        results = items
        selection = 0
    }
}

final class CommandPanelController: NSObject {
    let state: AppState
    let panel = FloatingPanel()
    let model: CommandModel
    private(set) var isVisible = false
    private var keyMonitor: Any?
    private var clickMonitor: Any?
    private var tabsSub: AnyCancellable?

    init(state: AppState) {
        self.state = state
        self.model = CommandModel(state: state)
        super.init()
        let host = NSHostingView(rootView: CommandView(model: model))
        host.sizingOptions = []
        panel.contentView = host
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
        panel.onEscape = { [weak self] in self?.escape() }

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self, self.isVisible, self.panel.isKeyWindow else { return e }
            return self.handleKey(e) ? nil : e
        }
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            self?.hide()
        }
        // Live tabs arrive asynchronously (AppleScript): fold them into the results whenever they change.
        tabsSub = state.tabs.$tabs.dropFirst().receive(on: DispatchQueue.main).sink { [weak self] _ in
            guard let self, self.isVisible, self.model.mode == .search else { return }
            let selectedID = self.model.results.indices.contains(self.model.selection) ? self.model.results[self.model.selection].id : nil
            self.model.rebuild()
            if let selectedID, let i = self.model.results.firstIndex(where: { $0.id == selectedID }), self.model.selection == 0 {
                self.model.selection = self.model.query.isEmpty ? 0 : i
            }
        }
    }

    private func handleKey(_ e: NSEvent) -> Bool {
        let flags = e.modifierFlags.intersection(.deviceIndependentFlagsMask)
        switch e.keyCode {
        case 125: model.move(1); return true                 // ↓
        case 126: model.move(-1); return true                // ↑
        case 53: escape(); return true                       // esc
        case 36, 76:                                         // return / enter
            if flags.contains(.control) || model.mode == .ai { model.ask() }
            else if flags.contains(.shift) { model.webSearch() }
            else { model.runSelected() }
            return true
        default: return false
        }
    }

    private func escape() {
        if model.mode == .ai { model.backToSearch() } else { hide() }
    }

    func toggle() { isVisible ? hide() : show() }

    func show() {
        if Prefs.liveTabs { state.tabs.refresh() }
        state.store.reloadFromDisk()
        model.reset()
        let p = NSEvent.mouseLocation
        guard let scr = NSScreen.screens.first(where: { NSMouseInRect(p, $0.frame, false) }) ?? NSScreen.main else { return }
        let size = NSSize(width: 680, height: 460)
        let vf = scr.visibleFrame
        panel.setFrame(NSRect(x: vf.midX - size.width / 2, y: vf.minY + vf.height * 0.72 - size.height / 2 - 60,
                              width: size.width, height: size.height), display: true)
        isVisible = true
        panel.alphaValue = 1
        panel.orderFrontRegardless()
        panel.makeKey()
    }

    func hide() {
        guard isVisible else { return }
        isVisible = false
        panel.orderOut(nil)
    }
}

struct CommandView: View {
    @ObservedObject var model: CommandModel
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: model.mode == .ai ? "sparkles" : "magnifyingglass")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(model.mode == .ai ? Color.accentColor : .secondary)
                TextField(model.mode == .ai ? "Ask Claude another question…" : "Search links, tabs and commands — ⌃↩ asks Claude",
                          text: $model.query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 20))
                    .focused($focused)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 16)
            Divider()
            if model.mode == .ai { aiView } else { resultsView }
        }
        .background(VisualEffect(material: .popover, radius: 14))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.primary.opacity(0.1)))
        .onAppear { focused = true }
        .onChange(of: model.focusTick) { _, _ in focused = true }
    }

    private var resultsView: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(Array(model.results.enumerated()), id: \.element.id) { i, item in
                        ResultRow(item: item, selected: i == model.selection)
                            .id(item.id)
                            .onTapGesture { model.selection = i; model.run(item) }
                    }
                    if model.results.isEmpty {
                        Text("Type to search").foregroundStyle(.secondary).padding(.top, 40)
                    }
                }
                .padding(8)
            }
            .onChange(of: model.selection) { _, s in
                if model.results.indices.contains(s) { proxy.scrollTo(model.results[s].id) }
            }
        }
    }

    private var aiView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(model.askedQuestion).font(.system(size: 15, weight: .semibold)).textSelection(.enabled)
                if let err = model.aiError {
                    Label(err, systemImage: "exclamationmark.triangle").foregroundStyle(.red).textSelection(.enabled)
                }
                Text(Self.markdown(model.answer))
                    .font(.system(size: 14))
                    .lineSpacing(3)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if model.aiRunning {
                    ProgressView().controlSize(.small)
                }
                HStack {
                    if !model.answer.isEmpty && !model.aiRunning {
                        Button("Copy Answer") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(model.answer, forType: .string)
                        }
                    }
                    Spacer()
                    Text("esc back to search · \(Prefs.aiModel)").font(.caption).foregroundStyle(.tertiary)
                }
            }
            .padding(18)
        }
    }

    static func markdown(_ s: String) -> AttributedString {
        (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(s)
    }
}

struct ResultRow: View {
    let item: CommandItem
    let selected: Bool

    var body: some View {
        HStack(spacing: 10) {
            icon.frame(width: 18, height: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title).font(.system(size: 14)).lineLimit(1)
                Text(item.subtitle).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            Text(item.badge)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(Capsule().fill(Color.primary.opacity(0.06)))
        }
        .padding(.horizontal, 10)
        .frame(height: 42)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(selected ? Color.accentColor.opacity(0.22) : .clear))
        .contentShape(Rectangle())
    }

    @ViewBuilder private var icon: some View {
        switch item.icon {
        case .favicon(let u): Favicon(url: u)
        case .symbol(let s): Image(systemName: s).foregroundStyle(.secondary)
        case .app(let id): AppIcon(bundleID: id)
        }
    }
}
