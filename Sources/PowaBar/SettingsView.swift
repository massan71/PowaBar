import SwiftUI
import ServiceManagement

struct SettingsView: View {
    var body: some View {
        TabView {
            GeneralSettings().tabItem { Label("General", systemImage: "gearshape") }
            SpacesTabsSettings().tabItem { Label("Spaces & Tabs", systemImage: "square.stack.3d.up") }
            ObsidianSettings(obsidian: AppState.shared.obsidian).tabItem { Label("Obsidian", systemImage: "note.text") }
            NotionSettings(notion: AppState.shared.notion).tabItem { Label("Notion", systemImage: "doc.text") }
            AISettings().tabItem { Label("AI & MCP", systemImage: "sparkles") }
            BackupSettings(backup: AppState.shared.backup).tabItem { Label("Backup", systemImage: "icloud") }
            ShortcutsSettings().tabItem { Label("Shortcuts", systemImage: "keyboard") }
        }
        .frame(width: 600, height: 620)
    }
}

private struct GeneralSettings: View {
    @AppStorage("side") private var side = "left"
    @AppStorage("attachMode") private var attachMode = true
    @AppStorage("attachBrowser") private var attachBrowser = ""
    @AppStorage("attachSticky") private var attachSticky = true
    @AppStorage("attachMakeRoom") private var attachMakeRoom = true
    @Local private var axTrusted = BrowserAttach.isTrusted
    @AppStorage("matchBrowserColor") private var matchBrowserColor = true
    @Local private var screenTrusted = CGPreflightScreenCaptureAccess()
    @AppStorage("width") private var width = 300.0
    @AppStorage("edgeTrigger") private var edgeTrigger = true
    @AppStorage("edgeDelay") private var edgeDelay = 0.15
    @AppStorage("autoHide") private var autoHide = true
    @AppStorage("hideOnOutsideClick") private var hideOnOutsideClick = true
    @AppStorage("liveTabs") private var liveTabs = true
    @AppStorage("defaultBrowser") private var defaultBrowser = ""
    @AppStorage("searchURL") private var searchURL = "https://www.google.com/search?q=%s"
    @AppStorage("searchSuggestions") private var searchSuggestions = true
    @AppStorage("compactRows") private var compactRows = false
    @AppStorage("clipsShown") private var clipsShown = true
    @AppStorage("clipHistory") private var clipHistory = false
    @AppStorage("clipsInBackup") private var clipsInBackup = true
    @AppStorage("updateCheck") private var updateCheck = true
    @ObservedObject private var updates = AppState.shared.updates
    @Local private var launchAtLogin = SMAppService.mainApp.status == .enabled

    var body: some View {
        Form {
            Section(header: SectionLabel("Browser window", "macwindow")) {
                Toggle("Attach to the browser window, like Arc", isOn: $attachMode)
                if attachMode {
                    Picker("Attach to", selection: $attachBrowser) {
                        Text("Any browser").tag("")
                        ForEach(Browsers.installed) { b in Text(b.name).tag(b.bundleID) }
                    }
                    Toggle("Stay beside the browser when another app is in front", isOn: $attachSticky)
                    Toggle("Move the window so the sidebar never covers the page", isOn: $attachMakeRoom)
                    LabeledContent("Accessibility access") {
                        if axTrusted {
                            Label("Allowed", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                        } else {
                            Button("Allow…") { BrowserAttach.requestAccessibility(); BrowserAttach.openAccessibilitySettings() }
                            Button("Check Again") { axTrusted = BrowserAttach.isTrusted }
                        }
                    }
                    Toggle("Match the colour of the browser's toolbar", isOn: $matchBrowserColor)
                    if matchBrowserColor {
                        LabeledContent("Screen Recording access") {
                            if screenTrusted {
                                Label("Allowed", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                            } else {
                                Button("Allow…") { _ = CGRequestScreenCaptureAccess(); ToolbarColor.openSettings() }
                                Button("Check Again") { screenTrusted = CGPreflightScreenCaptureAccess() }
                            }
                        }
                    }
                    Text("The sidebar shows up next to the browser window in front and hides when you switch to another app. ⌘⇧Space puts it away and gives the space back to the page. Moving the browser window needs Accessibility access; without it the sidebar overlaps the window. Matching the toolbar colour reads a thin strip at the top of the browser window, which macOS files under Screen Recording; without it the sidebar uses the system material.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Section(header: SectionLabel("Sidebar", "sidebar.left")) {
                Picker("Side", selection: $side) {
                    Text("Left").tag("left")
                    Text("Right").tag("right")
                }
                .pickerStyle(.segmented)
                LabeledContent("Width") {
                    Slider(value: $width, in: 220...560)
                    Text("\(Int(width)) pt").monospacedDigit().frame(width: 52, alignment: .trailing)
                }
                Toggle(attachMode ? "When put away, show it when the pointer touches the screen edge" : "Show when the pointer touches the screen edge", isOn: $edgeTrigger)
                if edgeTrigger {
                    LabeledContent("Edge delay") {
                        Slider(value: $edgeDelay, in: 0...1)
                        Text(String(format: "%.2f s", edgeDelay)).monospacedDigit().frame(width: 52, alignment: .trailing)
                    }
                    Toggle("Hide again when the pointer leaves", isOn: $autoHide)
                }
                Toggle("Hide when clicking in another app", isOn: $hideOnOutsideClick)
                Toggle("Compact rows", isOn: $compactRows)
            }
            Section(header: SectionLabel("Clips", "doc.on.clipboard")) {
                Toggle("Show clips in the sidebar", isOn: $clipsShown)
                if clipsShown {
                    Toggle("Also list what I copied lately", isOn: $clipHistory)
                    Text("Lists the last \(ClipHistory.limit) texts copied in any app, until PowaBar quits; nothing is written to disk. Password managers that mark what they copy as secret are left out, but a password copied from anywhere else would be listed.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Toggle("Include clips in backups", isOn: $clipsInBackup)
                Text("Clips are kept on this Mac in clips.json, beside the library file. Claude can read them if you connect the MCP server; the list of copied texts is never shared.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section(header: SectionLabel("Browsers", "globe")) {
                Picker("Open links in", selection: $defaultBrowser) {
                    Text("System default").tag("")
                    ForEach(Browsers.installed) { b in Text(b.name).tag(b.bundleID) }
                }
                Toggle("Show open tabs (Safari and Chromium browsers)", isOn: $liveTabs)
                Text("Open tabs are read with AppleScript; macOS asks once per browser for Automation access. Firefox-based browsers can't be read this way yet.")
                    .font(.caption).foregroundStyle(.secondary)
                TextField("Web search URL (%s = query)", text: $searchURL)
                Toggle("Suggestions from the search engine while typing", isOn: $searchSuggestions)
                Text("The search box under the pinned pages suggests your own pages first. With this on, what you type there is also sent to the search engine (Google, Bing, DuckDuckGo or Brave, matching the search URL; Google otherwise) to get suggestions.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section(header: SectionLabel("System", "gearshape.2")) {
                Toggle("Tell me when there is a new version", isOn: $updateCheck)
                LabeledContent("Version \(UpdateCheck.current)") {
                    Text(updates.status).foregroundStyle(.secondary)
                    Button("Check Now") { updates.check(byHand: true) }
                }
                if let r = updates.available {
                    LabeledContent(UpdateCheck.usesHomebrew ? "Update in Terminal" : "Download") {
                        if UpdateCheck.usesHomebrew { Text(UpdateCheck.brewCommand).font(.system(.caption, design: .monospaced)).textSelection(.enabled) }
                        Button("See What's New") { NSWorkspace.shared.open(r.page) }
                    }
                }
                Toggle("Launch at login", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, on in
                        do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } }
                        catch { launchAtLogin = SMAppService.mainApp.status == .enabled }
                    }
                LabeledContent("Library file") {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([Store.shared.fileURL]) }
                }
                Text("Your spaces, folders and links are one readable JSON file. Sync it with Git, Syncthing or any cloud folder; changes made outside the app appear live.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

private struct AISettings: View {
    @AppStorage("aiModel") private var model = "claude-opus-5-5"
    @AppStorage("aiShareCurrentPage") private var shareCurrentPage = true
    @Local private var key = ""
    @Local private var hasKey = Keychain.get(ClaudeClient.keyAccount) != nil
    @Local private var copied = false

    private var mcpCommand: String {
        let exe = Bundle.main.executablePath ?? "/Applications/PowaBar.app/Contents/MacOS/PowaBar"
        return "claude mcp add -s user powabar -- \"\(exe)\" --mcp"
    }

    var body: some View {
        Form {
            Section(header: SectionLabel("Ask Claude (command panel, ⌃↩)", "sparkles")) {
                if hasKey {
                    LabeledContent("API key") {
                        Text("Saved in Keychain").foregroundStyle(.secondary)
                        Button("Remove") { Keychain.set(ClaudeClient.keyAccount, nil); hasKey = false }
                    }
                } else {
                    SecureField("Anthropic API key (sk-ant-…)", text: $key)
                    Button("Save Key") {
                        Keychain.set(ClaudeClient.keyAccount, key.trimmingCharacters(in: .whitespacesAndNewlines))
                        key = ""
                        hasKey = Keychain.get(ClaudeClient.keyAccount) != nil
                    }
                    .disabled(key.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                Picker("Model", selection: $model) {
                    Text("Claude Opus 5.5").tag("claude-opus-5-5")
                    Text("Claude Sonnet 5.5").tag("claude-sonnet-5-5")
                    Text("Claude Haiku 5.5").tag("claude-haiku-5-5")
                }
                Toggle("Tell Claude which page is open in the browser", isOn: $shareCurrentPage)
                Text("Questions go straight from this Mac to the Anthropic API with your key. Nothing else is sent.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section(header: SectionLabel("MCP server (let Claude manage your sidebar)", "server.rack")) {
                Text("PowaBar includes an MCP server, so Claude Code, Claude Desktop or any MCP client can search, add, organize and open your links and read your open tabs.")
                    .font(.callout)
                Text(mcpCommand)
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.06)))
                Button(copied ? "Copied" : "Copy Command for Claude Code") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(mcpCommand, forType: .string)
                    copied = true
                }
                Text("For Claude Desktop, add a server with this program path and the argument --mcp.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

private struct ShortcutsSettings: View {
    var body: some View {
        Form {
            Section(header: SectionLabel("Global shortcuts", "keyboard")) {
                ForEach(Shortcuts.all, id: \.keys) { s in
                    LabeledContent(s.action) { Text(s.keys).font(.system(.body, design: .monospaced)) }
                }
            }
            Section(header: SectionLabel("Command panel", "command")) {
                LabeledContent("Open selected") { Text("↩") }
                LabeledContent("Search the web") { Text("⇧↩") }
                LabeledContent("Ask Claude") { Text("⌃↩") }
                LabeledContent("Back / close") { Text("esc") }
            }
            Section(header: SectionLabel("Sidebar", "sidebar.left")) {
                LabeledContent("Undo") { Text("⌘Z") }
                LabeledContent("Select several") { Text("⌘-click, ⇧-click") }
                LabeledContent("Delete the selection") { Text("⌫") }
                LabeledContent("Move items") { Text("Drag onto a folder or a space") }
                LabeledContent("Save a tab or link") { Text("Drag it into the sidebar") }
            }
        }
        .formStyle(.grouped)
    }
}

private struct BackupSettings: View {
    @ObservedObject var backup: BackupManager
    @AppStorage("backupEnabled") private var enabled = true

    private static let dateFormat: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        return f
    }()

    var body: some View {
        Form {
            Section(header: SectionLabel("iCloud backup", "icloud")) {
                Toggle("Back up bookmarks and settings automatically", isOn: $enabled)
                LabeledContent("Location") {
                    HStack {
                        Text(BackupManager.iCloudDrive != nil ? "iCloud Drive › PowaBar › Backups" : "On this Mac (iCloud Drive is off)")
                            .foregroundStyle(.secondary)
                        Button("Show in Finder") { backup.revealInFinder() }
                    }
                }
                LabeledContent("Last backup") {
                    HStack {
                        Text(backup.lastBackup.map { Self.dateFormat.string(from: $0) } ?? "Never").foregroundStyle(.secondary)
                        Button("Back Up Now") { backup.backUp(force: true) }
                    }
                }
                if let err = backup.lastError {
                    Label(err, systemImage: "exclamationmark.triangle").foregroundStyle(.orange).font(.caption)
                }
                Text("A backup is made a couple of minutes after you change your bookmarks, and at least once a day. It holds your spaces, folders, links, pinned pages and clips (unless turned off in General), plus settings such as the search engine, browsers and AI model. Sidebar width and side stay on each Mac; the Claude and Notion keys are never included. Each Mac keeps its newest \(BackupManager.keep) backups.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section(header: SectionLabel("Restore", "clock.arrow.circlepath")) {
                if backup.entries.isEmpty {
                    Text("No backups yet.").foregroundStyle(.secondary)
                } else {
                    ForEach(backup.entries) { e in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(Self.dateFormat.string(from: e.date))
                                Text("\(e.device) · \(e.summary)").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Restore…") { backup.restore(e.url) }
                        }
                    }
                }
                HStack {
                    Button("Restore from File…") { backup.restoreFromFile() }
                    Button("Refresh") { backup.refresh() }
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { backup.refresh() }
    }
}

/// Section title with an icon.
struct SectionLabel: View {
    let title: String
    let symbol: String
    init(_ title: String, _ symbol: String) { self.title = title; self.symbol = symbol }
    var body: some View {
        Label { Text(title) } icon: { Image(systemName: symbol).foregroundStyle(Color.accentColor) }
    }
}

private struct SpacesTabsSettings: View {
    @EnvironmentObject var state: AppState
    @AppStorage("contextSpaces") private var contextSpaces = true
    @AppStorage("parking") private var parking = false
    @AppStorage("parkAfterHours") private var parkAfterHours = 72.0
    @AppStorage("parkKeepDays") private var parkKeepDays = 30.0
    @AppStorage("parkNotify") private var parkNotify = true
    @AppStorage("parkExclude") private var parkExclude = ""
    @AppStorage("pinPreview") private var pinPreview = true
    @AppStorage("liveTabs") private var liveTabs = true
    @Local private var parkedNow: Int?

    var body: some View {
        let spaces = state.store.library.spaces
        Form {
            Section(header: SectionLabel("Automatic spaces", "location.circle")) {
                Toggle("Switch space by itself (network, display, time)", isOn: $contextSpaces)
                ForEach(spaces) { sp in
                    LabeledContent {
                        Button(sp.rules == nil ? "Set Up…" : "Edit…") { state.editSpaceRules(sp.id) }
                    } label: {
                        Label {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(sp.name)
                                Text(Self.summary(sp.rules)).font(.caption).foregroundStyle(.secondary)
                            }
                        } icon: { Image(systemName: sp.symbol).foregroundStyle(Color(hex: sp.colorHex)) }
                    }
                }
                Text("For example Home on your home network, Work on weekdays from 9 to 6 or when the office display is connected. Picking a space by hand still works: PowaBar switches again only when the situation changes.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section(header: SectionLabel("Tab Parking", "parkingsign.circle")) {
                Toggle("Park tabs I'm not using", isOn: $parking)
                    .onChange(of: parking) { _, on in if on { TabParking.enabledSince = Date() } }
                if parking {
                    if !liveTabs {
                        Label("Needs “Show open tabs” in General.", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange).font(.caption)
                    }
                    Picker("Park after", selection: $parkAfterHours) {
                        Text("12 hours").tag(12.0)
                        Text("1 day").tag(24.0)
                        Text("3 days").tag(72.0)
                        Text("1 week").tag(168.0)
                        Text("2 weeks").tag(336.0)
                    }
                    Picker("Keep parked tabs for", selection: $parkKeepDays) {
                        Text("1 week").tag(7.0)
                        Text("1 month").tag(30.0)
                        Text("3 months").tag(90.0)
                    }
                    Toggle("Tell me when tabs are parked", isOn: $parkNotify)
                    LabeledContent("Never park") {
                        TextField("", text: $parkExclude, prompt: Text("mail.google.com, youtube.com"))
                            .textFieldStyle(.roundedBorder)
                    }
                    LabeledContent("Parked now") {
                        HStack {
                            Text("\(state.store.library.parked.count) tabs").foregroundStyle(.secondary)
                            Button("Park Now") { state.parking.parkNow { parkedNow = $0 } }
                            Button("Empty List") { state.parking.clear() }.disabled(state.store.library.parked.isEmpty)
                        }
                    }
                    if let n = parkedNow { Text(n == 0 ? "No tabs to park yet." : "Parked \(n) tabs.").font(.caption).foregroundStyle(.secondary) }
                }
                Text("Tabs you haven't looked at for a while close by themselves, in every browser, and wait in the sidebar's Parked list: click one to reopen it, or save or pin it. Pinned pages, the tab in front of each window and sites you exclude are never parked. Time counts from when you turn this on.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section(header: SectionLabel("Pinned pages", "pin")) {
                Toggle("Preview a pinned page when the pointer rests on it", isOn: $pinPreview)
                    .onChange(of: pinPreview) { _, on in if !on { state.preview.hide() } }
                Text("The live page appears beside the sidebar; move the pointer into it to scroll or sign in. Click Open to go to it in the browser.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    static func summary(_ r: SpaceRules?) -> String {
        guard let r, !r.isEmpty else { return "Only by hand" }
        var parts: [String] = []
        if !r.networks.isEmpty { parts.append(r.networks.map(\.name).joined(separator: " or ")) }
        if !r.displays.isEmpty { parts.append(r.displays.joined(separator: " or ")) }
        if !r.days.isEmpty {
            let names = DateFormatter().shortStandaloneWeekdaySymbols ?? []
            parts.append(r.days.compactMap { names.indices.contains($0 - 1) ? names[$0 - 1] : nil }.joined(separator: " "))
        }
        if let f = r.fromMinute, let t = r.toMinute {
            parts.append(String(format: "%02d:%02d–%02d:%02d", f / 60, f % 60, t / 60, t % 60))
        }
        return parts.joined(separator: " · ")
    }
}

private struct NotionSettings: View {
    @ObservedObject var notion: Notion
    @AppStorage("notionSearch") private var search = true
    @AppStorage("notionOpen") private var openAfter = false
    @Local private var key = ""
    @Local private var busy = false
    @Local private var error: String?
    @Local private var places: [NotionItem] = []
    @Local private var find = ""

    var body: some View {
        Form {
            Section(header: SectionLabel("Connection", "link")) {
                if notion.isConnected {
                    LabeledContent("Notion key") {
                        Text("Saved in Keychain").foregroundStyle(.secondary)
                        Button("Disconnect") { notion.disconnect(); places = [] }
                    }
                } else {
                    SecureField("Notion key", text: $key)
                    HStack {
                        Button("Connect") { connect() }.disabled(busy || key.trimmingCharacters(in: .whitespaces).isEmpty)
                        Button("Make a Key in Notion…") { NSWorkspace.shared.open(URL(string: "https://www.notion.so/profile/integrations")!) }
                        if busy { ProgressView().controlSize(.small) }
                    }
                    Text("In Notion, create an internal integration and copy its secret here. Then connect it to the pages PowaBar may use: open a page, ••• › Connections. PowaBar sees only those pages and what is inside them.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if let error { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange).font(.caption) }
            }
            if notion.isConnected {
                Section(header: SectionLabel("Save pages", "square.and.arrow.up")) {
                    LabeledContent("Save in") { Text(notion.target?.title ?? "Not chosen yet").foregroundStyle(.secondary) }
                    HStack {
                        TextField("Find a database or page", text: $find).onSubmit { load() }
                        Button("Find") { load() }.disabled(busy)
                    }
                    ForEach(places) { p in
                        HStack {
                            Image(systemName: p.isDatabase ? "tablecells" : "doc.text").foregroundStyle(.secondary)
                            Text(p.title).lineLimit(1)
                            Spacer()
                            if notion.target?.id == p.id { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
                            else { Button("Choose") { notion.target = .init(id: p.id, title: p.title, isDatabase: p.isDatabase) } }
                        }
                    }
                    Toggle("Open the new page in Notion", isOn: $openAfter)
                    Text("⌘⌃M, the Notion icon at the top of the sidebar or a tab's menu save the page in front as a new Notion page, with its address and the text you selected. In a database, the address goes in its first URL column. Clips can be sent too, from their menu.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section(header: SectionLabel("Search", "magnifyingglass")) {
                    Toggle("Find Notion pages from the sidebar's search box and the command panel", isOn: $search)
                    Text("With this on, what you type in them is also sent to Notion.").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { if notion.isConnected && places.isEmpty { load() } }
    }

    private func connect() {
        let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
        run { try await notion.connect(k); key = ""; places = try await notion.search("") }
    }

    private func load() {
        run {
            // Databases first: they are the usual place for saved pages.
            places = try await notion.search(find).sorted { $0.isDatabase && !$1.isDatabase }
            if places.isEmpty { error = find.isEmpty ? "Your key has no pages yet. In Notion, open a page, ••• › Connections, and add it." : "Nothing found." }
        }
    }

    private func run(_ f: @escaping @MainActor () async throws -> Void) {
        busy = true
        error = nil
        Task { @MainActor in
            do { try await f() } catch { self.error = error.localizedDescription }
            busy = false
        }
    }
}

private struct ObsidianSettings: View {
    @ObservedObject var obsidian: Obsidian
    @AppStorage("obsidian") private var enabled = true
    @AppStorage("obsidianVault") private var vaultPath = ""
    @AppStorage("obsidianFolder") private var folder = "Web"
    @AppStorage("obsidianOpen") private var openAfter = true
    @AppStorage("obsidianQuote") private var quote = true
    @AppStorage("obsidianSearch") private var search = true
    @Local private var axTrusted = BrowserAttach.isTrusted

    private var known: [URL] { Obsidian.knownVaults() }

    var body: some View {
        Form {
            Section(header: SectionLabel("Vault", "books.vertical")) {
                Toggle("Use Obsidian", isOn: $enabled)
                if enabled {
                    Picker("Vault", selection: $vaultPath) {
                        Text(known.first.map { "Open in Obsidian (\($0.lastPathComponent))" } ?? "Open in Obsidian (none found)").tag("")
                        ForEach(known, id: \.path) { v in Text(v.lastPathComponent).tag(v.path) }
                        if !vaultPath.isEmpty && !known.contains(where: { $0.path == vaultPath }) {
                            Text((vaultPath as NSString).lastPathComponent).tag(vaultPath)
                        }
                    }
                    LabeledContent("Folder") {
                        HStack {
                            Text(obsidian.vault?.path ?? "No vault").foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                            Button("Choose…") { choose() }
                        }
                    }
                    LabeledContent("Notes") {
                        let linked = obsidian.notes.filter { !$0.urls.isEmpty }.count
                        Text(obsidian.vault == nil ? "–" : "\(obsidian.notes.count) notes, \(linked) about a web page").foregroundStyle(.secondary)
                    }
                }
            }
            if enabled {
                Section(header: SectionLabel("Page notes", "square.and.pencil")) {
                    LabeledContent("New notes go in") {
                        TextField("", text: $folder, prompt: Text("Vault root"))
                            .textFieldStyle(.roundedBorder).frame(width: 180)
                    }
                    Toggle("Quote the text selected on the page", isOn: $quote)
                    if quote && !axTrusted {
                        LabeledContent("Accessibility access") {
                            Button("Allow…") { BrowserAttach.requestAccessibility(); BrowserAttach.openAccessibilitySettings() }
                            Button("Check Again") { axTrusted = BrowserAttach.isTrusted }
                        }
                    }
                    Toggle("Open the note in Obsidian", isOn: $openAfter)
                    Text("⌘⌃N, the Obsidian icon at the top of the sidebar or a tab's menu make a note about the page, with its address in the frontmatter (source:, like Obsidian Web Clipper). If the page already has a note, the selected text is added to it. Pages with a note show it under the search box, and their tabs get a note mark. The selected text is copied with ⌘C and the clipboard is put back.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section(header: SectionLabel("Search", "magnifyingglass")) {
                    Toggle("Find notes from the sidebar's search box and the command panel", isOn: $search)
                }
            }
        }
        .formStyle(.grouped)
    }

    private func choose() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.prompt = "Use as Vault"
        p.message = "Choose your Obsidian vault folder"
        if let v = obsidian.vault { p.directoryURL = v }
        NSApp.activate()
        if p.runModal() == .OK, let u = p.url { vaultPath = u.path }
    }
}
