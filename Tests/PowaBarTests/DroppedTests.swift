import XCTest
@testable import PowaBar

final class DroppedTests: XCTestCase {
    private var pb: NSPasteboard!
    override func setUp() { pb = NSPasteboard.withUniqueName() }
    override func tearDown() { pb.releaseGlobally() }

    private let page = "https://example.com/page"

    private func drop(_ values: [String: String]) -> Dropped {
        let item = NSPasteboardItem()
        for (type, value) in values { item.setString(value, forType: .init(type)) }
        pb.clearContents()
        pb.writeObjects([item])
        return Dropped.read(pb)
    }

    func testAddressWithTitle() {
        let d = drop(["public.url": page, "public.utf8-plain-text": page, "public.url-name": "Page"])
        XCTAssertEqual(d.items, [page])
        XCTAssertEqual(d.names, [page: "Page"])
    }

    func testAddressWinsOverText() {
        XCTAssertEqual(drop(["public.url": page, "public.utf8-plain-text": "Just a title"]).items, [page])
    }

    func testPlainText() {
        XCTAssertEqual(drop(["public.utf8-plain-text": page]).items, [page])
    }

    func testInternalItem() {
        let id = DragID.make(UUID())
        XCTAssertEqual(drop(["public.utf8-plain-text": id]).items, [id])
    }

    /// Safari's bookmarks also carry a file promise; SwiftUI's own loading returned nothing for these.
    func testSafariBookmarkWithFilePromise() {
        let delegate = Promise()
        pb.clearContents()
        pb.writeObjects([SafariBookmark(fileType: "com.apple.web-internet-location", delegate: delegate)])
        XCTAssertTrue(pb.types?.contains { $0.rawValue.contains("promise") } == true)
        let d = Dropped.read(pb)
        XCTAssertEqual(d.items, [page])
        XCTAssertEqual(d.names, [page: "Page"])
    }
}

private final class Promise: NSObject, NSFilePromiseProviderDelegate {
    func filePromiseProvider(_ p: NSFilePromiseProvider, fileNameForType type: String) -> String { "Page.webloc" }
    func filePromiseProvider(_ p: NSFilePromiseProvider, writePromiseTo url: URL,
                             completionHandler: @escaping (Error?) -> Void) { completionHandler(nil) }
}

private final class SafariBookmark: NSFilePromiseProvider {
    private static let values = ["public.url": "https://example.com/page", "public.utf8-plain-text": "https://example.com/page",
                                 "public.url-name": "Page"]
    override func writableTypes(for pb: NSPasteboard) -> [NSPasteboard.PasteboardType] {
        Self.values.keys.map { .init($0) } + super.writableTypes(for: pb)
    }
    override func writingOptions(forType type: NSPasteboard.PasteboardType, pasteboard: NSPasteboard) -> NSPasteboard.WritingOptions {
        Self.values[type.rawValue] != nil ? [] : super.writingOptions(forType: type, pasteboard: pasteboard)
    }
    override func pasteboardPropertyList(forType type: NSPasteboard.PasteboardType) -> Any? {
        Self.values[type.rawValue] ?? super.pasteboardPropertyList(forType: type)
    }
}
