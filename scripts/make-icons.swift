// Generates the app icon (Resources/AppIcon.icns) and the menu bar icon
// (Resources/MenuBarIcon.png, MenuBarIcon@2x.png) from code, so they can be tweaked and rebuilt.
//
//   swift scripts/make-icons.swift
//
import AppKit

let root = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : FileManager.default.currentDirectoryPath)
let resources = root.appendingPathComponent("Resources")

func color(_ hex: UInt32, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: a)
}

func render(pixels: Int, _ draw: (CGFloat) -> Void) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGraphicsContext.current?.imageInterpolation = .high
    draw(CGFloat(pixels))
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

func save(_ rep: NSBitmapImageRep, _ url: URL) {
    try! rep.representation(using: .png, properties: [:])!.write(to: url)
}

func rounded(_ r: NSRect, _ radius: CGFloat) -> NSBezierPath { NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius) }

// MARK: - App icon (designed on a 1024 grid, y up)

func drawAppIcon(_ size: CGFloat) {
    let s = size / 1024
    func R(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> NSRect { NSRect(x: x * s, y: y * s, width: w * s, height: h * s) }

    // Squircle tile with a soft drop shadow (macOS icon grid: 824 pt body, 100 pt margin).
    let tile = R(100, 100, 824, 824)
    let tilePath = rounded(tile, 185 * s)
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
    shadow.shadowBlurRadius = 24 * s
    shadow.shadowOffset = NSSize(width: 0, height: -10 * s)
    shadow.set()
    color(0x1E1B4B).setFill()
    tilePath.fill()
    NSGraphicsContext.restoreGraphicsState()

    NSGraphicsContext.saveGraphicsState()
    tilePath.addClip()
    NSGradient(colors: [color(0x312E81), color(0x1E1B4B), color(0x0F172A)], atLocations: [0, 0.55, 1],
               colorSpace: .sRGB)!.draw(in: tile, angle: -60)
    // Top sheen.
    NSGradient(starting: NSColor.white.withAlphaComponent(0.14), ending: NSColor.white.withAlphaComponent(0))!
        .draw(in: R(100, 560, 824, 364), angle: -90)
    NSGraphicsContext.restoreGraphicsState()

    // Browser window.
    let win = R(196, 250, 632, 520)
    NSGraphicsContext.saveGraphicsState()
    let ws = NSShadow()
    ws.shadowColor = NSColor.black.withAlphaComponent(0.35)
    ws.shadowBlurRadius = 30 * s
    ws.shadowOffset = NSSize(width: 0, height: -12 * s)
    ws.set()
    color(0xF8FAFC).setFill()
    rounded(win, 58 * s).fill()
    NSGraphicsContext.restoreGraphicsState()

    // Sidebar inside the window.
    let side = R(222, 276, 186, 468)
    NSGradient(colors: [color(0x8B6CFF), color(0x5B7CFF)], atLocations: [0, 1], colorSpace: .sRGB)!
        .draw(in: rounded(side, 36 * s), angle: -90)

    // Sidebar rows: a space dot + title, then links.
    NSColor.white.setFill()
    NSBezierPath(ovalIn: R(248, 680, 34, 34)).fill()
    NSColor.white.withAlphaComponent(0.95).setFill()
    rounded(R(294, 686, 86, 22), 11 * s).fill()
    let rows: [(CGFloat, CGFloat, CGFloat)] = [(600, 132, 0.9), (548, 108, 0.75), (496, 122, 0.75), (444, 96, 0.75)]
    for (y, w, a) in rows {
        NSColor.white.withAlphaComponent(a).setFill()
        rounded(R(248, y, 22, 22), 6 * s).fill()
        rounded(R(280, y, w - 32, 22), 11 * s).fill()
    }
    // Space switcher dots at the bottom of the sidebar.
    for (i, a) in [1.0, 0.55, 0.55].enumerated() {
        NSColor.white.withAlphaComponent(CGFloat(a)).setFill()
        NSBezierPath(ovalIn: R(250 + CGFloat(i) * 40, 302, 22, 22)).fill()
    }

    // Page content.
    color(0xE2E8F0).setFill()
    rounded(R(438, 676, 300, 34), 17 * s).fill()        // address bar
    color(0xC7D2FE).setFill()
    rounded(R(438, 486, 362, 160), 24 * s).fill()       // hero block
    color(0xE2E8F0).setFill()
    for (y, w) in [(440, 330), (398, 280), (356, 310), (314, 220)] as [(CGFloat, CGFloat)] {
        rounded(R(438, y, w, 20), 10 * s).fill()
    }
}

// MARK: - Menu bar icon (template: black on transparent, 18 pt)

func drawMenuBarIcon(_ size: CGFloat) {
    let s = size / 18
    NSColor.black.setStroke()
    NSColor.black.setFill()
    let frame = NSRect(x: 1.75 * s, y: 3.25 * s, width: 14.5 * s, height: 11.5 * s)
    let outline = rounded(frame, 3 * s)
    outline.lineWidth = 1.5 * s
    outline.stroke()
    // Filled sidebar on the left, inset from the outline.
    let bar = NSRect(x: 3.75 * s, y: 5.25 * s, width: 4 * s, height: 7.5 * s)
    rounded(bar, 1.2 * s).fill()
}

// MARK: - Output

let iconset = FileManager.default.temporaryDirectory.appendingPathComponent("AppIcon.iconset")
try? FileManager.default.removeItem(at: iconset)
try! FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    save(render(pixels: base, drawAppIcon), iconset.appendingPathComponent("icon_\(base)x\(base).png"))
    save(render(pixels: base * 2, drawAppIcon), iconset.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
save(render(pixels: 1024, drawAppIcon), resources.appendingPathComponent("AppIcon-1024.png"))

let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", iconset.path, "-o", resources.appendingPathComponent("AppIcon.icns").path]
try! iconutil.run()
iconutil.waitUntilExit()

save(render(pixels: 18, drawMenuBarIcon), resources.appendingPathComponent("MenuBarIcon.png"))
save(render(pixels: 36, drawMenuBarIcon), resources.appendingPathComponent("MenuBarIcon@2x.png"))
print("Wrote AppIcon.icns, AppIcon-1024.png, MenuBarIcon.png, MenuBarIcon@2x.png to \(resources.path)")
