import XCTest
import SwiftUI
@testable import PowaBar

/// The sidebar at its narrowest, with every optional button showing.
final class LayoutTests: XCTestCase {
    @MainActor func testNarrowSidebarKeepsItsMarginsAndCorners() async throws {
        let dir = TestData.dir
        defer { ["notionTarget", "obsidianVault"].forEach(UserDefaults.standard.removeObject) }
        let state = AppState(notion: Notion(key: { "k" }))
        guard state.store.fileURL.path.hasPrefix(dir.path) else { return XCTFail("not the temporary library") }
        state.notion.start()
        state.notion.target = .init(id: "x", title: "X", isDatabase: false)
        XCTAssertTrue(state.notion.isReady)
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("vault"), withIntermediateDirectories: true)
        UserDefaults.standard.set(dir.appendingPathComponent("vault").path, forKey: "obsidianVault")
        state.obsidian.start()
        XCTAssertTrue(state.obsidian.isReady)
        state.store.update { $0.spaces[0].name = "Personal and other things" }
        state.store.currentSpaceID = state.store.library.spaces[0].id
        for width in [220.0, 243, 300] {
            let view = SidebarView()
                .environmentObject(state).environmentObject(state.store).environmentObject(state.tabs)
                .environmentObject(state.pinStatus).environmentObject(state.obsidian).environmentObject(state.clips)
                .environmentObject(state.clipHistory).environmentObject(state.notion).environmentObject(state.updates)
            let host = NSHostingView(rootView: view)
            host.sizingOptions = []
            let win = NSWindow(contentRect: NSRect(x: -5000, y: -5000, width: width, height: 400), styleMask: .borderless, backing: .buffered, defer: false)
            win.isReleasedWhenClosed = false
            win.isOpaque = false
            win.backgroundColor = .clear
            win.contentView = host
            win.orderFrontRegardless()
            defer { win.orderOut(nil) }
            try await Task.sleep(nanoseconds: 400_000_000)
            let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            if let out = ProcessInfo.processInfo.environment["SHOTS"] {
                try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(out)/w\(Int(width)).png"))
            }
            let w = rep.pixelsWide, h = rep.pixelsHigh
            for (x, y) in [(0, 0), (w - 1, 0), (0, h - 1), (w - 1, h - 1)] {
                XCTAssertLessThan(rep.colorAt(x: x, y: y)?.alphaComponent ?? 1, 0.1, "corner \(x),\(y) is square at \(width)")
            }
        }
    }
}
