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

    public init(nodes: [FolderNode], recordings: [RecordingRef] = []) {
        self.nodes = nodes; self.recordings = recordings
        fatalError("stub")
    }

    public func node(_ id: UUID) -> FolderNode? { fatalError("stub") }
    /// Children sorted by sortIndex, then createdAt, then name. parent nil = top level.
    public func children(of parent: UUID?) -> [FolderNode] { fatalError("stub") }
    /// Root first, the folder itself last.
    public func path(to id: UUID) -> [FolderNode] { fatalError("stub") }
    /// Top level = 0.
    public func depth(of id: UUID) -> Int { fatalError("stub") }
    /// Walk up to the first colorHex, else FolderPalette.fallback.
    public func effectiveColor(of id: UUID?) -> String { fatalError("stub") }
    /// Recordings in this folder and every descendant.
    public func deepCount(of id: UUID) -> Int { fatalError("stub") }
    /// Recordings directly in this folder (nil = Inbox).
    public func directCount(of id: UUID?) -> Int { fatalError("stub") }
    /// Every descendant id (not the folder itself), depth first.
    public func descendants(of id: UUID) -> [UUID] { fatalError("stub") }
    /// Library tree rows: top level always; children of a folder only if it is in `open`.
    public func visibleRows(open: Set<UUID>) -> [TreeRow] { fatalError("stub") }
    /// All folders, depth first, fully expanded, without `excluding` and its subtree.
    public func pickRows(excluding: UUID?) -> [TreeRow] { fatalError("stub") }
    /// False when target is the folder itself or one of its descendants. target nil = top level.
    public func canMove(folder: UUID, to target: UUID?) -> Bool { fatalError("stub") }
    /// Color rule for a move: moving to top level -> keep the old effective color;
    /// moving under a parent -> nil (inherit).
    public func colorAfterMove(folder: UUID, to target: UUID?) -> String? { fatalError("stub") }
    /// "Lab / Ops meetings". nil = "Inbox".
    public func pathLabel(of id: UUID?) -> String { fatalError("stub") }
}
