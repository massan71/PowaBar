import Foundation
@testable import PowaBar

/// One temporary folder for every test that needs a library: the app opens its library once per run.
enum TestData {
    static let dir: URL = {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("PowaBarTests-\(UUID().uuidString)")
        setenv("POWABAR_DATA_DIR", d.path, 1)
        atexit { try? FileManager.default.removeItem(at: TestData.dir) }
        return d
    }()
}
