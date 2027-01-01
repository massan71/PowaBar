import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// What was dropped: internal drag ids (see DragID) or addresses, with the title the browser gave each address.
struct Dropped {
    var items: [String] = []
    var names: [String: String] = [:]

    static let types: [UTType] = [.utf8PlainText, .url]
    /// The pasteboard of the drag in progress.
    static var pasteboard: () -> NSPasteboard = { NSPasteboard(name: .drag) }

    /// Reads the drag pasteboard itself. Safari adds a file promise (a .webloc) to the links it drags,
    /// and SwiftUI's own String/URL loading then comes back empty.
    static func read(_ pb: NSPasteboard) -> Dropped {
        var out = Dropped()
        for item in pb.pasteboardItems ?? [] {
            let text = item.string(forType: .string)
            if let text, DragID.isInternal(text) {
                out.items.append(text)
            } else if let url = item.string(forType: .URL), !url.isEmpty {
                // Preferred over the text, which may be just the page's title.
                out.items.append(url)
                let name = (item.string(forType: NSPasteboard.PasteboardType("public.url-name")) ?? "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !name.isEmpty && name != url { out.names[url] = name }
            } else if let text, !text.isEmpty {
                out.items.append(text)
            }
        }
        return out
    }

    /// Hands the dropped items to `use`. Falls back to the item providers when the pasteboard has nothing readable.
    static func take(_ info: DropInfo, _ use: @escaping (Dropped) -> Bool) -> Bool {
        let pb = pasteboard()
        let found = read(pb)
        BrowserAttach.log("drop: \(found.items.count) item(s), \(found.names.count) named, types \((pb.types ?? []).map(\.rawValue))")
        if !found.items.isEmpty { return use(found) }
        let providers = info.itemProviders(for: types)
        guard !providers.isEmpty else { return false }
        Task { @MainActor in
            var out = Dropped()
            for p in providers { if let s = await string(from: p) { out.items.append(s) } }
            BrowserAttach.log("drop: \(out.items.count) item(s) from providers")
            _ = use(out)
        }
        return true
    }

    private static func string(from p: NSItemProvider) async -> String? {
        await withCheckedContinuation { c in
            if p.canLoadObject(ofClass: URL.self) {
                _ = p.loadObject(ofClass: URL.self) { u, _ in c.resume(returning: u?.absoluteString) }
            } else {
                _ = p.loadObject(ofClass: String.self) { s, _ in c.resume(returning: s) }
            }
        }
    }
}

private struct AreaDrop: DropDelegate {
    let targeted: (Bool) -> Void
    let use: (Dropped) -> Bool

    func validateDrop(info: DropInfo) -> Bool { info.hasItemsConforming(to: Dropped.types) }
    func dropEntered(info: DropInfo) { targeted(true) }
    func dropExited(info: DropInfo) { targeted(false) }
    func performDrop(info: DropInfo) -> Bool {
        targeted(false)
        return Dropped.take(info, use)
    }
}

extension View {
    /// Accepts links from browsers and the sidebar's own items anywhere on this view.
    func acceptsDrops(_ use: @escaping (Dropped) -> Bool, isTargeted: @escaping (Bool) -> Void = { _ in }) -> some View {
        onDrop(of: Dropped.types, delegate: AreaDrop(targeted: isTargeted, use: use))
    }
}
