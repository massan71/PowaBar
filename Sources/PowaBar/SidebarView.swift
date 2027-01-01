import SwiftUI
import AppKit

struct SidebarView: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var obsidian: Obsidian
    @EnvironmentObject var store: Store
    @EnvironmentObject var tabs: LiveTabsModel
    @EnvironmentObject var notion: Notion
    @AppStorage("liveTabs") private var liveTabsOn = true
    @AppStorage("side") private var side = "left"
    @AppStorage("tabsExpanded") private var tabsExpanded = true
    @Local private var rootDropTarget = false

    private var space: Space? { store.currentSpace }

    @AppStorage("tabsAllBrowsers") private var tabsAllBrowsers = false

    /// When glued to a browser, only that browser's tabs (unless "all browsers" is on).
    private var visibleGroups: [LiveTabsModel.Group] {
        guard let id = state.attachedBrowserID, !tabsAllBrowsers else { return tabs.groups }
        return tabs.groups.filter { $0.id == id }
    }
    private var accent: Color { Color(hex: space?.colorHex ?? "#7C5CFF") }

    private var shape: PanelShape {
        guard state.sidebarAttached else { return PanelShape(radius: 12) }
        return PanelShape(radius: state.windowRadius, inner: state.sidebarJoined ? .joined : .straight,
                          onLeft: side == "left", under: state.sidebarUnder)
    }
    /// Attached it uses the window-chrome material so it reads as part of the browser window; floating it keeps the space tint.
    @ViewBuilder private var background: some View {
        if state.sidebarAttached, let c = state.toolbarColor {
            Color(nsColor: c).animation(.easeInOut(duration: 0.25), value: c)
        } else if state.sidebarAttached {
            VisualEffect(material: .titlebar, shape: shape)
        } else {
            VisualEffect(material: .sidebar, shape: shape).overlay(accent.opacity(0.06))
        }
    }

    var body: some View {
        ZStack(alignment: side == "left" ? .trailing : .leading) {
            VStack(spacing: 0) {
                header
                PinnedGrid()
                WebSearchField()
                PageNoteBar()
                ScrollView {
                    VStack(alignment: .leading, spacing: 1) {
                        if liveTabsOn { liveTabsSection }
                        ParkedSection()
                        ClipsSection()
                        spaceSection
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .background(rootDropTarget ? accent.opacity(0.08) : .clear)
                .acceptsDrops { drop in
                    state.handleDrop(drop, spaceID: space?.id, folder: nil)
                } isTargeted: { rootDropTarget = $0 }
                NoticeBar()
                footer
            }
            ResizeHandle()
        }
        // Takes the panel's width whatever the content would like, or the round corners end up outside the window.
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .padding(side == "left" ? .trailing : .leading, shape.reach)
        .background(background)
        // Clipped to half its width by the shape; none where the sidebar meets the browser.
        .overlay(shape.stroke(Color.primary.opacity(state.sidebarAttached ? 0.12 : 0.1), lineWidth: state.sidebarAttached ? 1 : 2)
            .mask(Rectangle().padding(side == "left" ? .trailing : .leading, shape.reach > 0 ? shape.reach + 2 : 0))
            .allowsHitTesting(false))
        .clipShape(shape)
        .tint(accent)
        .onExitCommand { state.sidebar.escape() }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: space?.symbol ?? "circle.grid.2x2")
                .foregroundStyle(accent)
                .font(.system(size: 14, weight: .semibold))
            Menu {
                if let space { SpaceMenu(space: space) }
            } label: {
                Text(space?.name ?? "").font(.system(size: 14, weight: .semibold)).lineLimit(1).truncationMode(.tail)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 2) {
                if obsidian.isReady {
                    ConnectedAppButton(help: "Obsidian: note on this page, with the selected text (⌘⌃N)") {
                        AppIcon(bundleID: "md.obsidian")
                    } action: { state.noteOnFrontmostPage() } menu: {
                        Button("Note on This Page  ⌘⌃N") { state.noteOnFrontmostPage() }
                        Button("Open Obsidian") { state.openObsidian() }
                    }
                }
                if notion.isConnected {
                    ConnectedAppButton(help: "Notion: save this page, with the selected text (⌘⌃M)") {
                        if Browsers.icon("notion.id") != nil { AppIcon(bundleID: "notion.id") } else { Favicon(url: "https://www.notion.so", size: 17) }
                    } action: { state.saveFrontmostToNotion() } menu: {
                        Button("Save This Page  ⌘⌃M") { state.saveFrontmostToNotion() }
                        Button("Open Notion") { state.notion.open("https://www.notion.so") }
                        Divider()
                        Text("Saves in: \(notion.target?.title ?? "not chosen yet")")
                        Button("Choose Where…") { state.openSettings() }
                    }
                }
                IconButton(symbol: "magnifyingglass", help: "Command panel (⌘⌃K)") { state.command.show() }
                IconButton(symbol: "gearshape", help: "Settings") { state.openSettings() }
            }
            .fixedSize()
        }
        .padding(.horizontal, 12)
        .padding(.top, 12)
        .padding(.bottom, 6)
    }

    // MARK: Live tabs

    @ViewBuilder private var liveTabsSection: some View {
        HStack(spacing: 0) {
            SectionHeader(title: "Open tabs", count: visibleGroups.reduce(0) { $0 + $1.tabs.count }, expanded: $tabsExpanded)
            if !tabs.tabs.isEmpty {
                Button { state.saveWindow() } label: {
                    Image(systemName: "macwindow.badge.plus").font(.system(size: 10, weight: .semibold)).frame(width: 20, height: 20)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("Save this window's tabs as a folder")
                .padding(.trailing, 2)
            }
            if state.attachedBrowserID != nil && tabs.groups.count > 1 {
                Button { tabsAllBrowsers.toggle() } label: {
                    Image(systemName: tabsAllBrowsers ? "square.stack.3d.up.fill" : "square.stack.3d.up")
                        .font(.system(size: 10, weight: .semibold))
                        .frame(width: 20, height: 20)
                }
                .buttonStyle(.plain)
                .foregroundStyle(tabsAllBrowsers ? Color.accentColor : .secondary)
                .help(tabsAllBrowsers ? "Show only this browser's tabs" : "Show tabs from all browsers (drag a tab onto another browser to move it)")
                .padding(.trailing, 4)
            }
        }
        if tabsExpanded {
            ForEach(Array(tabs.errors.keys.sorted()), id: \.self) { bid in
                Text("\(Browsers.name(bid)): \(tabs.errors[bid] ?? "")")
                    .font(.caption).foregroundStyle(.secondary)
                    .padding(.horizontal, 6).padding(.bottom, 4)
            }
            if tabs.tabs.isEmpty && tabs.errors.isEmpty {
                Text("No open tabs in Safari or Chromium browsers.")
                    .font(.caption).foregroundStyle(.secondary).padding(.horizontal, 6).padding(.bottom, 4)
            }
            ForEach(visibleGroups) { g in
                if visibleGroups.count > 1 {
                    BrowserGroupHeader(group: g)
                }
                ForEach(g.tabs) { LiveTabRow(tab: $0) }
            }
        }
        Divider().padding(.vertical, 6)
    }

    // MARK: Space content

    @ViewBuilder private var spaceSection: some View {
        if let space {
            if space.items.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "tray").font(.title2).foregroundStyle(.secondary)
                    Text("Drop links or tabs here, or press +").font(.caption).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 24)
            }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(space.items) { NodeRow(node: $0, spaceID: space.id, depth: 0) }
            }
        }
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 4) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(store.library.spaces) { sp in
                        Button { state.selectSpace(sp.id) } label: {
                            Image(systemName: sp.symbol)
                                .font(.system(size: 12, weight: .semibold))
                                .frame(width: 28, height: 28)
                                .background(Circle().fill(sp.id == space?.id ? Color(hex: sp.colorHex).opacity(0.25) : .clear))
                                .foregroundStyle(Color(hex: sp.colorHex))
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .help(sp.name)
                        .contextMenu { SpaceMenu(space: sp) }
                        .draggable(DragID.space(sp.id)) {
                            Image(systemName: sp.symbol)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Color(hex: sp.colorHex))
                                .frame(width: 28, height: 28)
                        }
                        .acceptsDrops { drop in
                            // Another space button dropped here: put it before this one. Anything else is saved into this space.
                            if let moved = drop.items.compactMap(DragID.spaceID).first {
                                withAnimation(.easeOut(duration: 0.15)) { state.moveSpace(moved, before: sp.id) }
                                return true
                            }
                            return state.handleDrop(drop, spaceID: sp.id, folder: nil)
                        }
                    }
                }
            }
            Menu {
                Button("New Link…") { state.promptNewLink() }
                Button("Paste Link from Clipboard") { state.pasteLink() }
                Button("Save Current Browser Page  ⌘⌃S") { state.saveFrontmostPage() }
                Button("Pin Current Browser Page  ⌘⌃P") { state.pinFrontmostPage() }
                Button("New Folder…") { state.promptNewFolder() }
                Button("Save Window as Folder…") { state.saveWindow() }
                Button("Keep Clipboard as Clip  ⌘⌃C") { state.clipFromClipboard() }
                Divider()
                Button(state.undo.last.map { "Undo \($0.label)" } ?? "Undo") { state.undoLast() }.disabled(state.undo.last == nil)
                Menu("Import Bookmarks") {
                    ForEach(BookmarkImport.sources()) { s in Button("From \(s.name)…") { state.importBookmarks(from: s) } }
                    Divider()
                    Button("From a File…") { state.importBookmarksFile() }
                }
                Button("Clean Up Links…") { state.openCleanUp() }
                Divider()
                Button("New Space…") { state.promptNewSpace() }
            } label: {
                Image(systemName: "plus").font(.system(size: 13, weight: .semibold))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Add")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
    }
}

// MARK: - Rows

struct NodeRow: View {
    @EnvironmentObject var state: AppState
    let node: Node
    let spaceID: UUID
    let depth: Int
    @AppStorage("compactRows") private var compact = false
    @Local private var hover = false
    @Local private var dropSpot: RowDrop.Spot? = nil

    private var selected: Bool { state.selection.contains(node.id) }
    private var folderSymbol: String {
        if let s = node.symbol { return s }
        if node.tabSet == true { return "macwindow" }
        return node.expanded ? "folder.fill" : "folder"
    }
    private var folderStyle: AnyShapeStyle { node.colorHex.map { AnyShapeStyle(Color(hex: $0)) } ?? AnyShapeStyle(.tint) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            row
            if node.kind == .folder && node.expanded {
                ForEach(node.children ?? []) { child in
                    AnyView(NodeRow(node: child, spaceID: spaceID, depth: depth + 1))
                }
            }
        }
    }

    private var row: some View {
        HStack(spacing: 7) {
            if node.kind == .folder {
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .bold))
                    .rotationEffect(.degrees(node.expanded ? 90 : 0))
                    .foregroundStyle(.secondary)
                    .frame(width: 10)
                Image(systemName: folderSymbol)
                    .foregroundStyle(folderStyle)
                    .frame(width: 16)
            } else {
                Favicon(url: node.url)
            }
            Text(node.name)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 0)
            if node.tabSet == true && hover {
                Button { state.openWindow(node, spaceID: spaceID) } label: {
                    Image(systemName: "arrow.up.forward.square").font(.system(size: 12)).frame(width: 18, height: 18)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("Reopen as a window")
            } else if node.kind == .folder && !node.expanded {
                Text("\((node.children ?? []).count)").font(.caption2).foregroundStyle(.tertiary)
            }
        }
        .font(.system(size: RowSize.font(compact)))
        .padding(.leading, CGFloat(depth) * 14 + 6)
        .padding(.trailing, 6)
        .frame(height: RowSize.height(compact))
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(dropSpot == .into || selected ? Color.accentColor.opacity(0.25) : hover ? Color.primary.opacity(0.08) : .clear)
        )
        // The gap between rows belongs to the rows, so a drop there isn't taken by the list behind them.
        .padding(.vertical, 0.5)
        .overlay(alignment: dropSpot == .after ? .bottom : .top) {
            if dropSpot == .before || dropSpot == .after {
                Capsule().fill(Color.accentColor).frame(height: 2)
                    .padding(.leading, CGFloat(depth) * 14 + 6).padding(.trailing, 6)
                    .allowsHitTesting(false)
            }
        }
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .onTapGesture {
            if state.selectClick(node.id, in: spaceID, flags: NSEvent.modifierFlags) { return }
            if node.kind == .folder { state.toggleFolder(node.id) } else { state.open(node: node, spaceID: spaceID) }
        }
        .help(node.url ?? node.name)
        .contextMenu {
            if selected && state.selection.count > 1 { SelectionMenu(spaceID: spaceID) } else { NodeMenu(node: node, spaceID: spaceID) }
        }
        .draggable(DragID.make(state.targets(of: node.id)))
        .onDrop(of: Dropped.types, delegate: RowDrop(state: state, node: node, spaceID: spaceID, rowHeight: RowSize.height(compact) + 1, spot: $dropSpot))
    }
}

/// Drops on a saved item: the upper or lower part of a row puts the item before or after it,
/// the middle of a folder puts it inside.
struct RowDrop: DropDelegate {
    enum Spot { case before, into, after }
    let state: AppState
    let node: Node
    let spaceID: UUID
    let rowHeight: CGFloat
    @Binding var spot: Spot?

    private func spot(at y: CGFloat) -> Spot {
        let f = y / rowHeight
        guard node.kind == .folder else { return f < 0.5 ? .before : .after }
        if f < 0.25 { return .before }
        // Below an open folder's row come its own items, so "after" would be misleading there.
        return f > 0.75 && !node.expanded ? .after : .into
    }

    func validateDrop(info: DropInfo) -> Bool { info.hasItemsConforming(to: Dropped.types) }
    func dropEntered(info: DropInfo) { spot = spot(at: info.location.y) }
    func dropUpdated(info: DropInfo) -> DropProposal? {
        let s = spot(at: info.location.y)
        if spot != s { spot = s }
        return nil
    }
    func dropExited(info: DropInfo) { spot = nil }

    func performDrop(info: DropInfo) -> Bool {
        let s = spot(at: info.location.y)
        spot = nil
        return Dropped.take(info) { drop in
            withAnimation(.easeOut(duration: 0.15)) {
                s == .into
                    ? state.handleDrop(drop, spaceID: spaceID, folder: node.id)
                    : state.handleDrop(drop, spaceID: spaceID, folder: nil, beside: (node.id, s == .after))
            }
        }
    }
}

/// Right-click on one of several selected items.
struct SelectionMenu: View {
    @EnvironmentObject var state: AppState
    let spaceID: UUID

    var body: some View {
        let n = state.selection.count
        Button("Open \(n) Items") { state.openSelection() }
        Button("New Folder with Selection…") { state.groupSelection() }
        Menu("Move to Space") {
            ForEach(state.store.library.spaces) { sp in
                Button(sp.name) { state.move(state.selection, toSpace: sp.id); state.clearSelection() }
            }
        }
        Button("Clear Selection") { state.clearSelection() }
        Divider()
        Button("Delete \(n) Items", role: .destructive) { state.delete(state.selection) }
    }
}

struct NodeMenu: View {
    @EnvironmentObject var state: AppState
    let node: Node
    let spaceID: UUID

    static let symbols = ["star", "heart", "bookmark", "tag", "flag", "house", "briefcase", "book", "graduationcap", "hammer",
                          "wrench.and.screwdriver", "server.rack", "network", "terminal", "paintbrush", "photo", "film",
                          "music.note", "gamecontroller", "cart", "creditcard", "airplane", "car", "fork.knife", "leaf", "lightbulb"]

    var body: some View {
        if node.kind == .link, let s = node.url, let url = URL(string: s) {
            Button("Open") { state.open(url, spaceID: spaceID) }
            Menu("Open In") {
                ForEach(Browsers.installed) { b in
                    Button(b.name) { state.open(url, spaceID: spaceID, browser: b.bundleID) }
                }
            }
            Button("Copy Address") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(s, forType: .string)
            }
            if state.isPinned(s) {
                Button("Unpin") { if let p = state.store.library.pinned.first(where: { AppState.sameURL($0.url, s) }) { state.unpin(p.id) } }
            } else {
                Button("Pin to Top") { state.pin(node: node) }
            }
            Divider()
            Button("Rename…") { state.rename(node) }
            Button("Edit Address…") { state.editURL(node) }
        } else {
            Button("Open All Links") { state.openAll(in: node, spaceID: spaceID) }
            Button("Open in New Window") { state.openWindow(node, spaceID: spaceID) }
            Button("New Link Here…") { state.promptNewLink(spaceID: spaceID, folder: node.id) }
            Button("New Folder Here…") { state.promptNewFolder(spaceID: spaceID, parent: node.id) }
            Divider()
            Button("Rename…") { state.rename(node) }
            Menu("Icon") {
                Button("Folder") { state.change(node, "Change icon", \.symbol, to: nil) }
                ForEach(Self.symbols, id: \.self) { sym in
                    Button { state.change(node, "Change icon", \.symbol, to: sym) } label: { Label(sym, systemImage: sym) }
                }
            }
            Menu("Color") {
                Button(node.colorHex == nil ? "✓ Same as Space" : "Same as Space") { state.change(node, "Change color", \.colorHex, to: nil) }
                ForEach(SpaceMenu.colors, id: \.1) { name, hex in
                    Button(node.colorHex == hex ? "✓ \(name)" : name) { state.change(node, "Change color", \.colorHex, to: hex) }
                }
            }
        }
        let others = state.store.library.spaces.filter { $0.id != spaceID }
        if !others.isEmpty {
            Menu("Move to Space") {
                ForEach(others) { sp in Button(sp.name) { state.move(node.id, toSpace: sp.id) } }
            }
        }
        Divider()
        Button("Delete", role: .destructive) { state.delete(node) }
    }
}

struct SpaceMenu: View {
    @EnvironmentObject var state: AppState
    let space: Space

    static let colors: [(String, String)] = [
        ("Violet", "#7C5CFF"), ("Blue", "#2BA6FF"), ("Green", "#22C55E"), ("Amber", "#F59E0B"),
        ("Red", "#EF4444"), ("Pink", "#EC4899"), ("Teal", "#14B8A6"), ("Slate", "#64748B"),
    ]
    static let symbols = ["circle.grid.2x2", "house", "briefcase", "book", "graduationcap", "hammer",
                          "paintbrush", "gamecontroller", "cart", "heart", "star", "leaf", "airplane", "music.note"]

    var body: some View {
        Button("Rename Space…") { state.renameSpace(space.id) }
        Menu("Color") {
            ForEach(Self.colors, id: \.1) { name, hex in
                Button { state.updateSpace(space.id) { $0.colorHex = hex } } label: {
                    Text(space.colorHex == hex ? "✓ \(name)" : name)
                }
            }
        }
        Menu("Icon") {
            ForEach(Self.symbols, id: \.self) { sym in
                Button { state.updateSpace(space.id) { $0.symbol = sym } } label: { Label(sym, systemImage: sym) }
            }
        }
        Button(space.rules == nil ? "Switch Automatically…" : "✓ Switch Automatically…") { state.editSpaceRules(space.id) }
        Menu("Open Links In") {
            Button(space.browserBundleID == nil ? "✓ Default Browser" : "Default Browser") {
                state.updateSpace(space.id) { $0.browserBundleID = nil }
            }
            ForEach(Browsers.installed) { b in
                Button(space.browserBundleID == b.bundleID ? "✓ \(b.name)" : b.name) {
                    state.updateSpace(space.id) { $0.browserBundleID = b.bundleID }
                }
            }
        }
        Divider()
        let spaces = state.store.library.spaces
        let index = spaces.firstIndex { $0.id == space.id } ?? 0
        Button("Move Left") { state.moveSpace(space.id, by: -1) }.disabled(index == 0)
        Button("Move Right") { state.moveSpace(space.id, by: 1) }.disabled(index >= spaces.count - 1)
        Divider()
        Button("New Space…") { state.promptNewSpace() }
        Button("Delete Space…", role: .destructive) { state.deleteSpace(space.id) }
    }
}

struct LiveTabRow: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var tabs: LiveTabsModel
    @EnvironmentObject var obsidian: Obsidian
    let tab: LiveTab
    @EnvironmentObject var notion: Notion
    @AppStorage("compactRows") private var compact = false
    @Local private var hover = false

    var body: some View {
        HStack(spacing: 7) {
            Favicon(url: tab.url)
            Text(tab.displayTitle).lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 0)
            if !hover, let note = obsidian.notes(for: tab.url).first {
                Image(systemName: "note.text").font(.system(size: 10)).foregroundStyle(.secondary)
                    .help("Has a note in Obsidian: \(note.title)")
            }
            if hover {
                Button { tabs.close(tab) } label: {
                    Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).frame(width: 16, height: 16)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("Close tab")
            }
        }
        .font(.system(size: RowSize.font(compact)))
        .padding(.horizontal, 6)
        .frame(height: RowSize.height(compact))
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(tab.active ? Color.accentColor.opacity(0.16) : hover ? Color.primary.opacity(0.08) : .clear)
        )
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .onTapGesture { tabs.activate(tab) }
        .help(tab.url)
        .draggable(tab.url)
        .contextMenu {
            Button("Switch to Tab") { tabs.activate(tab) }
            if !state.isPinned(tab.url) { Button("Pin to Top") { state.pin(tab: tab) } }
            Button("Park Tab") { state.parking.park([tab]) }.disabled(!LiveTabsModel.isMovable(tab))
            if obsidian.isReady {
                let notes = obsidian.notes(for: tab.url)
                if notes.isEmpty {
                    Button("Note in Obsidian") { state.noteOn(tab: tab) }
                } else {
                    ForEach(notes) { n in Button("Open Note “\(n.title)”") { obsidian.open(n) } }
                }
            }
            if notion.isReady { Button("Save to Notion") { state.saveToNotion(tab: tab) } }
            Button("Save Window as Folder…") { state.saveWindow(tab) }
            Menu("Move to") {
                ForEach(Browsers.installed.filter { $0.bundleID != tab.browserID }) { b in
                    Button(b.name) { MoveTabs.run([tab], to: b.bundleID, tabs: tabs) }
                }
            }
            .disabled(!LiveTabsModel.isMovable(tab))
            Menu("Save to Space") {
                ForEach(state.store.library.spaces) { sp in Button(sp.name) { state.saveTab(tab, spaceID: sp.id) } }
            }
            Button("Copy Address") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(tab.url, forType: .string)
            }
            Divider()
            Button("Close Tab") { tabs.close(tab) }
        }
    }
}

// MARK: - Small components

struct SectionHeader: View {
    let title: String
    let count: Int
    @Binding var expanded: Bool

    var body: some View {
        Button { withAnimation(.easeOut(duration: 0.15)) { expanded.toggle() } } label: {
            HStack(spacing: 6) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 8, weight: .bold))
                    .rotationEffect(.degrees(expanded ? 90 : 0))
                Text(title.uppercased()).font(.system(size: 10, weight: .semibold)).tracking(0.5)
                Text("\(count)").font(.system(size: 10)).foregroundStyle(.tertiary)
                Spacer()
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct IconButton: View {
    let symbol: String
    let help: String
    let action: () -> Void
    @Local private var hover = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .frame(width: 26, height: 26)
                .background(RoundedRectangle(cornerRadius: 6).fill(hover ? Color.primary.opacity(0.08) : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .onHover { hover = $0 }
        .help(help)
    }
}

/// A connected app at the top of the sidebar, under its own icon: click for its main action, right-click for more.
struct ConnectedAppButton<Icon: View, Items: View>: View {
    let help: String
    @ViewBuilder let icon: Icon
    let action: () -> Void
    @ViewBuilder let menu: Items
    @Local private var hover = false

    var body: some View {
        Button(action: action) {
            icon
                .frame(width: 18, height: 18)
                .frame(width: 26, height: 26)
                .background(RoundedRectangle(cornerRadius: 6).fill(hover ? Color.primary.opacity(0.08) : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(help)
        .contextMenu { menu }
    }
}

struct ResizeHandle: View {
    @EnvironmentObject var state: AppState
    var body: some View {
        Color.clear
            .frame(width: 6)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .onHover { inside in if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() } }
            .gesture(DragGesture(minimumDistance: 1)
                .onChanged { _ in state.sidebar.resize(toPointerX: NSEvent.mouseLocation.x) }
                .onEnded { _ in state.sidebar.endResize() })
    }
}

struct Favicon: View {
    let url: String?
    var size: CGFloat = 16
    @Local private var image: NSImage?

    init(url: String?, size: CGFloat = 16) {
        self.url = url
        self.size = size
        _image = Local(wrappedValue: FaviconCache.shared.cached(FaviconCache.key(url)))
    }


    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().interpolation(.high)
            } else {
                Image(systemName: "globe").resizable().foregroundStyle(.secondary)
            }
        }
        .aspectRatio(contentMode: .fit)
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.19))
        .task(id: FaviconCache.key(url)) {
            let k = FaviconCache.key(url)
            guard !k.isEmpty else { return }
            if let img = await FaviconCache.shared.load(k) { image = img }
        }
    }
}

struct AppIcon: View {
    let bundleID: String
    var body: some View {
        if let img = Browsers.icon(bundleID) {
            Image(nsImage: img).resizable().aspectRatio(contentMode: .fit)
        } else {
            Image(systemName: "app")
        }
    }
}

struct VisualEffect: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .sidebar
    var shape = PanelShape(radius: 12)

    init(material: NSVisualEffectView.Material = .sidebar, radius: CGFloat = 12) {
        self.init(material: material, shape: PanelShape(radius: radius))
    }
    init(material: NSVisualEffectView.Material, shape: PanelShape) {
        self.material = material; self.shape = shape
    }

    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.blendingMode = .behindWindow
        v.state = .active
        updateNSView(v, context: context)
        return v
    }

    func updateNSView(_ v: NSVisualEffectView, context: Context) {
        if v.material != material { v.material = material }
        if context.coordinator.shape != shape {
            context.coordinator.shape = shape
            v.maskImage = shape.mask
        }
    }

    final class Coordinator { var shape: PanelShape? }
    func makeCoordinator() -> Coordinator { Coordinator() }
}

extension Color {
    init(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("#") { s.removeFirst() }
        let v = UInt64(s, radix: 16) ?? 0x7C5CFF
        self.init(.sRGB,
                  red: Double((v >> 16) & 0xFF) / 255,
                  green: Double((v >> 8) & 0xFF) / 255,
                  blue: Double(v & 0xFF) / 255)
    }
}

// MARK: - Pinned pages

/// Arc-style favourites: a grid of page tiles at the top, the same in every space.
/// Click switches to the page's tab when it is open (or opens it); drag to reorder; drop links or tabs to pin.
struct PinnedGrid: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var store: Store
    @EnvironmentObject var tabs: LiveTabsModel
    @Local private var dropTarget = false

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 4)

    var body: some View {
        let pins = store.library.pinned
        Group {
            if pins.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "pin")
                    Text("Drop pages here to pin them")
                }
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
                .frame(height: 40)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                        .foregroundStyle(dropTarget ? Color.accentColor : Color.primary.opacity(0.18))
                )
            } else {
                LazyVGrid(columns: columns, spacing: 6) {
                    ForEach(pins) { PinnedTile(node: $0) }
                }
                .padding(2)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(dropTarget ? Color.accentColor.opacity(0.12) : .clear)
                )
            }
        }
        .padding(.horizontal, 10)
        .padding(.top, 2)
        .padding(.bottom, 6)
        .contentShape(Rectangle())
        .acceptsDrops { drop in
            state.handlePinDrop(drop, before: nil)
        } isTargeted: { dropTarget = $0 }
    }
}

struct PinnedTile: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var tabs: LiveTabsModel
    @EnvironmentObject var status: PinStatus
    let node: Node
    @Local private var hover = false
    @Local private var dropTarget = false

    /// Services on the local network always show green / red; public sites only show red when down.
    @ViewBuilder private var healthDot: some View {
        let h = status.health[node.id] ?? .unknown
        let local = LocalTrustDelegate.isPrivate(URL(string: node.url ?? "")?.host ?? "")
        if h == .down || (h == .up && local) {
            Circle()
                .fill(h == .up ? Color.green : Color.red)
                .frame(width: 6, height: 6)
                .overlay(Circle().strokeBorder(Color.black.opacity(0.25), lineWidth: 0.5))
                .padding(5)
                .help(h == .up ? "Responding" : "Not responding")
        }
    }

    var body: some View {
        let open = state.tab(for: node)
        let active = open?.active == true && open?.browserID == state.attachedBrowserID
        ZStack(alignment: .bottom) {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(active ? 0.2 : hover ? 0.14 : 0.08))
            Favicon(url: node.url, size: 20)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            if open != nil && !active {
                Circle().fill(Color.primary.opacity(0.5)).frame(width: 4, height: 4).padding(.bottom, 4)
            }
        }
        .frame(height: 44)
        .overlay(alignment: .topLeading) { healthDot }
        .overlay(alignment: .topTrailing) {
            if let n = open.flatMap({ PinStatus.badge(fromTitle: $0.title) }) {
                Text(n > 99 ? "99+" : "\(n)")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 4)
                    .frame(minWidth: 15, minHeight: 15)
                    .background(Capsule().fill(Color.red))
                    .offset(x: 3, y: -3)
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(dropTarget ? Color.accentColor : active ? Color.accentColor.opacity(0.6) : .clear, lineWidth: 1.5)
        )
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .onHover { hover = $0; state.preview.hover(node, inside: $0) }
        .onTapGesture { state.preview.hide(); state.openPinned(node) }
        .help("\(node.name)\n\(node.url ?? "")")
        .draggable(DragID.pin(node.id))
        .acceptsDrops { drop in
            state.handlePinDrop(drop, before: node.id)
        } isTargeted: { dropTarget = $0 }
        .contextMenu {
            if let h = status.health[node.id], h != .unknown {
                Text(h == .up ? "Service is responding" : "Service is not responding")
                Divider()
            }
            Button(open == nil ? "Open" : "Switch to Tab") { state.openPinned(node) }
            if let s = node.url, let url = URL(string: s) {
                Button("Open in New Tab") { state.open(url, browser: state.attachedBrowserID) }
                Menu("Open In") {
                    ForEach(Browsers.installed) { b in Button(b.name) { state.open(url, browser: b.bundleID) } }
                }
                Button("Copy Address") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(s, forType: .string)
                }
                Menu("Save to Space") {
                    ForEach(state.store.library.spaces) { sp in Button(sp.name) { state.addLink(url, name: node.name, spaceID: sp.id) } }
                }
            }
            Divider()
            Button("Rename…") { state.renamePinned(node) }
            Button("Edit Address…") { state.editPinnedURL(node) }
            Divider()
            Button("Unpin", role: .destructive) { state.unpin(node.id) }
        }
    }
}

// MARK: - Web search

/// Small search box under the pinned pages: ↩ searches the web (Settings › Search URL) or opens the
/// address typed, in the browser the sidebar is attached to. While typing it suggests pinned pages,
/// open tabs and saved links, then the search engine's suggestions; ↑↓ pick one. Esc clears it.
struct WebSearchField: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var obsidian: Obsidian
    @StateObject private var suggest = SuggestModel()
    @Local private var text = ""
    @FocusState private var focused: Bool

    private var looksLikeAddress: Bool {
        let t = text.trimmingCharacters(in: .whitespaces)
        return !t.contains(" ") && Browsers.normalizedURL(t) != nil
    }

    var body: some View {
        VStack(spacing: 2) {
            field
            if !text.isEmpty && !suggest.items.isEmpty {
                VStack(spacing: 1) {
                    ForEach(Array(suggest.items.enumerated()), id: \.element.id) { i, item in
                        SuggestionRow(item: item, selected: suggest.selection == i)
                            .onTapGesture { choose(item) }
                            .onHover { if $0 { suggest.selection = i } }
                    }
                }
                .padding(3)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.05))
                )
            }
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 6)
        .onChange(of: text) { _, t in suggest.update(t, state: state) }
        .onChange(of: obsidian.notes) { _, _ in if !text.isEmpty { suggest.update(text, state: state) } }
        .onAppear {
            // Development: `--search <text>` starts with the box filled in.
            let args = CommandLine.arguments
            if let i = args.firstIndex(of: "--search"), i + 1 < args.count, text.isEmpty { text = args[i + 1] }
        }
    }

    private var field: some View {
        HStack(spacing: 6) {
            Image(systemName: looksLikeAddress ? "globe" : "magnifyingglass")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 14)
            TextField("Search or enter address", text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .focused($focused)
                .onSubmit(submit)
                .onExitCommand { clear() }
                .onKeyPress(.downArrow) { suggest.move(1); return .handled }
                .onKeyPress(.upArrow) { suggest.move(-1); return .handled }
            if !text.isEmpty {
                Button { clear() } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 11))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.tertiary)
                .help("Clear")
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 28)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(focused ? 0.1 : 0.06))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(focused ? Color.accentColor.opacity(0.6) : .clear, lineWidth: 1)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            state.sidebar.panel.makeKey()
            focused = true
        }
    }

    private func clear() {
        text = ""
        suggest.clear()
        focused = false
    }

    private func submit() {
        if let i = suggest.selection, suggest.items.indices.contains(i) { choose(suggest.items[i]); return }
        let q = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        let url = looksLikeAddress ? Browsers.normalizedURL(q) : Prefs.webSearchURL(q)
        guard let url else { return }
        state.open(url, browser: state.attachedBrowserID)
        clear()
    }

    private func choose(_ item: Suggestion) {
        switch item.kind {
        case .pinned(let n): state.openPinned(n)
        case .tab(let t): state.tabs.activate(t)
        case .parked(let p): state.parking.reopen(p)
        case .note(let n): state.obsidian.open(n)
        case .notion(let n): state.notion.open(n.url)
        case .clip(let c): state.copyClip(c.text)
        case .link(let n):
            if let s = n.url, let u = URL(string: s) { state.open(u, browser: state.attachedBrowserID) }
        case .web(let phrase):
            if let u = Prefs.webSearchURL(phrase) { state.open(u, browser: state.attachedBrowserID) }
        }
        clear()
    }
}

struct SuggestionRow: View {
    let item: Suggestion
    let selected: Bool

    var body: some View {
        HStack(spacing: 7) {
            if let symbol = item.symbol {
                Image(systemName: symbol)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 14, height: 14)
            } else if case .web = item.kind {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 14, height: 14)
            } else {
                Favicon(url: item.url, size: 14)
            }
            Text(item.title).lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 4)
            if let badge = item.badge {
                Text(badge)
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .background(Capsule().fill(Color.primary.opacity(0.08)))
            }
        }
        .font(.system(size: 12))
        .padding(.horizontal, 6)
        .frame(height: 24)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(selected ? Color.accentColor.opacity(0.25) : .clear)
        )
        .contentShape(Rectangle())
    }
}

// MARK: - Moving tabs between browsers

enum MoveTabs {
    static func run(_ list: [LiveTab], to bundleID: String, tabs: LiveTabsModel) {
        let skipped = list.filter { !LiveTabsModel.isMovable($0) }.count
        tabs.move(list, to: bundleID) { moved in
            guard moved > 0 else {
                Toast.show(skipped > 0 ? "These tabs can't be moved" : "Couldn't open them in \(Browsers.name(bundleID))",
                           symbol: "exclamationmark.circle")
                return
            }
            var text = "Moved \(moved) tab\(moved == 1 ? "" : "s") to \(Browsers.name(bundleID))"
            if skipped > 0 { text += " (\(skipped) left: browser pages)" }
            Toast.show(text, symbol: "arrow.right.square")
        }
    }
}

/// Browser name above its tabs: drop a tab from another browser here to move it; right-click to move them all.
struct BrowserGroupHeader: View {
    @EnvironmentObject var tabs: LiveTabsModel
    let group: LiveTabsModel.Group
    @Local private var dropTarget = false

    var body: some View {
        HStack(spacing: 6) {
            AppIcon(bundleID: group.browser.bundleID).frame(width: 14, height: 14)
            Text(group.browser.name).font(.caption).foregroundStyle(dropTarget ? Color.accentColor : .secondary)
            Spacer()
            if dropTarget {
                Text("Move here").font(.caption2).foregroundStyle(Color.accentColor)
            }
        }
        .padding(.horizontal, 6).padding(.vertical, 3)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(dropTarget ? Color.accentColor.opacity(0.15) : .clear)
        )
        .padding(.top, 2)
        .contentShape(Rectangle())
        .acceptsDrops { drop in
            // Tab rows are dragged as their address: move the matching tab(s) from other browsers.
            var picked: [LiveTab] = []
            for u in drop.items {
                if let t = tabs.tabs.first(where: { $0.url == u && $0.browserID != group.id && !picked.contains($0) }) { picked.append(t) }
            }
            guard !picked.isEmpty else { return false }
            MoveTabs.run(picked, to: group.id, tabs: tabs)
            return true
        } isTargeted: { dropTarget = $0 }
        .contextMenu {
            Menu("Move All Tabs to") {
                ForEach(Browsers.installed.filter { $0.bundleID != group.id }) { b in
                    Button(b.name) { MoveTabs.run(group.tabs, to: b.bundleID, tabs: tabs) }
                }
            }
        }
    }
}
