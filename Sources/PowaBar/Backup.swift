import AppKit
import Combine
import CryptoKit

/// One backup file: the library (spaces, folders, links, pinned pages) plus the settings that are
/// not specific to one Mac. The Claude API key is never included (it stays in the Keychain).
struct BackupFile: Codable {
    var format = 1
    var version: String
    var createdAt: Date
    var device: String
    var settings: [String: SettingValue]
    var library: Library
    /// nil = made without clips (turned off, or by a PowaBar that had none): restoring leaves them alone.
    var clips: [Clip]?

    enum SettingValue: Codable, Equatable {
        case bool(Bool), number(Double), string(String)

        init(from decoder: Decoder) throws {
            let c = try decoder.singleValueContainer()
            if let b = try? c.decode(Bool.self) { self = .bool(b) }
            else if let d = try? c.decode(Double.self) { self = .number(d) }
            else { self = .string(try c.decode(String.self)) }
        }
        func encode(to encoder: Encoder) throws {
            var c = encoder.singleValueContainer()
            switch self {
            case .bool(let b): try c.encode(b)
            case .number(let d): try c.encode(d)
            case .string(let s): try c.encode(s)
            }
        }
        var any: Any {
            switch self { case .bool(let b): return b; case .number(let d): return d; case .string(let s): return s }
        }
    }
}

/// Backups of the library and settings to iCloud Drive › PowaBar › Backups (a plain folder, so no
/// CloudKit entitlement is needed). A backup is made a couple of minutes after a change and at least
/// once a day; identical states are skipped, and each Mac keeps its newest 30. Used on the main thread.
final class BackupManager: ObservableObject {
    static let keep = 30
    /// Settings that follow the user to another Mac. Sidebar width and side, the current space and
    /// permission/first-run flags stay on each Mac.
    static let syncedSettings = [
        "aiModel", "aiShareCurrentPage", "attachBrowser", "attachMakeRoom", "attachMode", "attachSticky", "autoHide",
        "clipsInBackup", "clipsShown", "compactRows", "defaultBrowser", "edgeDelay", "edgeTrigger", "hideOnOutsideClick", "liveTabs", "matchBrowserColor",
        "notionOpen", "notionSearch", "notionTarget", "updateCheck",
        "searchSuggestions", "searchURL", "tabsExpanded",
    ]

    struct Entry: Identifiable, Equatable {
        let url: URL
        let date: Date
        let device: String
        let summary: String
        var id: URL { url }
    }

    @Published private(set) var entries: [Entry] = []
    @Published private(set) var lastBackup: Date?
    @Published private(set) var lastError: String?

    private let store: Store
    private let clips: ClipStore
    private var subs: Set<AnyCancellable> = []
    private var pending: DispatchWorkItem?
    private var timer: Timer?

    init(store: Store, clips: ClipStore) { self.store = store; self.clips = clips }

    static var enabled: Bool { UserDefaults.standard.object(forKey: "backupEnabled") as? Bool ?? true }

    static var iCloudDrive: URL? {
        let u = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
        return FileManager.default.fileExists(atPath: u.path) ? u : nil
    }

    /// iCloud Drive › PowaBar › Backups, or a local folder when iCloud Drive is off.
    static var folder: URL {
        if let custom = ProcessInfo.processInfo.environment["POWABAR_BACKUP_DIR"], !custom.isEmpty {
            return URL(fileURLWithPath: (custom as NSString).expandingTildeInPath, isDirectory: true)
        }
        let base = iCloudDrive?.appendingPathComponent("PowaBar", isDirectory: true)
            ?? Store.directory
        return base.appendingPathComponent("Backups", isDirectory: true)
    }

    static var deviceName: String { Host.current().localizedName ?? "Mac" }

    func start() {
        lastBackup = UserDefaults.standard.object(forKey: "lastBackupDate") as? Date
        store.$library.dropFirst().sink { [weak self] _ in self?.scheduleSoon() }.store(in: &subs)
        clips.$clips.dropFirst().sink { [weak self] _ in self?.scheduleSoon() }.store(in: &subs)
        let t = Timer(timeInterval: 3600, repeats: true) { [weak self] _ in self?.dailyCheck() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in self?.dailyCheck() }
        refresh()
        // Development: `--backup-now`, `--restore-latest` (no confirmation; use with POWABAR_DATA_DIR / POWABAR_BACKUP_DIR).
        if CommandLine.arguments.contains("--backup-now") { backUp(force: true) }
        if CommandLine.arguments.contains("--restore-latest"), let e = entries.first, let b = try? Self.read(e.url) {
            apply(b); return
        }
        if store.startedFresh { offerRestoreOnFirstRun() }
    }

    private func scheduleSoon() {
        guard Self.enabled else { return }
        pending?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.backUp() }
        pending = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 120, execute: w)
    }

    private func dailyCheck() {
        guard Self.enabled else { return }
        if (lastBackup.map { Date().timeIntervalSince($0) > 86_400 }) ?? true { backUp() }
    }

    // MARK: Writing

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }()
    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    private func snapshot() -> BackupFile {
        var settings: [String: BackupFile.SettingValue] = [:]
        let d = UserDefaults.standard
        for k in Self.syncedSettings {
            guard let o = d.object(forKey: k) else { continue }
            if let n = o as? NSNumber {
                settings[k] = CFGetTypeID(n) == CFBooleanGetTypeID() ? .bool(n.boolValue) : .number(n.doubleValue)
            } else if let s = o as? String {
                settings[k] = .string(s)
            }
        }
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
        return BackupFile(version: version, createdAt: Date(), device: Self.deviceName, settings: settings, library: store.library,
                          clips: Prefs.clipsInBackup ? clips.clips : nil)
    }

    /// Fingerprint of what a backup holds (not when or where it was made), to skip identical ones.
    private func fingerprint(_ b: BackupFile) -> String {
        var copy = b
        copy.createdAt = Date(timeIntervalSince1970: 0)
        copy.device = ""
        copy.version = ""
        let data = (try? Self.encoder.encode(copy)) ?? Data()
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// Writes a backup now. `force` writes even if nothing changed since the last one.
    @discardableResult
    func backUp(force: Bool = false, label: String? = nil) -> Bool {
        let b = snapshot()
        let fp = fingerprint(b)
        let d = UserDefaults.standard
        if !force, fp == d.string(forKey: "lastBackupFingerprint") {
            lastBackup = Date(); d.set(lastBackup, forKey: "lastBackupDate")
            return true
        }
        do {
            try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = "yyyy-MM-dd_HH-mm-ss"
            let device = Self.deviceName.replacingOccurrences(of: "[^A-Za-z0-9-]+", with: "-", options: .regularExpression)
            let name = "PowaBar_\(f.string(from: b.createdAt))_\(device)\(label.map { "_\($0)" } ?? "").json"
            try Self.encoder.encode(b).write(to: Self.folder.appendingPathComponent(name), options: .atomic)
            d.set(fp, forKey: "lastBackupFingerprint")
            lastBackup = b.createdAt
            d.set(lastBackup, forKey: "lastBackupDate")
            lastError = nil
            prune()
            refresh()
            return true
        } catch {
            lastError = error.localizedDescription
            BrowserAttach.log("backup failed: \(error.localizedDescription)")
            return false
        }
    }

    /// Keeps this Mac's newest backups; other Macs' files are left alone.
    private func prune() {
        let device = Self.deviceName.replacingOccurrences(of: "[^A-Za-z0-9-]+", with: "-", options: .regularExpression)
        let mine = backupFiles().filter { Self.realName($0).contains("_\(device)") }
            .sorted { Self.realName($0) > Self.realName($1) }
        for old in mine.dropFirst(Self.keep) { try? FileManager.default.removeItem(at: old) }
    }

    // MARK: Listing

    /// iCloud may leave a placeholder (".name.json.icloud") for files not downloaded yet.
    private static func realName(_ u: URL) -> String {
        var n = u.lastPathComponent
        if n.hasPrefix("."), n.hasSuffix(".icloud") { n = String(n.dropFirst().dropLast(7)) }
        return n
    }

    private func backupFiles() -> [URL] {
        let items = (try? FileManager.default.contentsOfDirectory(at: Self.folder, includingPropertiesForKeys: nil)) ?? []
        return items.filter { let n = Self.realName($0); return n.hasPrefix("PowaBar_") && n.hasSuffix(".json") }
    }

    func refresh() {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        var list: [Entry] = []
        for u in backupFiles() {
            let parts = Self.realName(u).dropFirst("PowaBar_".count).dropLast(".json".count).split(separator: "_", maxSplits: 2)
            guard parts.count >= 3, let date = f.date(from: parts[0] + "_" + parts[1]) else { continue }
            let rest = parts[2].replacingOccurrences(of: "-", with: " ")
            var summary = "In iCloud, not downloaded yet"
            if !u.lastPathComponent.hasSuffix(".icloud"), let b = try? Self.load(u) {
                let links = b.library.spaces.reduce(0) { $0 + $1.items.flattenedLinks().count }
                summary = "\(b.library.spaces.count) spaces, \(links) links, \(b.library.pinned.count) pinned"
            }
            list.append(Entry(url: u, date: date, device: rest, summary: summary))
        }
        entries = list.sorted { $0.date > $1.date }
    }

    private static func load(_ u: URL) throws -> BackupFile {
        try decoder.decode(BackupFile.self, from: Data(contentsOf: u))
    }

    // MARK: Restoring

    /// Reads a backup, downloading it from iCloud first if needed (a coordinated read does that).
    private static func read(_ url: URL) throws -> BackupFile {
        var target = url
        if url.lastPathComponent.hasSuffix(".icloud") {
            target = url.deletingLastPathComponent().appendingPathComponent(realName(url))
            try? FileManager.default.startDownloadingUbiquitousItem(at: target)
        }
        var result: Result<BackupFile, Error> = .failure(CocoaError(.fileReadUnknown))
        var coordError: NSError?
        NSFileCoordinator().coordinate(readingItemAt: target, options: [], error: &coordError) { u in
            result = Result { try load(u) }
        }
        if let coordError { throw coordError }
        return try result.get()
    }

    /// Asks, keeps a copy of the current state, then replaces the library and the shared settings.
    func restore(_ url: URL) {
        let backup: BackupFile
        do { backup = try Self.read(url) } catch {
            Prompt.alert("Couldn't read this backup", message: error.localizedDescription); return
        }
        let f = DateFormatter()
        f.dateStyle = .medium; f.timeStyle = .short
        let links = backup.library.spaces.reduce(0) { $0 + $1.items.flattenedLinks().count }
        guard Prompt.confirm("Restore the backup from \(f.string(from: backup.createdAt))?",
                             message: "Made on \(backup.device): \(backup.library.spaces.count) spaces, \(links) links, \(backup.library.pinned.count) pinned pages, and settings. Your current bookmarks and settings are replaced; a backup of them is made first.",
                             button: "Restore") else { return }
        backUp(force: true, label: "before-restore")
        apply(backup)
        Toast.show("Backup restored", symbol: "clock.arrow.circlepath")
    }

    private func apply(_ backup: BackupFile) {
        let d = UserDefaults.standard
        // A setting missing from the backup was at its default there: go back to the default here too.
        for k in Self.syncedSettings {
            if let v = backup.settings[k] { d.set(v.any, forKey: k) } else { d.removeObject(forKey: k) }
        }
        store.update { $0 = backup.library }
        if let saved = backup.clips { clips.update { $0 = saved } }
        if store.currentSpace == nil || !store.library.spaces.contains(where: { $0.id == store.currentSpaceID }) {
            store.currentSpaceID = store.library.spaces.first?.id
        }
        refresh()
    }

    func restoreFromFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.directoryURL = Self.folder
        panel.message = "Choose a PowaBar backup"
        panel.level = .floating + 1
        guard panel.runModal() == .OK, let u = panel.url else { return }
        restore(u)
    }

    /// First launch on a Mac that has no library yet: offer the newest backup found in iCloud Drive.
    private func offerRestoreOnFirstRun() {
        guard let newest = entries.first else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            let f = DateFormatter()
            f.dateStyle = .medium; f.timeStyle = .short
            guard Prompt.confirm("Restore your PowaBar bookmarks from iCloud?",
                                 message: "Found a backup from \(newest.device), \(f.string(from: newest.date)). You can also do this later in Settings › Backup.",
                                 button: "Restore") else { return }
            guard let self, let b = try? Self.read(newest.url) else { return }
            self.apply(b)
            Toast.show("Bookmarks restored", symbol: "icloud.and.arrow.down")
        }
    }

    func revealInFinder() {
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        NSWorkspace.shared.activateFileViewerSelecting([Self.folder])
    }
}
