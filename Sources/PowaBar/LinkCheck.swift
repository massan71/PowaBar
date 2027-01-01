import AppKit
import SwiftUI

/// Finds links saved more than once and links whose page is gone.
@MainActor
final class LinkCheck: ObservableObject {
    struct Item: Identifiable { let node: Node; let path: String; var id: UUID { node.id } }
    enum Result: Equatable { case ok, gone(String), unsure(String), skipped }

    @Published private(set) var results: [UUID: Result] = [:]
    @Published private(set) var checked = 0
    @Published private(set) var total = 0
    @Published private(set) var running = false
    @Published private(set) var problem: String?
    private var task: Task<Void, Never>?

    nonisolated static func items(_ library: Library) -> [Item] {
        library.spaces.flatMap { s in
            s.items.flattenedLinks().map { Item(node: $0.node, path: ([s.name] + $0.path).joined(separator: " › ")) }
        }
    }

    /// Same page: host without www, path without the last slash, same query and #part. http and https count as one.
    nonisolated static func key(_ url: String?) -> String? {
        guard let url, let c = URLComponents(string: url), var host = c.host?.lowercased(), !host.isEmpty else { return nil }
        if host.hasPrefix("www.") { host.removeFirst(4) }
        var path = c.percentEncodedPath
        while path.hasSuffix("/") { path.removeLast() }
        return host + (c.port.map { ":\($0)" } ?? "") + path + (c.percentEncodedQuery.map { "?" + $0 } ?? "") + (c.percentEncodedFragment.map { "#" + $0 } ?? "")
    }

    /// Groups of links to the same page, in the order of the sidebar.
    nonisolated static func duplicates(_ library: Library) -> [[Item]] {
        var order: [String] = []
        var groups: [String: [Item]] = [:]
        for i in items(library) {
            guard let k = key(i.node.url) else { continue }
            if groups[k] == nil { order.append(k) }
            groups[k, default: []].append(i)
        }
        return order.compactMap { groups[$0]!.count > 1 ? groups[$0] : nil }
    }

    func stop() { task?.cancel(); running = false }

    func start(_ library: Library) {
        task?.cancel()
        let items = Self.items(library)
        results = [:]; checked = 0; total = items.count; problem = nil; running = true
        task = Task {
            await withTaskGroup(of: (UUID, Result?).self) { group in
                var next = items.makeIterator()
                func launch() {
                    guard let i = next.next() else { return }
                    group.addTask { (i.id, await Self.check(i.node.url ?? "")) }
                }
                for _ in 0..<8 { launch() }
                for await (id, r) in group {
                    if Task.isCancelled { return }
                    guard let r else {          // this Mac is offline: nothing can be said about any page
                        problem = "This Mac seems to be offline."
                        group.cancelAll(); break
                    }
                    results[id] = r
                    checked += 1
                    launch()
                }
            }
            if !Task.isCancelled { running = false }
        }
    }

    /// Only a clear answer counts as gone: "not found", "gone", or a site whose name no longer exists.
    /// nil = no network.
    nonisolated static func check(_ address: String, session: URLSession = LocalTrustDelegate.session) async -> Result? {
        guard let url = URL(string: address), let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = url.host, !LocalTrustDelegate.isPrivate(host) else { return .skipped }
        var last = Result.unsure("No answer")
        for method in ["HEAD", "GET"] {     // some servers answer HEAD wrongly
            var req = URLRequest(url: url, timeoutInterval: 12)
            req.httpMethod = method
            do {
                let code: Int
                if method == "HEAD" {
                    code = (try await session.data(for: req).1 as? HTTPURLResponse)?.statusCode ?? 0
                } else {
                    let (bytes, response) = try await session.bytes(for: req)   // the headers are enough
                    bytes.task.cancel()
                    code = (response as? HTTPURLResponse)?.statusCode ?? 0
                }
                last = verdict(code)
                if last == .ok { return .ok }
            } catch let e as URLError {
                switch e.code {
                case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed: return nil
                case .cannotFindHost, .dnsLookupFailed: return .gone("The site no longer exists")
                case .timedOut: return .unsure("No answer")
                default: last = .unsure("Couldn't connect")
                }
            } catch { last = .unsure("Couldn't connect") }
        }
        return last
    }

    nonisolated static func verdict(_ code: Int) -> Result {
        switch code {
        case 404: return .gone("Page not found")
        case 410: return .gone("Page removed")
        case 500...: return .unsure("The site has a problem (\(code))")
        case 0: return .unsure("No answer")
        default: return .ok     // 401, 403 and the like: the page is there, for someone signed in
        }
    }
}

/// The "Clean Up Links" window.
struct CleanUpView: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var store: Store
    @StateObject private var check = LinkCheck()

    var body: some View {
        let groups = LinkCheck.duplicates(store.library)
        let all = LinkCheck.items(store.library)
        let gone = all.filter { if case .gone = check.results[$0.id] { return true }; return false }
        let unsure = all.filter { if case .unsure = check.results[$0.id] { return true }; return false }
        let skipped = check.results.values.filter { $0 == .skipped }.count
        Form {
            Section(header: SectionLabel("Saved more than once", "doc.on.doc")) {
                if groups.isEmpty { Text("No duplicates.").foregroundStyle(.secondary) }
                ForEach(groups, id: \.first!.id) { g in
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(g) { row($0, note: nil) }
                    }
                }
                if !groups.isEmpty {
                    Button("Keep the First of Each, Delete \(groups.reduce(0) { $0 + $1.count - 1 })") {
                        state.delete(Set(groups.flatMap { $0.dropFirst().map(\.id) }))
                    }
                    Text("The first is the one highest in the sidebar. ⌘Z in the sidebar brings the others back.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Section(header: SectionLabel("Pages that are gone", "link")) {
                HStack {
                    Button(check.running ? "Stop" : "Check \(all.count) Links") { check.running ? check.stop() : check.start(store.library) }
                    if check.running { ProgressView(value: Double(check.checked), total: Double(max(check.total, 1))) }
                }
                if let p = check.problem { Label(p, systemImage: "wifi.slash").foregroundStyle(.orange) }
                ForEach(gone) { i in row(i, note: note(i)) }
                if !check.running && check.checked > 0 && check.checked == check.total && gone.isEmpty && check.problem == nil {
                    Text("Every page that answered is still there.").foregroundStyle(.secondary)
                }
                if gone.count > 1 { Button("Delete These \(gone.count)") { state.delete(Set(gone.map(\.id))) } }
                if !unsure.isEmpty {
                    DisclosureGroup("No clear answer from \(unsure.count)") { ForEach(unsure) { i in row(i, note: note(i)) } }
                }
                Text("Asks each saved site whether the page still exists."
                     + (skipped > 0 ? " \(skipped) on your own network or not on the web were left out." : " Addresses on your own network are left out."))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(minWidth: 520, minHeight: 460)
        .onDisappear { check.stop() }
    }

    private func note(_ i: LinkCheck.Item) -> String? {
        switch check.results[i.id] { case .gone(let s), .unsure(let s): return s; default: return nil }
    }

    private func row(_ i: LinkCheck.Item, note: String?) -> some View {
        HStack {
            Favicon(url: i.node.url)
            VStack(alignment: .leading, spacing: 1) {
                Text(i.node.name).lineLimit(1)
                Text([note, i.path, i.node.url].compactMap { $0 }.joined(separator: "  ·  "))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            Button("Open") { if let u = i.node.url.flatMap(URL.init(string:)) { state.open(u) } }
            Button("Delete") { state.delete(i.node) }
        }
    }
}
