import Foundation

enum NodeKind: String, Codable { case link, folder }

/// A saved item in a space: either a link or a folder of more items.
struct Node: Codable, Identifiable, Hashable {
    var id: UUID
    var kind: NodeKind
    var name: String
    var url: String?
    var notes: String?
    var children: [Node]?
    var expanded: Bool
    var createdAt: Date
    /// Folders: an SF Symbol and a colour of their own. nil = the usual folder in the space's colour.
    var symbol: String?
    var colorHex: String?
    /// A browser window saved as a folder: it reopens as a window of its own.
    var tabSet: Bool?

    init(id: UUID = UUID(), kind: NodeKind, name: String, url: String? = nil, notes: String? = nil,
         children: [Node]? = nil, expanded: Bool = true, createdAt: Date = Date()) {
        self.id = id
        self.kind = kind
        self.name = name
        self.url = url
        self.notes = notes
        self.children = kind == .folder ? (children ?? []) : nil
        self.expanded = expanded
        self.createdAt = createdAt
    }

    static func link(_ name: String, url: String) -> Node { Node(kind: .link, name: name, url: url) }
    static func folder(_ name: String, children: [Node] = []) -> Node { Node(kind: .folder, name: name, children: children) }

    enum CodingKeys: String, CodingKey { case id, kind, name, url, notes, children, expanded, createdAt, symbol, colorHex, tabSet }

    // Lenient decoding so the JSON file can be edited by hand (or by an agent) safely.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        url = try c.decodeIfPresent(String.self, forKey: .url)
        children = try c.decodeIfPresent([Node].self, forKey: .children)
        kind = try c.decodeIfPresent(NodeKind.self, forKey: .kind) ?? (children != nil ? .folder : .link)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? (url ?? "Untitled")
        notes = try c.decodeIfPresent(String.self, forKey: .notes)
        expanded = try c.decodeIfPresent(Bool.self, forKey: .expanded) ?? true
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        symbol = try c.decodeIfPresent(String.self, forKey: .symbol)
        colorHex = try c.decodeIfPresent(String.self, forKey: .colorHex)
        tabSet = try c.decodeIfPresent(Bool.self, forKey: .tabSet)
        if kind == .folder && children == nil { children = [] }
        if kind == .link { children = nil }
    }
}

struct Space: Codable, Identifiable, Hashable {
    var id: UUID
    var name: String
    var symbol: String
    var colorHex: String
    /// Bundle id of the browser links in this space open in. nil = app default.
    var browserBundleID: String?
    var items: [Node]
    /// When PowaBar switches to this space by itself (network, display, time). nil = never.
    var rules: SpaceRules?

    init(id: UUID = UUID(), name: String, symbol: String = "circle.grid.2x2", colorHex: String = "#7C5CFF",
         browserBundleID: String? = nil, items: [Node] = []) {
        self.id = id
        self.name = name
        self.symbol = symbol
        self.colorHex = colorHex
        self.browserBundleID = browserBundleID
        self.items = items
    }

    enum CodingKeys: String, CodingKey { case id, name, symbol, colorHex, browserBundleID, items, rules }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "Space"
        symbol = try c.decodeIfPresent(String.self, forKey: .symbol) ?? "circle.grid.2x2"
        colorHex = try c.decodeIfPresent(String.self, forKey: .colorHex) ?? "#7C5CFF"
        browserBundleID = try c.decodeIfPresent(String.self, forKey: .browserBundleID)
        items = try c.decodeIfPresent([Node].self, forKey: .items) ?? []
        rules = try? c.decodeIfPresent(SpaceRules.self, forKey: .rules)
        if rules?.isEmpty == true { rules = nil }
    }
}

/// A network the user named, recognised by its router (the gateway's hardware address).
struct KnownNetwork: Codable, Hashable, Identifiable {
    var id: String
    var name: String
}

/// Conditions for switching to a space by itself. Every condition that is set must hold.
struct SpaceRules: Codable, Hashable {
    /// Any of these networks.
    var networks: [KnownNetwork] = []
    /// Any of these displays connected (by name).
    var displays: [String] = []
    /// Weekdays, Calendar numbering: 1 = Sunday … 7 = Saturday. Empty = every day.
    var days: [Int] = []
    /// Minutes after midnight. Both nil = all day; from > to spans midnight.
    var fromMinute: Int?
    var toMinute: Int?

    init() {}

    var hasTime: Bool { fromMinute != nil && toMinute != nil }
    var isEmpty: Bool { networks.isEmpty && displays.isEmpty && days.isEmpty && !hasTime }
    /// More conditions = more specific; the most specific matching space wins.
    var specificity: Int { [!networks.isEmpty, !displays.isEmpty, !days.isEmpty, hasTime].filter { $0 }.count }

    func matches(network: String?, displays connected: [String], date: Date, calendar: Calendar = .current) -> Bool {
        if !networks.isEmpty && !networks.contains(where: { $0.id == network }) { return false }
        if !displays.isEmpty && !displays.contains(where: connected.contains) { return false }
        if !days.isEmpty && !days.contains(calendar.component(.weekday, from: date)) { return false }
        if let f = fromMinute, let t = toMinute {
            let c = calendar.dateComponents([.hour, .minute], from: date)
            let m = (c.hour ?? 0) * 60 + (c.minute ?? 0)
            let inside = f <= t ? (m >= f && m < t) : (m >= f || m < t)
            if !inside { return false }
        }
        return true
    }

    enum CodingKeys: String, CodingKey { case networks, displays, days, fromMinute, toMinute }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        networks = try c.decodeIfPresent([KnownNetwork].self, forKey: .networks) ?? []
        displays = try c.decodeIfPresent([String].self, forKey: .displays) ?? []
        days = (try c.decodeIfPresent([Int].self, forKey: .days) ?? []).filter { (1...7).contains($0) }
        fromMinute = try c.decodeIfPresent(Int.self, forKey: .fromMinute)
        toMinute = try c.decodeIfPresent(Int.self, forKey: .toMinute)
    }
}

/// A tab PowaBar closed because it wasn't used for a while; it can be reopened until it expires.
struct ParkedTab: Codable, Hashable, Identifiable {
    var id: UUID
    var title: String
    var url: String
    /// Browser it was open in.
    var browserID: String
    var parkedAt: Date

    init(id: UUID = UUID(), title: String, url: String, browserID: String, parkedAt: Date = Date()) {
        self.id = id; self.title = title; self.url = url; self.browserID = browserID; self.parkedAt = parkedAt
    }

    var displayTitle: String { title.isEmpty ? url : title }

    enum CodingKeys: String, CodingKey { case id, title, url, browserID, parkedAt }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        url = try c.decode(String.self, forKey: .url)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? url
        browserID = try c.decodeIfPresent(String.self, forKey: .browserID) ?? ""
        parkedAt = try c.decodeIfPresent(Date.self, forKey: .parkedAt) ?? Date()
    }
}

struct Library: Codable {
    var version: Int = 1
    /// Pinned pages shown as tiles at the top of the sidebar, shared by every space (like Arc's favourites).
    var pinned: [Node] = []
    var spaces: [Space]
    /// Tabs closed for not being used (Tab Parking), newest first.
    var parked: [ParkedTab] = []

    init(spaces: [Space], pinned: [Node] = []) { self.spaces = spaces; self.pinned = pinned }

    enum CodingKeys: String, CodingKey { case version, pinned, spaces, parked }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        pinned = (try c.decodeIfPresent([Node].self, forKey: .pinned) ?? []).filter { $0.kind == .link && $0.url != nil }
        spaces = try c.decodeIfPresent([Space].self, forKey: .spaces) ?? []
        parked = (try? c.decodeIfPresent([ParkedTab].self, forKey: .parked)) ?? []
    }

    static var starter: Library {
        Library(spaces: [
            Space(name: "Personal", symbol: "house", colorHex: "#7C5CFF", items: [
                .folder("Start here", children: [
                    .link("Claude", url: "https://claude.ai"),
                    .link("GitHub", url: "https://github.com"),
                ])
            ]),
            Space(name: "Work", symbol: "briefcase", colorHex: "#2BA6FF"),
        ])
    }

    func spaceIndex(_ id: UUID) -> Int? { spaces.firstIndex { $0.id == id } }

    func locate(_ nodeID: UUID) -> (spaceIndex: Int, node: Node)? {
        for (i, s) in spaces.enumerated() {
            if let n = s.items.findNode(nodeID) { return (i, n) }
        }
        return nil
    }

    @discardableResult
    mutating func removeNode(_ id: UUID) -> Node? {
        for i in spaces.indices {
            if let n = spaces[i].items.removeNode(id) { return n }
        }
        return nil
    }

    @discardableResult
    mutating func mutateNode(_ id: UUID, _ f: (inout Node) -> Void) -> Bool {
        for i in spaces.indices where spaces[i].items.mutateNode(id, f) { return true }
        return false
    }

    /// Moves a node to the root of a space, or into a folder (which may live in any space).
    @discardableResult
    mutating func moveNode(_ id: UUID, toSpace spaceID: UUID, folder: UUID?) -> Bool {
        guard let si = spaceIndex(spaceID), let found = locate(id) else { return false }
        if let folder {
            if folder == id || found.node.children?.findNode(folder) != nil { return false }
            guard spaces[si].items.findNode(folder)?.kind == .folder else { return false }
        }
        guard let node = removeNode(id) else { return false }
        if !spaces[si].items.insertNode(node, intoFolder: folder) { spaces[si].items.append(node) }
        return true
    }

    /// Moves a node right before or after another one, wherever that one is.
    @discardableResult
    mutating func moveNode(_ id: UUID, beside target: UUID, after: Bool) -> Bool {
        guard id != target, let found = locate(id), let dest = locate(target),
              found.node.children?.findNode(target) == nil, let node = removeNode(id) else { return false }
        return spaces[dest.spaceIndex].items.insertNode(node, beside: target, after: after)
    }

    // MARK: Undo and several items at once

    /// Where an item sits, precise enough to put it back after other things have changed around it.
    struct Place {
        let id: UUID
        let space: UUID
        let parent: UUID?
        let index: Int
        /// The items below it, nearest first.
        let following: [UUID]
    }

    func place(of id: UUID) -> Place? {
        for s in spaces { if let p = s.items.place(of: id, space: s.id, parent: nil) { return p } }
        return nil
    }

    /// Puts an item back (moving it there when it still exists elsewhere). False when its space is gone.
    @discardableResult
    mutating func restore(_ node: Node, to place: Place) -> Bool {
        guard let si = spaceIndex(place.space) else { return false }
        let current = removeNode(node.id) ?? node
        for next in place.following where spaces[si].items.place(of: next, space: place.space, parent: nil)?.parent == place.parent {
            return spaces[si].items.insertNode(current, beside: next, after: false)
        }
        if let p = place.parent {
            if spaces[si].items.mutateNode(p, { f in
                guard f.kind == .folder else { return }
                f.children = (f.children ?? []) + [current]
            }) { return true }
            spaces[si].items.append(current)
            return true
        }
        spaces[si].items.insert(current, at: place.following.isEmpty ? spaces[si].items.count : min(place.index, spaces[si].items.count))
        return true
    }

    /// The given items in the order they are shown, without those inside a folder that is given too.
    func outermost(_ ids: Set<UUID>) -> [Node] {
        func walk(_ nodes: [Node]) -> [Node] {
            nodes.flatMap { ids.contains($0.id) ? [$0] : walk($0.children ?? []) }
        }
        return spaces.flatMap { walk($0.items) }
    }
}

extension Array where Element == Node {
    func findNode(_ id: UUID) -> Node? {
        for n in self {
            if n.id == id { return n }
            if let f = n.children?.findNode(id) { return f }
        }
        return nil
    }

    @discardableResult
    mutating func mutateNode(_ id: UUID, _ f: (inout Node) -> Void) -> Bool {
        for i in indices {
            if self[i].id == id { f(&self[i]); return true }
            if self[i].children != nil, self[i].children!.mutateNode(id, f) { return true }
        }
        return false
    }

    mutating func removeNode(_ id: UUID) -> Node? {
        if let i = firstIndex(where: { $0.id == id }) { return remove(at: i) }
        for i in indices where self[i].children != nil {
            if let r = self[i].children!.removeNode(id) { return r }
        }
        return nil
    }

    /// Inserts at the root when `folderID` is nil.
    @discardableResult
    mutating func insertNode(_ node: Node, intoFolder folderID: UUID?) -> Bool {
        guard let folderID else { append(node); return true }
        var ok = false
        mutateNode(folderID) { f in
            guard f.kind == .folder else { return }
            f.children = (f.children ?? []) + [node]
            f.expanded = true
            ok = true
        }
        return ok
    }

    @discardableResult
    mutating func insertNode(_ node: Node, beside target: UUID, after: Bool) -> Bool {
        if let i = firstIndex(where: { $0.id == target }) {
            insert(node, at: after ? i + 1 : i)
            return true
        }
        for i in indices where self[i].children != nil {
            if self[i].children!.insertNode(node, beside: target, after: after) { return true }
        }
        return false
    }

    fileprivate func place(of id: UUID, space: UUID, parent: UUID?) -> Library.Place? {
        if let i = firstIndex(where: { $0.id == id }) {
            return .init(id: id, space: space, parent: parent, index: i, following: self[(i + 1)...].map(\.id))
        }
        for n in self { if let p = n.children?.place(of: id, space: space, parent: n.id) { return p } }
        return nil
    }

    /// Ids in the order the rows are shown (closed folders hide theirs).
    func visibleIDs() -> [UUID] {
        flatMap { [$0.id] + ($0.kind == .folder && $0.expanded ? ($0.children ?? []).visibleIDs() : []) }
    }

    /// Every link, with the folder names leading to it.
    func flattenedLinks(path: [String] = []) -> [(node: Node, path: [String])] {
        var out: [(Node, [String])] = []
        for n in self {
            if n.kind == .link { out.append((n, path)) }
            if let c = n.children { out += c.flattenedLinks(path: path + [n.name]) }
        }
        return out
    }

    func flattenedFolders(path: [String] = []) -> [(node: Node, path: [String])] {
        var out: [(Node, [String])] = []
        for n in self where n.kind == .folder {
            out.append((n, path))
            out += (n.children ?? []).flattenedFolders(path: path + [n.name])
        }
        return out
    }
}
