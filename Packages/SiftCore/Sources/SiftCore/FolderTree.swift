import Foundation

/// Plain snapshot of a folder for pure tree logic.
public struct FolderNode: Hashable, Sendable, Identifiable {
    public var id: UUID
    public var name: String
    /// Only top-level folders carry a color. Subfolders inherit it.
    public var colorHex: String?
    public var parentID: UUID?
    public var sortIndex: Int
    public var createdAt: Date

    public init(id: UUID, name: String, colorHex: String? = nil, parentID: UUID? = nil, sortIndex: Int = 0, createdAt: Date = .distantPast) {
        self.id = id; self.name = name; self.colorHex = colorHex; self.parentID = parentID
        self.sortIndex = sortIndex; self.createdAt = createdAt
    }
}

/// Plain snapshot of a recording's folder link. folderID nil = Inbox.
public struct RecordingRef: Hashable, Sendable, Identifiable {
    public var id: UUID
    public var folderID: UUID?
    public init(id: UUID, folderID: UUID?) { self.id = id; self.folderID = folderID }
}

public struct TreeRow: Hashable, Sendable, Identifiable {
    public var node: FolderNode
    public var depth: Int
    public var hasChildren: Bool
    public var isOpen: Bool
    public var id: UUID { node.id }
    public init(node: FolderNode, depth: Int, hasChildren: Bool, isOpen: Bool) {
        self.node = node; self.depth = depth; self.hasChildren = hasChildren; self.isOpen = isOpen
    }
}

public enum FolderPalette {
    /// Mockup COLORS. Index 4 is the default for a new top-level folder. Index 6 is the fallback gray.
    public static let colors = ["#5f7c99", "#6f8c68", "#b38b45", "#b2674f", "#8a6f9e", "#4f8a87", "#8b8880"]
    public static let defaultNew = colors[4]
    public static let fallback = colors[6]
}

public struct FolderTree: Sendable {
    public let nodes: [FolderNode]
    public let recordings: [RecordingRef]
    private let byID: [UUID: FolderNode]
    private let kids: [UUID?: [FolderNode]]
    private let direct: [UUID?: Int]

    public init(nodes: [FolderNode], recordings: [RecordingRef] = []) {
        self.nodes = nodes; self.recordings = recordings
        var map: [UUID: FolderNode] = [:]
        for n in nodes { map[n.id] = n }
        byID = map
        var groups: [UUID?: [FolderNode]] = [:]
        for n in nodes {
            // A parent that does not exist counts as top level so no folder is lost.
            let parent: UUID? = n.parentID.flatMap { map[$0] != nil ? $0 : nil }
            groups[parent, default: []].append(n)
        }
        for key in groups.keys {
            groups[key]?.sort { a, b in
                if a.sortIndex != b.sortIndex { return a.sortIndex < b.sortIndex }
                if a.createdAt != b.createdAt { return a.createdAt < b.createdAt }
                return a.name.localizedStandardCompare(b.name) == .orderedAscending
            }
        }
        kids = groups
        var counts: [UUID?: Int] = [:]
        for r in recordings { counts[r.folderID, default: 0] += 1 }
        direct = counts
    }

    public func node(_ id: UUID) -> FolderNode? { byID[id] }

    /// Children sorted by sortIndex, then createdAt, then name. parent nil = top level.
    public func children(of parent: UUID?) -> [FolderNode] { kids[parent] ?? [] }

    /// Root first, the folder itself last.
    public func path(to id: UUID) -> [FolderNode] {
        var result: [FolderNode] = []
        var seen = Set<UUID>()
        var cur: UUID? = id
        while let c = cur, let n = byID[c], !seen.contains(c) {
            seen.insert(c)
            result.append(n)
            cur = n.parentID
        }
        return result.reversed()
    }

    /// Top level = 0.
    public func depth(of id: UUID) -> Int { max(path(to: id).count - 1, 0) }

    /// Walk up to the first colorHex, else FolderPalette.fallback.
    public func effectiveColor(of id: UUID?) -> String {
        guard let id else { return FolderPalette.fallback }
        for n in path(to: id).reversed() {
            if let c = n.colorHex, !c.isEmpty { return c }
        }
        return FolderPalette.fallback
    }

    /// Recordings in this folder and every descendant.
    public func deepCount(of id: UUID) -> Int {
        directCount(of: id) + descendants(of: id).reduce(0) { $0 + directCount(of: $1) }
    }

    /// Recordings directly in this folder (nil = Inbox).
    public func directCount(of id: UUID?) -> Int { direct[id] ?? 0 }

    /// Every descendant id (not the folder itself), depth first.
    public func descendants(of id: UUID) -> [UUID] {
        var out: [UUID] = []
        var seen: Set<UUID> = [id]
        func walk(_ p: UUID) {
            for c in children(of: p) where !seen.contains(c.id) {
                seen.insert(c.id)
                out.append(c.id)
                walk(c.id)
            }
        }
        walk(id)
        return out
    }

    /// Library tree rows: top level always; children of a folder only if it is in `open`.
    public func visibleRows(open: Set<UUID>) -> [TreeRow] {
        var rows: [TreeRow] = []
        func walk(_ parent: UUID?, _ depth: Int) {
            for n in children(of: parent) {
                let has = !children(of: n.id).isEmpty
                let isOpen = has && open.contains(n.id)
                rows.append(TreeRow(node: n, depth: depth, hasChildren: has, isOpen: isOpen))
                if isOpen { walk(n.id, depth + 1) }
            }
        }
        walk(nil, 0)
        return rows
    }

    /// All folders, depth first, fully expanded, without `excluding` and its subtree.
    public func pickRows(excluding: UUID?) -> [TreeRow] {
        var rows: [TreeRow] = []
        func walk(_ parent: UUID?, _ depth: Int) {
            for n in children(of: parent) where n.id != excluding {
                let has = children(of: n.id).contains { $0.id != excluding }
                rows.append(TreeRow(node: n, depth: depth, hasChildren: has, isOpen: has))
                walk(n.id, depth + 1)
            }
        }
        walk(nil, 0)
        return rows
    }

    /// False when target is the folder itself or one of its descendants. target nil = top level.
    public func canMove(folder: UUID, to target: UUID?) -> Bool {
        guard let target else { return true }
        if target == folder { return false }
        return !descendants(of: folder).contains(target)
    }

    /// Color rule for a move: moving to top level -> keep the old effective color;
    /// moving under a parent -> nil (inherit).
    public func colorAfterMove(folder: UUID, to target: UUID?) -> String? {
        target == nil ? effectiveColor(of: folder) : nil
    }

    /// "Lab / Ops meetings". nil = "Inbox".
    public func pathLabel(of id: UUID?) -> String {
        guard let id else { return "Inbox" }
        let p = path(to: id)
        return p.isEmpty ? "Inbox" : p.map(\.name).joined(separator: " / ")
    }
}
