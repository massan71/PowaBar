import SwiftUI
import AppKit

/// "Clips" in the sidebar: pieces of text kept in the space. Drop text here, click one to copy it, drag it into a page.
struct ClipsSection: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var store: Store
    @EnvironmentObject var clips: ClipStore
    @EnvironmentObject var history: ClipHistory
    @AppStorage("clipsShown") private var shown = true
    @AppStorage("clipsExpanded") private var expanded = true
    @AppStorage("clipHistory") private var historyOn = false
    @AppStorage("clipHistoryExpanded") private var historyExpanded = false
    @Local private var dropTarget = false

    var body: some View {
        if shown, let space = store.currentSpace {
            let list = clips.clips(in: space.id, of: store.library.spaces)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 0) {
                    SectionHeader(title: "Clips", count: list.count, expanded: $expanded)
                    Button { state.clipFromClipboard() } label: {
                        Image(systemName: "plus").font(.system(size: 10, weight: .semibold)).frame(width: 20, height: 20)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help("Keep the text on the clipboard (⌘⌃C)")
                    .padding(.trailing, 4)
                }
                if expanded {
                    if list.isEmpty {
                        Text("Drop text here, or press ⌘⌃C to keep what you copied.")
                            .font(.caption).foregroundStyle(.secondary).padding(.horizontal, 6).padding(.bottom, 4)
                    }
                    ForEach(list) { ClipRow(clip: $0) }
                    if historyOn && !history.items.isEmpty {
                        SectionHeader(title: "Copied lately", count: history.items.count, expanded: $historyExpanded)
                            .contextMenu { Button("Clear") { history.clear() } }
                        if historyExpanded { ForEach(history.items, id: \.self) { HistoryRow(text: $0) } }
                    }
                }
            }
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(dropTarget ? Color.accentColor.opacity(0.15) : .clear))
            .contentShape(Rectangle())
            .acceptsDrops { drop in
                let texts = drop.items.filter { !DragID.isInternal($0) }
                guard !texts.isEmpty else { return false }
                for t in texts { state.addClip(t, name: drop.names[t], to: space.id) }
                return true
            } isTargeted: { dropTarget = $0 }
            Divider().padding(.vertical, 6)
        }
    }
}

private struct ClipRowStyle: ViewModifier {
    @AppStorage("compactRows") private var compact = false
    let hover: Bool
    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 6)
            .frame(height: RowSize.height(compact))
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(hover ? Color.primary.opacity(0.08) : .clear))
            .contentShape(Rectangle())
    }
}

struct ClipRow: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var notion: Notion
    @AppStorage("compactRows") private var compact = false
    let clip: Clip
    @Local private var hover = false

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: clip.pinned ? "pin.fill" : clip.isCode ? "chevron.left.forwardslash.chevron.right" : "text.alignleft")
                .font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary).frame(width: 16)
            Text(clip.title)
                .font(.system(size: RowSize.font(compact) - (clip.isCode && clip.name == nil ? 1 : 0),
                              design: clip.isCode && clip.name == nil ? .monospaced : .default))
                .lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 0)
            if hover {
                Button { state.deleteClip(clip) } label: {
                    Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).frame(width: 16, height: 16)
                }
                .buttonStyle(.plain).foregroundStyle(.secondary).help("Delete")
            }
        }
        .modifier(ClipRowStyle(hover: hover))
        .onHover { hover = $0 }
        .onTapGesture { state.copyClip(clip.text) }
        .help(String(clip.text.prefix(800)) + "\n\nClick to copy, drag to paste")
        .draggable(clip.text)
        .contextMenu {
            Button("Copy") { state.copyClip(clip.text) }
            if let url = Browsers.normalizedURL(clip.text) { Button("Open Link") { state.open(url) } }
            Button("Edit…") { state.editClip(clip) }
            Button("Name…") { state.renameClip(clip) }
            if clip.name != nil { Button("Remove Name") { state.clips.change(clip.id) { $0.name = nil } } }
            Divider()
            Button(clip.pinned ? "Unpin" : "Keep at Top") { state.clips.change(clip.id) { $0.pinned.toggle() } }
            Button(clip.isCode ? "Show as Text" : "Show as Code") { state.clips.change(clip.id) { $0.code = !clip.isCode } }
            let others = state.store.library.spaces.filter { $0.id != clip.space }
            if !others.isEmpty {
                Menu("Move to Space") {
                    ForEach(others) { sp in Button(sp.name) { state.clips.change(clip.id) { $0.space = sp.id } } }
                }
            }
            if notion.isReady { Button("Send to Notion") { state.sendToNotion(clip) } }
            Divider()
            Button("Delete", role: .destructive) { state.deleteClip(clip) }
        }
    }
}

private struct HistoryRow: View {
    @EnvironmentObject var state: AppState
    @AppStorage("compactRows") private var compact = false
    let text: String
    @Local private var hover = false

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "clock").font(.system(size: 10)).foregroundStyle(.tertiary).frame(width: 16)
            Text(Clip.firstLine(text)).font(.system(size: RowSize.font(compact))).foregroundStyle(.secondary).lineLimit(1)
            Spacer(minLength: 0)
            if hover {
                Button { state.addClip(text) } label: {
                    Image(systemName: "plus").font(.system(size: 9, weight: .bold)).frame(width: 16, height: 16)
                }
                .buttonStyle(.plain).foregroundStyle(.secondary).help("Keep as a clip")
            }
        }
        .modifier(ClipRowStyle(hover: hover))
        .onHover { hover = $0 }
        .onTapGesture { state.copyClip(text) }
        .help(String(text.prefix(800)))
        .draggable(text)
    }
}

/// Row sizes of the sidebar's lists: normal or compact (Settings › General).
enum RowSize {
    static func height(_ compact: Bool) -> CGFloat { compact ? 22 : 28 }
    static func font(_ compact: Bool) -> CGFloat { compact ? 12 : 13 }
}
