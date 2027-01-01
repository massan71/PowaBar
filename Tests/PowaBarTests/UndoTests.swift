import XCTest
@testable import PowaBar

/// Uses a library of its own in a temporary folder, never the user's.
final class UndoTests: XCTestCase {
    private static let dir = FileManager.default.temporaryDirectory.appendingPathComponent("PowaBarTests-\(UUID().uuidString)")
    private static var state: AppState!
    private var state: AppState { Self.state }

    private let a = Node.link("A", url: "https://a.test"), b = Node.link("B", url: "https://b.test"), c = Node.link("C", url: "https://c.test")
    private let x = Node.link("X", url: "https://x.test"), y = Node.link("Y", url: "https://y.test")
    private lazy var folder = Node.folder("F", children: [x, y])
    private let one = UUID(), two = UUID()

    override class func setUp() {
        setenv("POWABAR_DATA_DIR", dir.path, 1)
        state = AppState()
    }
    override class func tearDown() { try? FileManager.default.removeItem(at: dir) }

    override func setUpWithError() throws {
        guard state.store.fileURL.path.hasPrefix(Self.dir.path), state.clips.fileURL.path.hasPrefix(Self.dir.path) else {
            XCTFail("not the temporary library"); throw CancellationError()
        }
        while state.undo.last != nil { state.undo.undo() }
        state.clearSelection()
        let lib = Library(spaces: [Space(id: one, name: "One", items: [a, b, folder, c]), Space(id: two, name: "Two")])
        state.store.update { $0 = lib }
        state.store.currentSpaceID = one
    }

    private func order(_ nodes: [Node]) -> String {
        nodes.map { $0.kind == .folder ? "\($0.name)[\(order($0.children ?? []))]" : $0.name }.joined(separator: " ")
    }
    private var spaces: [String] { state.store.library.spaces.map { order($0.items) } }

    func testDeleteAndUndo() {
        state.delete(x)
        XCTAssertEqual(spaces, ["A B F[Y] C", ""])
        XCTAssertNotNil(state.undo.offer)
        state.undo.undo()
        XCTAssertEqual(spaces, ["A B F[X Y] C", ""])
        XCTAssertNil(state.undo.offer)
    }

    func testDeleteSeveralNeighboursAndUndo() {
        state.delete([a.id, b.id, c.id, x.id])
        XCTAssertEqual(spaces, ["F[Y]", ""])
        state.undo.undo()
        XCTAssertEqual(spaces, ["A B F[X Y] C", ""])
    }

    func testDeleteEverythingAndUndo() {
        state.delete([a.id, b.id, folder.id, x.id, c.id])
        XCTAssertEqual(spaces, ["", ""])
        state.undo.undo()
        XCTAssertEqual(spaces, ["A B F[X Y] C", ""])
    }

    func testUndoKeepsWhatCameLater() {
        state.delete(b)
        state.store.update { $0.spaces[0].items.append(.link("New", url: "https://new.test")) }
        state.undo.undo()
        XCTAssertEqual(spaces, ["A B F[X Y] C New", ""])
    }

    func testMoveSeveralAndUndo() {
        state.move([a.id, x.id, c.id], toSpace: two)
        XCTAssertEqual(spaces, ["B F[Y]", "A X C"])
        state.undo.undo()
        XCTAssertEqual(spaces, ["A B F[X Y] C", ""])
    }

    func testDropSeveralKeepsTheirOrder() {
        let drop = Dropped(items: [DragID.make([c.id, a.id])])
        XCTAssertTrue(state.handleDrop(drop, spaceID: one, folder: nil, beside: (x.id, true)))
        XCTAssertEqual(spaces, ["B F[X A C Y]", ""])
        state.undo.undo()
        XCTAssertEqual(spaces, ["A B F[X Y] C", ""])
    }

    func testRenameAndUndo() {
        state.change(a, "Rename", \.name, to: "Z")
        XCTAssertEqual(spaces[0], "Z B F[X Y] C")
        state.undo.undo()
        XCTAssertEqual(spaces[0], "A B F[X Y] C")
        state.change(folder, "Icon", \.symbol, to: "star")
        XCTAssertEqual(state.store.library.locate(folder.id)?.node.symbol, "star")
        state.undo.undo()
        XCTAssertNil(state.store.library.locate(folder.id)?.node.symbol)
    }

    func testUnpinAndUndo() {
        state.store.update { $0.pinned = [self.a, self.b, self.c] }
        state.unpin(b.id)
        XCTAssertEqual(order(state.store.library.pinned), "A C")
        state.undo.undo()
        XCTAssertEqual(order(state.store.library.pinned), "A B C")
    }

    func testSelecting() {
        XCTAssertFalse(state.selectClick(a.id, in: one, flags: []))
        XCTAssertTrue(state.selectClick(b.id, in: one, flags: .command))
        XCTAssertTrue(state.selectClick(c.id, in: one, flags: .shift))
        XCTAssertEqual(state.selection, [b.id, folder.id, x.id, y.id, c.id])
        XCTAssertEqual(order(state.store.library.outermost(state.selection)), "B F[X Y] C")
        XCTAssertTrue(state.selectClick(c.id, in: one, flags: .command))
        XCTAssertFalse(state.selection.contains(c.id))
        XCTAssertEqual(state.targets(of: a.id), [a.id])
        XCTAssertFalse(state.selectClick(a.id, in: one, flags: []))
        XCTAssertTrue(state.selection.isEmpty)
    }

    func testDroppedTextBecomesAClipAndLinksStayLinks() {
        XCTAssertTrue(state.handleDrop(Dropped(items: ["two words\nand https://a.test"]), spaceID: two, folder: nil))
        XCTAssertEqual(state.clips.clips(in: two, of: state.store.library.spaces).map(\.text), ["two words\nand https://a.test"])
        XCTAssertEqual(spaces[1], "")
        XCTAssertTrue(state.handleDrop(Dropped(items: ["https://q.test"], names: ["https://q.test": "Q"]), spaceID: two, folder: nil))
        XCTAssertEqual(spaces[1], "Q")
    }

    func testTabSetsAndLooksSurviveSaving() throws {
        var f = folder
        f.tabSet = true; f.colorHex = "#22C55E"; f.symbol = "star"
        let back = try XCTUnwrap(Store.decode(Store.encoder.encode(Library(spaces: [Space(name: "S", items: [f])]))))
        XCTAssertEqual(back.spaces[0].items[0].tabSet, true)
        XCTAssertEqual(back.spaces[0].items[0].symbol, "star")
        XCTAssertEqual(back.spaces[0].items[0].colorHex, "#22C55E")
    }

    func testWindowScriptQuotesAddresses() throws {
        let urls = [URL(string: "https://a.test/")!, URL(string: "https://b.test/?q=%22x")!]
        let safari = try XCTUnwrap(LiveTabsModel.windowScript(urls, in: "com.apple.Safari"))
        XCTAssertTrue(safari.contains("make new document with properties {URL:\"https://a.test/\"}"))
        XCTAssertTrue(safari.contains("make new tab with properties {URL:\"https://b.test/?q=%22x\"}"))
        XCTAssertNil(LiveTabsModel.windowScript(urls, in: "org.mozilla.firefox"))
        XCTAssertNil(LiveTabsModel.windowScript([], in: "com.apple.Safari"))
    }
}
