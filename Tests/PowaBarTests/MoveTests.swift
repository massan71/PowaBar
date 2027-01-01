import XCTest
@testable import PowaBar

final class MoveTests: XCTestCase {
    private let a = Node.link("A", url: "https://a.test"), b = Node.link("B", url: "https://b.test")
    private let c = Node.link("C", url: "https://c.test"), x = Node.link("X", url: "https://x.test")
    private lazy var folder = Node.folder("F", children: [x])
    private lazy var library = Library(spaces: [Space(name: "One", items: [a, b, folder]), Space(name: "Two", items: [c])])

    private func order(_ nodes: [Node]) -> String {
        nodes.map { $0.kind == .folder ? "\($0.name)[\(order($0.children ?? []))]" : $0.name }.joined(separator: " ")
    }
    private var spaces: [String] { library.spaces.map { order($0.items) } }

    func testMoveBeforeAndAfter() {
        XCTAssertTrue(library.moveNode(b.id, beside: a.id, after: false))
        XCTAssertEqual(spaces, ["B A F[X]", "C"])
        XCTAssertTrue(library.moveNode(b.id, beside: folder.id, after: true))
        XCTAssertEqual(spaces, ["A F[X] B", "C"])
    }

    func testMoveInAndOutOfFolder() {
        XCTAssertTrue(library.moveNode(a.id, beside: x.id, after: true))
        XCTAssertEqual(spaces, ["B F[X A]", "C"])
        XCTAssertTrue(library.moveNode(x.id, beside: b.id, after: false))
        XCTAssertEqual(spaces, ["X B F[A]", "C"])
    }

    func testMoveToAnotherSpace() {
        XCTAssertTrue(library.moveNode(a.id, beside: c.id, after: false))
        XCTAssertEqual(spaces, ["B F[X]", "A C"])
    }

    func testImpossibleMovesChangeNothing() {
        XCTAssertFalse(library.moveNode(a.id, beside: a.id, after: true))
        XCTAssertFalse(library.moveNode(folder.id, beside: x.id, after: true), "a folder cannot go inside itself")
        XCTAssertFalse(library.moveNode(a.id, beside: UUID(), after: true))
        XCTAssertEqual(spaces, ["A B F[X]", "C"])
    }
}
