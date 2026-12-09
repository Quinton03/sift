import Foundation

public struct Segment: Codable, Hashable, Sendable {
    public var start: Double
    public var end: Double
    public var text: String
    public init(start: Double, end: Double, text: String) { self.start = start; self.end = end; self.text = text }
}

/// One finalized transcriber result, in file seconds.
public struct RawResult: Hashable, Sendable {
    public var start: Double
    public var end: Double
    public var text: String
    public init(start: Double, end: Double, text: String) { self.start = start; self.end = end; self.text = text }
}

public enum SegmentMerger {
    public static let gapBreak = 1.2
    public static let softMax = 20.0
    public static let hardMax = 40.0
    /// Sort by start, drop empty text, join with single spaces. New segment when the gap to the previous
    /// result >= gapBreak, or the segment is >= softMax long and its text ends with . ? !, or >= hardMax.
    public static func merge(_ results: [RawResult]) -> [Segment] { fatalError("stub") }
}

public enum TranscriptText {
    /// Index of the segment playing at `time` (binary search; last segment with start <= time). nil if empty.
    public static func currentIndex(in segments: [Segment], at time: Double) -> Int? { fatalError("stub") }
    /// Segment texts joined with blank lines.
    public static func plainText(_ segments: [Segment]) -> String { fatalError("stub") }
    /// "[0:12] text" per line, for the summary prompt and Copy text.
    public static func stampedText(_ segments: [Segment]) -> String { fatalError("stub") }
}

public struct ActionItem: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var text: String
    public var done: Bool
    public init(id: UUID = UUID(), text: String, done: Bool = false) { self.id = id; self.text = text; self.done = done }
}

/// JSON helpers for the SwiftData Data attributes.
public enum Blob {
    public static func encode<T: Encodable>(_ value: T) -> Data { (try? JSONEncoder().encode(value)) ?? Data() }
    public static func decode<T: Decodable>(_ type: T.Type, _ data: Data?) -> T? {
        guard let data, !data.isEmpty else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
}
