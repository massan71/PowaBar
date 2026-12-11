import SwiftUI

/// Under the search box: the Obsidian note(s) about the page in front, when there are any.
struct PageNoteBar: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var tabs: LiveTabsModel
    @EnvironmentObject var obsidian: Obsidian
    @Local private var hover = false

    /// The page in front of the browser the sidebar is with (first window = front window).
    private var page: LiveTab? {
        let bid = state.attachedBrowserID ?? state.lastBrowserID
        return tabs.tabs.first { $0.browserID == bid && $0.active }
    }

    var body: some View {
        let notes = obsidian.notes(for: page?.url)
        if let first = notes.first {
            HStack(spacing: 6) {
                Image(systemName: "note.text").foregroundStyle(Color.accentColor)
                Text(first.title).lineLimit(1).truncationMode(.tail)
                if notes.count > 1 {
                    Text("+\(notes.count - 1)").font(.system(size: 10)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Text("Note").font(.system(size: 9, weight: .medium)).foregroundStyle(.secondary)
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .background(Capsule().fill(Color.primary.opacity(0.08)))
            }
            .font(.system(size: 12))
            .padding(.horizontal, 8)
            .frame(height: 26)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.accentColor.opacity(hover ? 0.18 : 0.1)))
            .contentShape(Rectangle())
            .onHover { hover = $0 }
            .onTapGesture { obsidian.open(first) }
            .help("Open the note about this page in Obsidian\n\(first.folder.isEmpty ? "" : first.folder + "/")\(first.title).md")
            .contextMenu {
                ForEach(notes) { n in Button("Open “\(n.title)”") { obsidian.open(n) } }
                Divider()
                Button("Add Selected Text  ⌘⌃N") { state.noteOnFrontmostPage() }
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: first.path)]) }
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 6)
        }
    }
}
