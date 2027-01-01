import XCTest
import SwiftUI
@testable import PowaBar

final class ShapeTests: XCTestCase {
    /// 300 pt of sidebar plus the 16 pt that reach around the window's corners.
    private let frame = CGRect(x: 0, y: 0, width: 316, height: 500)

    func testJoinedEdgeFillsTheNotchesOnly() {
        let p = PanelShape(radius: 16, inner: .joined).path(in: frame)
        XCTAssertFalse(p.contains(CGPoint(x: 0.5, y: 0.5)), "outer corner is round")
        XCTAssertTrue(p.contains(CGPoint(x: 299, y: 250)))
        XCTAssertTrue(p.contains(CGPoint(x: 303, y: 1)), "notch above the window's corner")
        XCTAssertTrue(p.contains(CGPoint(x: 303, y: 499)), "notch below the window's corner")
        XCTAssertFalse(p.contains(CGPoint(x: 310, y: 250)), "the page stays uncovered")
    }

    func testGoesOnUnderTheBrowserWhileItMoves() {
        let shape = PanelShape(radius: 16, inner: .straight, under: 240)
        XCTAssertEqual(shape.reach, 240)
        let p = shape.path(in: CGRect(x: 0, y: 0, width: 540, height: 500))
        XCTAssertFalse(p.contains(CGPoint(x: 0.5, y: 0.5)))
        for y in [1.0, 250, 499] { XCTAssertTrue(p.contains(CGPoint(x: 539, y: y))) }
    }

    func testRightSideIsMirrored() {
        let p = PanelShape(radius: 16, inner: .joined, onLeft: false).path(in: frame)
        XCTAssertFalse(p.contains(CGPoint(x: 315.5, y: 0.5)))
        XCTAssertTrue(p.contains(CGPoint(x: 13, y: 1)))
        XCTAssertFalse(p.contains(CGPoint(x: 6, y: 250)))
    }

    @MainActor func testMeasuresCornerRadius() throws {
        for r: CGFloat in [10, 16, 26] {
            let ctx = try XCTUnwrap(CGContext(data: nil, width: 400, height: 200, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            ctx.addPath(CGPath(roundedRect: CGRect(x: 0, y: 0, width: 400, height: 200), cornerWidth: r, cornerHeight: r, transform: nil))
            ctx.fillPath()
            let image = try XCTUnwrap(ctx.makeImage())
            XCTAssertEqual(ToolbarColor.cornerRadius(image, left: true), r)
            XCTAssertEqual(ToolbarColor.cornerRadius(image, left: false), r)
        }
    }
}
