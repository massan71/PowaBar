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

    enum CodingKeys: String, CodingKey { case id, kind, name, url, notes, children, expanded, createdAt }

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

    init(id: UUID = UUID(), name: String, symbol: String = "circle.grid.2x2", colorHex: String = "#7C5CFF",
         browserBundleID: String? = nil, items: [Node] = []) {
        self.id = id
        self.name = name
        self.symbol = symbol
        self.colorHex = colorHex
        self.browserBundleID = browserBundleID
        self.items = items
    }

    enum CodingKeys: String, CodingKey { case id, name, symbol, colorHex, browserBundleID, items }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "Space"
        symbol = try c.decodeIfPresent(String.self, forKey: .symbol) ?? "circle.grid.2x2"
        colorHex = try c.decodeIfPresent(String.self, forKey: .colorHex) ?? "#7C5CFF"
        browserBundleID = try c.decodeIfPresent(String.self, forKey: .browserBundleID)
        items = try c.decodeIfPresent([Node].self, forKey: .items) ?? []
    }
}

struct Library: Codable {
    var version: Int = 1
    /// Pinned pages shown as tiles at the top of the sidebar, shared by every space (like Arc's favourites).
    var pinned: [Node] = []
    var spaces: [Space]

    init(spaces: [Space], pinned: [Node] = []) { self.spaces = spaces; self.pinned = pinned }

    enum CodingKeys: String, CodingKey { case version, pinned, spaces }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        pinned = (try c.decodeIfPresent([Node].self, forKey: .pinned) ?? []).filter { $0.kind == .link && $0.url != nil }
        spaces = try c.decodeIfPresent([Space].self, forKey: .spaces) ?? []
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
