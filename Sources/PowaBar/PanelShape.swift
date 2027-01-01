import SwiftUI

/// Outline of the sidebar. Joined to a browser window, its inner edge wraps around the window's round
/// corners, so the two meet without a notch.
struct PanelShape: Shape, Equatable {
    enum Inner { case round, straight, joined }

    /// Covers the browser window's own hairline border, which would show as a seam.
    static let overlap: CGFloat = 1

    var radius: CGFloat
    var inner: Inner = .round
    /// The sidebar is on the left of the browser.
    var onLeft = true
    /// How far a straight edge goes on underneath the browser window while that moves.
    var under: CGFloat = 0

    /// How far the panel reaches past the browser window's edge: over it, to fill the notches at its corners, or under it.
    var reach: CGFloat { inner == .joined ? radius : under }

    func path(in rect: CGRect) -> Path {
        guard inner != .round else { return Path(roundedRect: rect, cornerRadius: radius, style: .continuous) }
        let bounds = CGRect(origin: .zero, size: rect.size)
        func outerRounded(_ r: CGRect) -> Path {
            UnevenRoundedRectangle(topLeadingRadius: radius, bottomLeadingRadius: radius, style: .circular).path(in: r)
        }
        var p = outerRounded(bounds)
        if inner == .joined {
            let edge = bounds.width - reach
            // Half a point rounder than the window, so antialiasing leaves no light line along the curve.
            let window = Path(roundedRect: CGRect(x: edge, y: 0, width: radius * 4, height: bounds.height),
                              cornerRadius: radius + 0.5, style: .circular)
            p = p.subtracting(window)
                .union(outerRounded(CGRect(x: 0, y: 0, width: edge + Self.overlap, height: bounds.height)))
        }
        let t = onLeft
            ? CGAffineTransform(translationX: rect.minX, y: rect.minY)
            : CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: rect.maxX, ty: rect.minY)
        return p.applying(t)
    }

    /// Stretchable mask for NSVisualEffectView, whose blur SwiftUI's clipShape does not clip.
    var mask: NSImage {
        let r = max(radius, 1) + 1
        let img = NSImage(size: NSSize(width: r * 2 + 2, height: r * 2 + 2), flipped: true) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.addPath(path(in: rect).cgPath)
            ctx.fillPath()
            return true
        }
        img.capInsets = NSEdgeInsets(top: r, left: r, bottom: r, right: r)
        img.resizingMode = .stretch
        return img
    }
}
