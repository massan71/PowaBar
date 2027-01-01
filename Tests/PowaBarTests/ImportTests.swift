import XCTest
@testable import PowaBar

final class ImportTests: XCTestCase {
    private func order(_ nodes: [Node]) -> String {
        nodes.map { $0.kind == .folder ? "\($0.name)[\(order($0.children ?? []))]" : $0.name }.joined(separator: ", ")
    }

    func testSafari() throws {
        func leaf(_ t: String, _ u: String) -> [String: Any] {
            ["WebBookmarkType": "WebBookmarkTypeLeaf", "URLString": u, "URIDictionary": ["title": t]]
        }
        let plist: [String: Any] = ["WebBookmarkType": "WebBookmarkTypeList", "Children": [
            ["WebBookmarkType": "WebBookmarkTypeProxy", "Title": "History"],
            ["WebBookmarkType": "WebBookmarkTypeList", "Title": "BookmarksBar", "Children": [
                leaf("A", "https://a.test"),
                ["WebBookmarkType": "WebBookmarkTypeList", "Title": "Work", "Children": [leaf("B", "https://b.test"), leaf("JS", "javascript:alert(1)")]],
                ["WebBookmarkType": "WebBookmarkTypeList", "Title": "Empty"],
            ]],
        ]]
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0)
        XCTAssertEqual(order(try BookmarkImport.read(data)), "Favourites[A, Work[B]]")
    }

    func testChrome() throws {
        let json = #"""
        {"checksum":"x","version":1,"roots":{
          "other":{"type":"folder","name":"Other Bookmarks","children":[{"type":"url","name":"","url":"https://www.c.test/x"}]},
          "bookmark_bar":{"type":"folder","name":"Bookmarks Bar","children":[
             {"type":"url","name":"A","url":"https://a.test/"},
             {"type":"folder","name":"Sub","children":[{"type":"url","name":"B","url":"https://b.test/"}]}]},
          "synced":{"type":"folder","name":"Mobile","children":[]}}}
        """#
        XCTAssertEqual(order(try BookmarkImport.read(Data(json.utf8))), "Bookmarks Bar[A, Sub[B]], Other Bookmarks[c.test]")
    }

    func testHTML() throws {
        let html = """
        <!DOCTYPE NETSCAPE-Bookmark-file-1>
        <TITLE>Bookmarks</TITLE><H1>Bookmarks</H1>
        <DL><p>
            <DT><H3 ADD_DATE="1">Tom &amp; Jerry</H3>
            <DL><p>
                <DT><A HREF="https://a.test/?a=1&amp;b=2" ICON="data:x">A &lt;b&gt;</A>
                <DT><H3>Deep</H3>
                <DL><p><DT><A HREF='https://b.test'>B</A></DL><p>
            </DL><p>
            <DT><A HREF="https://c.test">C</A>
        </DL><p>
        """
        let nodes = try BookmarkImport.read(Data(html.utf8))
        XCTAssertEqual(order(nodes), "Tom & Jerry[A <b>, Deep[B]], C")
        XCTAssertEqual(nodes.flattenedLinks()[0].node.url, "https://a.test/?a=1&b=2")
    }

    func testOtherFilesAreRefused() {
        XCTAssertThrowsError(try BookmarkImport.read(Data("hello".utf8)))
        XCTAssertThrowsError(try BookmarkImport.read(Data("{\"a\":1}".utf8)))
    }

    func testDuplicates() {
        func l(_ n: String, _ u: String) -> Node { .link(n, url: u) }
        let lib = Library(spaces: [
            Space(name: "One", items: [l("1", "https://www.a.test/x/"), .folder("F", children: [l("2", "http://a.test/x")]), l("3", "https://a.test/X")]),
            Space(name: "Two", items: [l("4", "https://A.test/x"), l("5", "https://a.test/x?q=1"), l("6", "https://a.test/x#top"), l("7", "https://a.test:8443/x")]),
        ])
        XCTAssertEqual(LinkCheck.duplicates(lib).map { $0.map(\.node.name) }, [["1", "2", "4"]])
        XCTAssertEqual(LinkCheck.duplicates(lib)[0][1].path, "One › F")
    }

    func testOnlyClearAnswersCountAsGone() async {
        XCTAssertEqual(LinkCheck.verdict(404), .gone("Page not found"))
        XCTAssertEqual(LinkCheck.verdict(410), .gone("Page removed"))
        for code in [200, 204, 301, 401, 403, 429] { XCTAssertEqual(LinkCheck.verdict(code), .ok, "\(code)") }
        if case .unsure = LinkCheck.verdict(503) {} else { XCTFail() }
        for local in ["http://192.168.1.10/", "https://nas.local", "mailto:a@b.test"] {
            let r = await LinkCheck.check(local)
            XCTAssertEqual(r, .skipped, local)
        }
    }

    func testVersions() {
        XCTAssertTrue(UpdateCheck.isNewer("0.10.0", than: "0.9.1"))
        XCTAssertFalse(UpdateCheck.isNewer("0.9.1", than: "0.9.1"))
        XCTAssertFalse(UpdateCheck.isNewer("0.9.0", than: "0.9.1"))
        func parse(_ page: String) -> UpdateCheck.Release? {
            UpdateCheck.parse(Data(#"{"tag_name":"v1.2.0","html_url":"\#(page)"}"#.utf8))
        }
        XCTAssertEqual(parse("https://github.com/massan71/PowaBar/releases/tag/v1.2.0")?.version, "1.2.0")
        XCTAssertNil(parse("https://evil.test/x"))
    }
}
