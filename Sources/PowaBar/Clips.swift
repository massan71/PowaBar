import AppKit
import Combine

/// A piece of text kept in the sidebar, in one space.
struct Clip: Codable, Identifiable, Hashable {
    var id = UUID()
    var text: String
    var name: String?
    var space: UUID
    var pinned = false
    /// Shown in a fixed-width font. nil = decided from the text.
    var code: Bool?
    var createdAt = Date()

    init(text: String, name: String? = nil, space: UUID) { self.text = text; self.name = name; self.space = space }

    enum CodingKeys: String, CodingKey { case id, text, name, space, pinned, code, createdAt }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        text = try c.decode(String.self, forKey: .text)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decodeIfPresent(String.self, forKey: .name)
        space = try c.decodeIfPresent(UUID.self, forKey: .space) ?? UUID()
        pinned = try c.decodeIfPresent(Bool.self, forKey: .pinned) ?? false
        code = try c.decodeIfPresent(Bool.self, forKey: .code)
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
    }

    /// The name, or the first line that has something in it.
    var title: String { name ?? Self.firstLine(text) }
    var isCode: Bool { code ?? Self.looksLikeCode(text) }

    static func firstLine(_ text: String) -> String {
        let line = text.split(whereSeparator: \.isNewline).lazy
            .map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty } ?? ""
        return String(line.prefix(200))
    }

    static func looksLikeCode(_ text: String) -> Bool {
        let lines = text.prefix(4000).split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard let first = lines.first else { return false }
        if first.hasPrefix("#!") || first.hasPrefix("<?xml") || first.hasPrefix("<!DOCTYPE") { return true }
        let hits = lines.filter { l in
            [";", "{", "}", "};", "});", ");", "/>"].contains(where: l.hasSuffix)
                || l.range(of: #"^(sudo|git|brew|npm|docker|curl|cd|ssh|import|func|def|class|const|let|var|return|if \(|for \(|SELECT|\$ |</?[a-zA-Z]+[ >])"#,
                           options: .regularExpression) != nil && l.range(of: #"[=(){}<>/;_|$-]"#, options: .regularExpression) != nil
        }.count
        return Double(hits) / Double(lines.count) >= 0.4
    }
}

/// Keeps the clips in clips.json beside library.json. A file of its own: a library synced with Git
/// doesn't take them along, and an older PowaBar still running can't drop them when it saves.
final class ClipStore: ObservableObject {
    static let maxLength = 500_000

    @Published private(set) var clips: [Clip] = []
    let fileURL: URL
    private var lastData: Data?
    private var watcher: DispatchSourceFileSystemObject?

    private struct File: Codable { var version = 1; var clips: [Clip] }

    init(directory: URL = Store.directory, watch: Bool) {
        fileURL = directory.appendingPathComponent("clips.json")
        reload()
        guard watch else { return }
        let fd = open(directory.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete], queue: .main)
        src.setEventHandler { [weak self] in self?.reload() }
        src.setCancelHandler { close(fd) }
        src.resume()
        watcher = src
    }

    func reload() {
        guard let data = try? Data(contentsOf: fileURL), data != lastData else { return }
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        if let f = try? d.decode(File.self, from: data) {
            clips = f.clips
            lastData = data
        } else if lastData == nil {
            // Never overwrite a file that can't be read: keep it aside.
            let aside = fileURL.deletingLastPathComponent().appendingPathComponent("clips.unreadable-\(Int(Date().timeIntervalSince1970)).json")
            try? FileManager.default.moveItem(at: fileURL, to: aside)
        }
    }

    func update(_ f: (inout [Clip]) -> Void) {
        var c = clips
        f(&c)
        guard c != clips else { return }
        clips = c
        guard let data = try? Store.encoder.encode(File(clips: c)) else { return }
        lastData = data
        try? data.write(to: fileURL, options: .atomic)
        // Clips may hold private text: only this user can read them.
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }

    /// A space's clips, pinned ones first, then the newest. Clips of a space that no longer exists show in the first one.
    func clips(in space: UUID, of spaces: [Space]) -> [Clip] {
        let known = Set(spaces.map(\.id))
        return clips.filter { $0.space == space || (spaces.first?.id == space && !known.contains($0.space)) }
            .sorted { ($0.pinned ? 1 : 0, $0.createdAt) > ($1.pinned ? 1 : 0, $1.createdAt) }
    }

    enum Added { case new(Clip), known(Clip), empty, tooLong }

    /// Text already kept in that space comes back to the top instead of being kept twice.
    @discardableResult
    func add(_ text: String, name: String? = nil, to space: UUID) -> Added {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return .empty }
        guard text.count <= Self.maxLength else { return .tooLong }
        if var old = clips.first(where: { $0.space == space && $0.text == text }) {
            old.createdAt = Date()
            if let name { old.name = name }
            update { list in if let i = list.firstIndex(where: { $0.id == old.id }) { list[i] = old } }
            return .known(old)
        }
        let clip = Clip(text: text, name: name, space: space)
        update { $0.append(clip) }
        return .new(clip)
    }

    func change(_ id: UUID, _ f: (inout Clip) -> Void) {
        update { list in if let i = list.firstIndex(where: { $0.id == id }) { f(&list[i]) } }
    }
}

/// The last things copied, in any app. Off unless turned on in Settings; kept in memory only, so it is
/// gone when PowaBar quits, and never includes what password managers mark as secret.
final class ClipHistory: ObservableObject {
    static let limit = 25
    @Published private(set) var items: [String] = []
    private var timer: Timer?
    private var seen = NSPasteboard.general.changeCount
    private var sub: AnyCancellable?

    /// Marks apps put on what shouldn't be recorded (nspasteboard.org).
    static let secretTypes: Set<String> = [
        "org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType", "org.nspasteboard.AutoGeneratedType",
        "com.agilebits.onepassword", "com.typeit4me.clipping", "de.petermaurer.TransientPasteboardType", "Pasteboard generator type",
    ]

    func start() {
        apply()
        sub = NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .receive(on: RunLoop.main).sink { [weak self] _ in self?.apply() }
    }

    private func apply() {
        let on = Prefs.clipHistory
        guard on != (timer != nil) else { return }
        timer?.invalidate()
        timer = nil
        guard on else { items = []; return }
        seen = NSPasteboard.general.changeCount
        let t = Timer(timeInterval: 0.7, repeats: true) { [weak self] _ in self?.check() }
        t.tolerance = 0.3
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func check() {
        let pb = NSPasteboard.general
        guard !paused, pb.changeCount != seen else { return }
        seen = pb.changeCount
        record(pb)
    }

    func record(_ pb: NSPasteboard) {
        guard Self.secretTypes.isDisjoint(with: (pb.types ?? []).map(\.rawValue)),
              let s = pb.string(forType: .string), !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              s.count <= ClipStore.maxLength else { return }
        items.removeAll { $0 == s }
        items.insert(s, at: 0)
        if items.count > Self.limit { items.removeLast(items.count - Self.limit) }
    }

    /// While PowaBar reads the page's selection with ⌘C and puts the clipboard back: not something the user copied.
    var paused = false { didSet { if !paused { seen = NSPasteboard.general.changeCount } } }
    func clear() { items = [] }
}

extension AppState {
    /// Adds text to a space's clips, with a short message about it.
    @discardableResult
    func addClip(_ text: String, name: String? = nil, to space: UUID? = nil) -> Bool {
        guard let sid = space ?? currentSpace?.id else { return false }
        switch clips.add(text, name: name, to: sid) {
        case .new(let c):
            undo.add("Add clip") { [clips] in clips.update { $0.removeAll { $0.id == c.id } } }
            Toast.show("Clip saved", symbol: "doc.on.clipboard")
        case .known:
            Toast.show("Already in your clips", symbol: "doc.on.clipboard")
        case .empty:
            Toast.show("No text to keep", symbol: "exclamationmark.circle"); return false
        case .tooLong:
            Toast.show("Too long for a clip", symbol: "exclamationmark.circle"); return false
        }
        return true
    }

    /// ⌘⌃C: keeps what is on the clipboard.
    func clipFromClipboard() { addClip(NSPasteboard.general.string(forType: .string) ?? "") }

    func copyClip(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        Toast.show("Copied", symbol: "doc.on.doc")
    }

    func deleteClip(_ clip: Clip) {
        clips.update { $0.removeAll { $0.id == clip.id } }
        undo.add("Delete clip “\(String(clip.title.prefix(30)))”", offered: true) { [clips] in
            clips.update { if !$0.contains(where: { $0.id == clip.id }) { $0.append(clip) } }
        }
    }

    func renameClip(_ clip: Clip) {
        DispatchQueue.main.async {
            guard let name = Prompt.text("Name this clip", value: clip.name ?? "", placeholder: String(clip.title.prefix(60))) else { return }
            self.clips.change(clip.id) { $0.name = name }
        }
    }

    func editClip(_ clip: Clip) {
        DispatchQueue.main.async {
            guard let text = Prompt.longText("Edit clip", value: clip.text, code: clip.isCode), text != clip.text else { return }
            self.clips.change(clip.id) { $0.text = text }
            self.undo.add("Edit clip") { [clips = self.clips] in clips.change(clip.id) { $0.text = clip.text } }
        }
    }
}
