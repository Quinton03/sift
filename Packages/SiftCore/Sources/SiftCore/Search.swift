import Foundation

public struct SearchDoc: Sendable, Identifiable {
    public var id: UUID
    public var title: String
    public var summary: String
    public var keyPoints: [String]
    public var actions: [String]
    public var transcript: String
    public var createdAt: Date
    public init(id: UUID, title: String, summary: String = "", keyPoints: [String] = [], actions: [String] = [], transcript: String = "", createdAt: Date = .distantPast) {
        self.id = id; self.title = title; self.summary = summary; self.keyPoints = keyPoints
        self.actions = actions; self.transcript = transcript; self.createdAt = createdAt
    }
}

public enum Search {
    /// Lowercased, diacritics folded, whitespace collapsed. Used for the cached Recording.searchText.
    public static func fold(_ s: String) -> String { fatalError("stub") }
    /// Query terms (folded, split on whitespace, empties dropped).
    public static func terms(_ query: String) -> [String] { fatalError("stub") }
    /// Ranked recording ids. Every term must match somewhere. Rank: title hit > summary/points/actions
    /// hit > transcript only; ties -> newer first. Empty query -> [].
    public static func recordings(_ query: String, in docs: [SearchDoc]) -> [UUID] { fatalError("stub") }
    /// Folder ids whose name contains every term, in tree order of `nodes`.
    public static func folders(_ query: String, in nodes: [FolderNode]) -> [UUID] { fatalError("stub") }
    /// Fast path for the app: every term is in the pre-folded text.
    public static func matches(terms: [String], foldedText: String) -> Bool { fatalError("stub") }
}
