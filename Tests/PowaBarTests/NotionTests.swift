import XCTest
@testable import PowaBar

/// Answers in place of Notion and keeps what was asked.
private final class FakeNotion: URLProtocol {
    static var answers: [String: (Int, String)] = [:]
    static var asked: [(path: String, headers: [String: String], body: [String: Any])] = []

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        var data = Data()
        if let s = request.httpBodyStream {
            s.open()
            var buf = [UInt8](repeating: 0, count: 65536)
            while case let n = s.read(&buf, maxLength: buf.count), n > 0 { data.append(buf, count: n) }
        }
        let path = request.httpMethod! + " " + request.url!.path
        Self.asked.append((path, request.allHTTPHeaderFields ?? [:], (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]))
        let (code, text) = Self.answers[path] ?? (404, #"{"object":"error","code":"object_not_found","message":"no"}"#)
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(text.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

final class NotionTests: XCTestCase {
    private var notion: Notion!

    override func setUp() {
        let c = URLSessionConfiguration.ephemeral
        c.protocolClasses = [FakeNotion.self]
        FakeNotion.answers = [:]; FakeNotion.asked = []
        notion = Notion(base: URL(string: "https://notion.test/v1/")!, session: URLSession(configuration: c), key: { "k" })
    }
    override func tearDown() { UserDefaults.standard.removeObject(forKey: "notionTarget") }

    func testSaveInDatabaseUsesItsColumns() async throws {
        FakeNotion.answers["GET /v1/data_sources/db"] = (200, #"{"properties":{"Nome":{"type":"title"},"Link":{"type":"url"},"Tags":{"type":"multi_select"}}}"#)
        FakeNotion.answers["POST /v1/pages"] = (200, #"{"url":"https://www.notion.so/p"}"#)
        notion.target = .init(id: "db", title: "Reading", isDatabase: true)
        let url = try await notion.save(title: "T", url: "https://a.test", text: "quote", quoted: true)
        XCTAssertEqual(url, "https://www.notion.so/p")
        let ask = try XCTUnwrap(FakeNotion.asked.last)
        XCTAssertEqual(ask.headers["Authorization"], "Bearer k")
        XCTAssertEqual(ask.headers["Notion-Version"], Notion.version)
        XCTAssertEqual((ask.body["parent"] as? [String: String])?["data_source_id"], "db")
        let props = try XCTUnwrap(ask.body["properties"] as? [String: [String: Any]])
        XCTAssertEqual(Set(props.keys), ["Nome", "Link"])
        XCTAssertEqual(props["Link"]?["url"] as? String, "https://a.test")
        XCTAssertEqual((ask.body["children"] as? [[String: Any]])?.compactMap { $0["type"] as? String }, ["bookmark", "quote"])
    }

    func testSaveUnderPage() async throws {
        FakeNotion.answers["POST /v1/pages"] = (200, #"{"url":"u"}"#)
        notion.target = .init(id: "pg", title: "Notes", isDatabase: false)
        _ = try await notion.save(title: "Clip", url: nil, text: "let x = 1", quoted: false, code: true)
        XCTAssertEqual(FakeNotion.asked.map(\.path), ["POST /v1/pages"])
        XCTAssertEqual((FakeNotion.asked[0].body["parent"] as? [String: String])?["page_id"], "pg")
        XCTAssertEqual((FakeNotion.asked[0].body["children"] as? [[String: Any]])?.first?["type"] as? String, "code")
    }

    func testSearchReadsPagesAndDatabases() async throws {
        FakeNotion.answers["POST /v1/search"] = (200, #"""
        {"results":[
         {"object":"page","id":"1","url":"https://n/1","properties":{"Name":{"type":"title","title":[{"plain_text":"Hel"},{"plain_text":"lo"}]}}},
         {"object":"data_source","id":"2","url":"https://n/2","title":[{"plain_text":"DB"}],"properties":{"Name":{"type":"title","title":{}}}},
         {"object":"page","id":"3","in_trash":true,"properties":{}},
         {"object":"page","id":"4","url":"https://n/4","properties":{"title":{"type":"title","title":[]}}}]}
        """#)
        let found = try await notion.search("hel")
        XCTAssertEqual(found.map(\.title), ["Hello", "DB", "Untitled"])
        XCTAssertEqual(found.map(\.isDatabase), [false, true, false])
        XCTAssertEqual(FakeNotion.asked[0].body["query"] as? String, "hel")
    }

    func testErrorsAreExplained() async {
        FakeNotion.answers["POST /v1/search"] = (401, #"{"object":"error","status":401,"code":"unauthorized","message":"API token is invalid."}"#)
        do { _ = try await notion.search("x"); XCTFail() } catch { XCTAssertEqual(error.localizedDescription, "Notion doesn't accept this key.") }
    }

    func testLongTextIsCutIntoPieces() throws {
        let text = String(repeating: "è👍🏽", count: 1500)
        let blocks = Notion.blocks(text, type: "quote")
        let rich = blocks.flatMap { (($0["quote"] as? [String: Any])?["rich_text"] as? [[String: Any]]) ?? [] }
        let pieces = rich.compactMap { ($0["text"] as? [String: Any])?["content"] as? String }
        XCTAssertEqual(pieces.joined(), text)
        XCTAssertTrue(pieces.allSatisfy { $0.utf16.count <= 2000 })
        XCTAssertEqual(Notion.blocks(String(repeating: "a", count: 300_000), type: "paragraph").count, 1)
    }
}
