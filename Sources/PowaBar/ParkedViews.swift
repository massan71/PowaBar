import SwiftUI
import AppKit

/// "Parked" in the sidebar: tabs Tab Parking closed, newest first.
struct ParkedSection: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var store: Store
    @AppStorage("parkedExpanded") private var expanded = false

    var body: some View {
        let parked = store.library.parked
        if !parked.isEmpty {
            SectionHeader(title: "Parked", count: parked.count, expanded: $expanded)
                .contextMenu {
                    Button("Reopen All") { state.parking.reopenAll() }
                    Divider()
                    Button("Empty Parked List", role: .destructive) { state.parking.clear() }
                }
            if expanded {
                ForEach(parked) { ParkedRow(item: $0) }
            }
            Divider().padding(.vertical, 6)
        }
    }
}

struct ParkedRow: View {
    @EnvironmentObject var state: AppState
    let item: ParkedTab
    @AppStorage("compactRows") private var compact = false
    @Local private var hover = false

    private var age: String {
        let s = Date().timeIntervalSince(item.parkedAt)
        if s < 3600 { return "\(max(1, Int(s / 60)))m" }
        if s < 86400 { return "\(Int(s / 3600))h" }
        return "\(Int(s / 86400))d"
    }

    var body: some View {
        HStack(spacing: 7) {
            Favicon(url: item.url)
            Text(item.displayTitle).lineLimit(1).truncationMode(.tail).foregroundStyle(.secondary)
            Spacer(minLength: 0)
            if hover {
                Button { state.parking.remove(item.id) } label: {
                    Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).frame(width: 16, height: 16)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("Forget")
            } else {
                Text(age).font(.system(size: 10)).foregroundStyle(.tertiary)
            }
        }
        .font(.system(size: RowSize.font(compact)))
        .padding(.horizontal, 6)
        .frame(height: RowSize.height(compact))
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(hover ? Color.primary.opacity(0.08) : .clear))
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .onTapGesture { state.parking.reopen(item) }
        .help("\(item.url)\nParked from \(Browsers.name(item.browserID)) · click to reopen")
        .draggable(item.url)
        .contextMenu {
            Button("Reopen") { state.parking.reopen(item) }
            Menu("Reopen In") {
                ForEach(Browsers.installed) { b in Button(b.name) { state.parking.reopen(item, in: b.bundleID) } }
            }
            Button("Pin to Top") { state.parking.pin(item) }
            Menu("Save to Space") {
                ForEach(state.store.library.spaces) { sp in Button(sp.name) { state.parking.save(item, spaceID: sp.id) } }
            }
            Button("Copy Address") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(item.url, forType: .string)
            }
            Divider()
            Button("Forget") { state.parking.remove(item.id) }
        }
    }
}
