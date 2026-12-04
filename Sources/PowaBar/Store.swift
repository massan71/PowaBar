import Foundation
import Combine

/// Owns the library and persists it as a plain, human-readable JSON file:
/// ~/Library/Application Support/PowaBar/library.json
/// The file is watched, so edits made by the MCP server, a sync tool (Git,
/// Syncthing, Dropbox…) or a text editor show up live in the sidebar.
final class Store: ObservableObject {
    static let shared = Store(watch: true)

    @Published private(set) var library: Library
    @Published var currentSpaceID: UUID? {
        didSet { UserDefaults.standard.set(currentSpaceID?.uuidString, forKey: "currentSpaceID") }
    }

    let fileURL: URL
    private var lastData: Data?
    private var watcher: DispatchSourceFileSystemObject?

    static var directory: URL {
        if let custom = ProcessInfo.processInfo.environment["POWABAR_DATA_DIR"], !custom.isEmpty {
            return URL(fileURLWithPath: (custom as NSString).expandingTildeInPath, isDirectory: true)
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("PowaBar", isDirectory: true)
    }

    /// No library file existed at launch (first run on this Mac): a backup may be worth offering.
    private(set) var startedFresh = false

    init(watch: Bool) {
        let dir = Self.directory
        fileURL = dir.appendingPathComponent("library.json")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        var needsSave = false
        if let data = try? Data(contentsOf: fileURL) {
            if let lib = Self.decode(data) {
                library = lib
                lastData = data
            } else {
                // Never overwrite a file we could not read: keep it aside.
                let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
                let backup = dir.appendingPathComponent("library.unreadable-\(stamp).json")
                try? FileManager.default.moveItem(at: fileURL, to: backup)
                library = .starter
                needsSave = true
            }
        } else {
            library = .starter
            needsSave = true
            startedFresh = true
        }
        if library.spaces.isEmpty { library.spaces = [Space(name: "Personal")]; needsSave = true }
        currentSpaceID = UserDefaults.standard.string(forKey: "currentSpaceID").flatMap(UUID.init(uuidString:))
        if needsSave { save() }
        if watch { startWatching() }
    }

    var currentSpace: Space? {
        library.spaces.first { $0.id == currentSpaceID } ?? library.spaces.first
    }

    func update(_ f: (inout Library) -> Void) {
        var l = library
        f(&l)
        if l.spaces.isEmpty { l.spaces = [Space(name: "Personal")] }
        library = l
        save()
    }

    func save() {
        guard let data = try? Self.encoder.encode(library) else { return }
        lastData = data
        try? data.write(to: fileURL, options: .atomic)
    }

    func reloadFromDisk() {
        guard let data = try? Data(contentsOf: fileURL), data != lastData, let lib = Self.decode(data) else { return }
        lastData = data
        library = lib
    }

    private func startWatching() {
        // Watch the directory: atomic writes replace the file, which a file watcher would lose.
        let fd = open(Self.directory.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete], queue: .main)
        src.setEventHandler { [weak self] in self?.reloadFromDisk() }
        src.setCancelHandler { close(fd) }
        src.resume()
        watcher = src
    }

    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    static func decode(_ data: Data) -> Library? {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return try? d.decode(Library.self, from: data)
    }
}
