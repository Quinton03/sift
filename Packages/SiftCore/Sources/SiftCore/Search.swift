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
    public static func fold(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .lowercased()
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
    }
    /// Query terms (folded, split on whitespace, empties dropped).
    public static func terms(_ query: String) -> [String] {
        fold(query).split(separator: " ").map(String.init)
    }
    /// Ranked recording ids. Every term must match somewhere. Rank: title hit > summary/points/actions
    /// hit > transcript only; ties -> newer first. Empty query -> [].
    public static func recordings(_ query: String, in docs: [SearchDoc]) -> [UUID] {
        let ts = terms(query)
        guard !ts.isEmpty else { return [] }
        var hits: [(tier: Int, date: Date, order: Int, id: UUID)] = []
        for (i, d) in docs.enumerated() {
            let title = fold(d.title)
            let body = fold(([d.summary] + d.keyPoints + d.actions).joined(separator: " "))
            let transcript = fold(d.transcript)
            let all = title + " " + body + " " + transcript
            guard matches(terms: ts, foldedText: all) else { continue }
            let tier: Int
            if ts.contains(where: { title.contains($0) }) { tier = 0 }
            else if ts.contains(where: { body.contains($0) }) { tier = 1 }
            else { tier = 2 }
            hits.append((tier, d.createdAt, i, d.id))
        }
        hits.sort {
            if $0.tier != $1.tier { return $0.tier < $1.tier }
            if $0.date != $1.date { return $0.date > $1.date }
            return $0.order < $1.order
        }
        return hits.map(\.id)
    }
    /// Folder ids whose name contains every term, in tree order of `nodes`.
    public static func folders(_ query: String, in nodes: [FolderNode]) -> [UUID] {
        let ts = terms(query)
        guard !ts.isEmpty else { return [] }
        let tree = FolderTree(nodes: nodes)
        return tree.pickRows(excluding: nil)
            .filter { matches(terms: ts, foldedText: fold($0.node.name)) }
            .map(\.node.id)
    }
    /// Fast path for the app: every term is in the pre-folded text.
    public static func matches(terms: [String], foldedText: String) -> Bool {
        terms.allSatisfy { foldedText.contains($0) }
    }
}
