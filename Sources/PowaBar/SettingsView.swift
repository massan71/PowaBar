import SwiftUI
import ServiceManagement

struct SettingsView: View {
    var body: some View {
        TabView {
            GeneralSettings().tabItem { Label("General", systemImage: "gearshape") }
            AISettings().tabItem { Label("AI & MCP", systemImage: "sparkles") }
            BackupSettings(backup: AppState.shared.backup).tabItem { Label("Backup", systemImage: "icloud") }
            ShortcutsSettings().tabItem { Label("Shortcuts", systemImage: "keyboard") }
        }
        .frame(width: 560, height: 600)
    }
}

private struct GeneralSettings: View {
    @AppStorage("side") private var side = "left"
    @AppStorage("attachMode") private var attachMode = true
    @AppStorage("attachBrowser") private var attachBrowser = ""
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
    @Local private var launchAtLogin = SMAppService.mainApp.status == .enabled

    var body: some View {
        Form {
            Section("Browser window") {
                Toggle("Attach to the browser window, like Arc", isOn: $attachMode)
                if attachMode {
                    Picker("Attach to", selection: $attachBrowser) {
                        Text("Any browser").tag("")
                        ForEach(Browsers.installed) { b in Text(b.name).tag(b.bundleID) }
                    }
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
            Section("Sidebar") {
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
            }
            Section("Browsers") {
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
            Section("System") {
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
            Section("Ask Claude (command panel, ⌃↩)") {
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
            Section("MCP server (let Claude manage your sidebar)") {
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
            Section("Global shortcuts") {
                ForEach(Shortcuts.all, id: \.keys) { s in
                    LabeledContent(s.action) { Text(s.keys).font(.system(.body, design: .monospaced)) }
                }
            }
            Section("Command panel") {
                LabeledContent("Open selected") { Text("↩") }
                LabeledContent("Search the web") { Text("⇧↩") }
                LabeledContent("Ask Claude") { Text("⌃↩") }
                LabeledContent("Back / close") { Text("esc") }
            }
            Section("Sidebar") {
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
            Section {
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
                Text("A backup is made a couple of minutes after you change your bookmarks, and at least once a day. It holds your spaces, folders, links and pinned pages, plus settings such as the search engine, browsers and AI model. Sidebar width and side stay on each Mac; the Claude API key is never included. Each Mac keeps its newest \(BackupManager.keep) backups.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Restore") {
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
