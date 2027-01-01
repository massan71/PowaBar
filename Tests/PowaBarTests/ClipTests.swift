import XCTest
@testable import PowaBar

final class ClipTests: XCTestCase {
    private let dir = FileManager.default.temporaryDirectory.appendingPathComponent("PowaBarClips-\(UUID().uuidString)")
    private let one = Space(name: "One"), two = Space(name: "Two")

    override func setUpWithError() throws { try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: dir) }

    func testKeptPerSpaceAndOnDisk() throws {
        let s = ClipStore(directory: dir, watch: false)
        s.add("first\n", to: one.id)
        s.add("second", name: "Named", to: one.id)
        s.add("other", to: two.id)
        let again = ClipStore(directory: dir, watch: false)
        XCTAssertEqual(Set(again.clips(in: one.id, of: [one, two]).map(\.text)), ["first\n", "second"])
        XCTAssertEqual(again.clips(in: two.id, of: [one, two]).map(\.text), ["other"])
        // A space that is gone: its clips aren't lost.
        XCTAssertEqual(again.clips(in: one.id, of: [one]).count, 3)
        let mode = try FileManager.default.attributesOfItem(atPath: s.fileURL.path)[.posixPermissions] as? Int
        XCTAssertEqual(mode, 0o600)
    }

    func testNoDuplicatesEmptyOrHuge() {
        let s = ClipStore(directory: dir, watch: false)
        s.add("x", to: one.id)
        guard case .known = s.add("x", to: one.id) else { return XCTFail() }
        guard case .empty = s.add(" \n", to: one.id) else { return XCTFail() }
        guard case .tooLong = s.add(String(repeating: "a", count: ClipStore.maxLength + 1), to: one.id) else { return XCTFail() }
        XCTAssertEqual(s.clips.count, 1)
    }

    func testPinnedFirst() {
        let s = ClipStore(directory: dir, watch: false)
        s.add("old", to: one.id); s.add("new", to: one.id)
        s.change(s.clips.first { $0.text == "old" }!.id) { $0.pinned = true }
        XCTAssertEqual(s.clips(in: one.id, of: [one]).map(\.text), ["old", "new"])
    }

    func testUnreadableFileIsKeptAside() throws {
        try Data("not json".utf8).write(to: dir.appendingPathComponent("clips.json"))
        let s = ClipStore(directory: dir, watch: false)
        s.add("x", to: one.id)
        let files = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        let aside = try XCTUnwrap(files.first { $0.hasPrefix("clips.unreadable") })
        XCTAssertEqual(try String(contentsOf: dir.appendingPathComponent(aside), encoding: .utf8), "not json")
    }

    func testCodeOrText() {
        for code in ["func f() {\n    return 1;\n}", "docker run -p 80:80 nginx", "#!/bin/sh\necho hi", "<div class=\"a\">\n</div>", "SELECT * FROM t;"] {
            XCTAssertTrue(Clip.looksLikeCode(code), code)
        }
        for text in ["Dear Anna,\nthanks for the note; see you soon.\nMax", "https://example.com/a", "class notes for monday", "Via Roma 1\n20100 Milano"] {
            XCTAssertFalse(Clip.looksLikeCode(text), text)
        }
        XCTAssertEqual(Clip(text: "\n   \n  hello \nmore", space: one.id).title, "hello")
    }

    func testHistorySkipsSecrets() {
        let h = ClipHistory(), pb = NSPasteboard.withUniqueName()
        defer { pb.releaseGlobally() }
        func copy(_ s: String, mark: String? = nil) {
            pb.clearContents(); pb.setString(s, forType: .string)
            if let mark { pb.setString("", forType: .init(mark)) }
            h.record(pb)
        }
        copy("one"); copy("two"); copy("one")
        copy("hunter2", mark: "org.nspasteboard.ConcealedType")
        XCTAssertEqual(h.items, ["one", "two"])
        for i in 0..<40 { copy("n\(i)") }
        XCTAssertEqual(h.items.count, ClipHistory.limit)
        UserDefaults.standard.removeObject(forKey: "clipHistory")
        XCTAssertFalse(Prefs.clipHistory, "off unless turned on")
    }
}
