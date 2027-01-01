import AppKit
import ScreenCaptureKit

/// Reads the colour of a browser window's top edge, and how round its corners are,
/// (Safari tints it per page, Chrome uses its theme)
/// so the attached sidebar can wear exactly the same colour. Needs Screen Recording; it only grabs a
/// thin strip of the browser's own window, never the screen.
@MainActor
enum ToolbarColor {
    private static var loggedNoAccess = false
    static var hasAccess: Bool { CGPreflightScreenCaptureAccess() }

    /// Shows the system prompt (first time) and adds the app to the Screen Recording list.
    @discardableResult
    static func requestAccess() -> Bool { CGRequestScreenCaptureAccess() }

    static func openSettings() {
        if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(u)
        }
    }

    /// `cgFrame` is in window-server coordinates (top-left origin), like SCWindow.frame.
    static func sample(pid: pid_t, cgFrame: CGRect, leftCorner: Bool) async -> (color: NSColor?, radius: CGFloat?)? {
        guard hasAccess else {
            if !loggedNoAccess { loggedNoAccess = true; BrowserAttach.log("toolbar colour: no Screen Recording access") }
            return nil
        }
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
            let candidates = content.windows.filter {
                $0.owningApplication?.processID == pid && $0.windowLayer == 0 && $0.frame.width > 200
            }
            func distance(_ w: SCWindow) -> CGFloat {
                abs(w.frame.minX - cgFrame.minX) + abs(w.frame.minY - cgFrame.minY)
                    + abs(w.frame.width - cgFrame.width) + abs(w.frame.height - cgFrame.height)
            }
            guard let win = candidates.min(by: { distance($0) < distance($1) }) else { return nil }

            let strip: CGFloat = 40
            let config = SCStreamConfiguration()
            config.sourceRect = CGRect(x: 0, y: 0, width: win.frame.width, height: strip)
            config.width = Int(win.frame.width)
            config.height = Int(strip)
            config.showsCursor = false
            config.backgroundColor = .clear
            config.ignoreShadowsSingleWindow = true
            let image = try await SCScreenshotManager.captureImage(
                contentFilter: SCContentFilter(desktopIndependentWindow: win), configuration: config)
            return (dominantColor(image, row: 5), cornerRadius(image, left: leftCorner))
        } catch {
            BrowserAttach.log("toolbar colour: \(error.localizedDescription)")
            return nil
        }
    }

    /// Radius of a top corner, from how much of it is transparent: a round corner leaves (1 - π/4)·r² uncovered.
    static func cornerRadius(_ image: CGImage, left: Bool) -> CGFloat? {
        let n = min(image.height, 40)
        guard image.width >= n * 2, n > 0,
              let corner = image.cropping(to: CGRect(x: left ? 0 : image.width - n, y: 0, width: n, height: n)) else { return nil }
        var px = [UInt8](repeating: 0, count: n * n * 4)
        guard let ctx = CGContext(data: &px, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.draw(corner, in: CGRect(x: 0, y: 0, width: n, height: n))
        let missing = stride(from: 3, to: px.count, by: 4).reduce(0.0) { $0 + 1 - Double(px[$1]) / 255 }
        let r = (missing / (1 - .pi / 4)).squareRoot().rounded()
        return (6...30).contains(r) ? r : nil
    }

    /// Most common colour along one row, skipping the rounded corners and the traffic lights.
    private static func dominantColor(_ image: CGImage, row: Int) -> NSColor? {
        let w = image.width, h = image.height
        guard w > 40, h > row else { return nil }
        var px = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        // CGContext rows start at the bottom.
        let y = h - 1 - row
        var counts: [UInt32: Int] = [:]
        for x in stride(from: w * 35 / 100, to: w * 97 / 100, by: 2) {
            let i = (y * w + x) * 4
            guard px[i + 3] > 250 else { continue }
            let key = UInt32(px[i]) << 16 | UInt32(px[i + 1]) << 8 | UInt32(px[i + 2])
            counts[key, default: 0] += 1
        }
        guard let (key, _) = counts.max(by: { $0.value < $1.value }) else { return nil }
        return NSColor(srgbRed: CGFloat((key >> 16) & 0xFF) / 255, green: CGFloat((key >> 8) & 0xFF) / 255,
                       blue: CGFloat(key & 0xFF) / 255, alpha: 1)
    }

    /// Relative luminance, to pick light or dark text on top of the colour.
    nonisolated static func isDark(_ c: NSColor) -> Bool {
        guard let s = c.usingColorSpace(.sRGB) else { return true }
        return 0.2126 * s.redComponent + 0.7152 * s.greenComponent + 0.0722 * s.blueComponent < 0.55
    }
}
