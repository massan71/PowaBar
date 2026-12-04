import AppKit
import SwiftUI
import WebKit

/// Peek: resting the pointer on a pinned tile shows the live page in a small window beside the
/// sidebar, without switching browser. The pointer can move into it (to scroll, or sign in once);
/// it goes away when the pointer leaves both. Pages stay loaded for a while, so the next peek is instant.
final class PinPreview: NSObject, WKNavigationDelegate {
    private unowned let state: AppState
    private var panel: PreviewPanel?
    private var pages: [UUID: (view: WKWebView, loaded: Date)] = [:]
    private var recent: [UUID] = []
    private var showWork: DispatchWorkItem?
    private var hideWork: DispatchWorkItem?
    private(set) var current: UUID?
    private let size = NSSize(width: 460, height: 340)
    private let keep = 6

    init(state: AppState) { self.state = state }

    var frame: NSRect? { current == nil ? nil : panel?.frame }

    /// From the tile's onHover.
    func hover(_ node: Node, inside: Bool) {
        guard Prefs.pinPreview else { return }
        if inside {
            hideWork?.cancel()
            guard current != node.id else { return }
            showWork?.cancel()
            let w = DispatchWorkItem { [weak self] in self?.show(node) }
            showWork = w
            // Slower the first time, so passing over the tiles doesn't flash previews.
            DispatchQueue.main.asyncAfter(deadline: .now() + (current == nil ? 0.7 : 0.15), execute: w)
        } else {
            showWork?.cancel()
            scheduleHide()
        }
    }

    fileprivate func pointerInPreview(_ inside: Bool) {
        if inside { hideWork?.cancel() } else { scheduleHide() }
    }

    private func scheduleHide() {
        hideWork?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let self, let p = self.panel else { return }
            if p.frame.insetBy(dx: -2, dy: -2).contains(NSEvent.mouseLocation) { return }
            self.hide()
        }
        hideWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: w)
    }

    func hide() {
        showWork?.cancel()
        hideWork?.cancel()
        current = nil
        panel?.orderOut(nil)
    }

    func peek(_ node: Node) { show(node) }

    private func show(_ node: Node) {
        guard state.sidebar.isVisible, let s = node.url, let url = URL(string: s) else { return }
        let sidebar = state.sidebar.panel.frame
        guard let screen = NSScreen.screens.first(where: { $0.frame.intersects(sidebar) }) ?? NSScreen.main else { return }

        let web = page(for: node, url: url)
        let p = panel ?? PreviewPanel()
        panel = p
        p.contentView = NSHostingView(rootView: PreviewView(node: node, web: web, owner: self).environmentObject(state))

        let vis = screen.visibleFrame
        var x = Prefs.side == .left ? sidebar.maxX + 8 : sidebar.minX - 8 - size.width
        x = min(max(x, vis.minX + 4), vis.maxX - size.width - 4)
        var y = NSEvent.mouseLocation.y - size.height + 40
        y = min(max(y, vis.minY + 4), vis.maxY - size.height - 4)
        p.setFrame(NSRect(origin: NSPoint(x: x, y: y), size: size), display: true)
        p.orderFrontRegardless()
        current = node.id
    }

    private func page(for node: Node, url: URL) -> WKWebView {
        recent.removeAll { $0 == node.id }
        recent.append(node.id)
        if recent.count > keep {
            let old = recent.removeFirst()
            pages[old] = nil
        }
        if let cached = pages[node.id], cached.view.url?.host == url.host {
            if Date().timeIntervalSince(cached.loaded) > 60 {
                cached.view.reload()
                pages[node.id]?.loaded = Date()
            }
            return cached.view
        }
        let cfg = WKWebViewConfiguration()
        cfg.applicationNameForUserAgent = "Version/18.0 Safari/605.1.15"
        let v = WKWebView(frame: NSRect(origin: .zero, size: size), configuration: cfg)
        v.navigationDelegate = self
        v.pageZoom = 0.8
        v.allowsBackForwardNavigationGestures = true
        v.load(URLRequest(url: url))
        pages[node.id] = (v, Date())
        return v
    }

    func open(_ node: Node) {
        hide()
        state.openPinned(node)
    }

    // Self-signed certificates are accepted on the local network only, as everywhere in PowaBar.
    func webView(_ webView: WKWebView, didReceive challenge: URLAuthenticationChallenge,
                 completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        let space = challenge.protectionSpace
        if space.authenticationMethod == NSURLAuthenticationMethodServerTrust, LocalTrustDelegate.isPrivate(space.host),
           let trust = space.serverTrust {
            completionHandler(.useCredential, URLCredential(trust: trust))
        } else {
            completionHandler(.performDefaultHandling, nil)
        }
    }
}

/// Can take the keyboard (to sign in) without making PowaBar the active app.
final class PreviewPanel: NSPanel {
    init() {
        super.init(contentRect: .zero, styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
                   backing: .buffered, defer: false)
        isFloatingPanel = true
        level = .floating
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .transient]
    }
    override var canBecomeKey: Bool { true }
}

private struct PreviewView: View {
    let node: Node
    let web: WKWebView
    let owner: PinPreview

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 7) {
                Favicon(url: node.url, size: 14)
                Text(node.name).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                Text(Browsers.host(node.url)).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                Button { web.reload() } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.borderless).help("Reload")
                Button("Open") { owner.open(node) }
                    .buttonStyle(.borderless).help("Open in the browser")
            }
            .padding(.horizontal, 10)
            .frame(height: 30)
            Divider()
            WebHost(web: web)
        }
        .background(VisualEffect(material: .popover, corners: .all(12)))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.12), lineWidth: 1))
        .onHover { owner.pointerInPreview($0) }
    }
}

private struct WebHost: NSViewRepresentable {
    let web: WKWebView
    func makeNSView(context: Context) -> WKWebView { web }
    func updateNSView(_ v: WKWebView, context: Context) {}
}
