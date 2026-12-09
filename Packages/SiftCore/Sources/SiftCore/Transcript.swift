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
    public static func merge(_ results: [RawResult]) -> [Segment] {
        let sorted = results
            .map { RawResult(start: $0.start, end: $0.end, text: $0.text.trimmingCharacters(in: .whitespacesAndNewlines)) }
            .filter { !$0.text.isEmpty }
            .enumerated()
            .sorted { $0.element.start != $1.element.start ? $0.element.start < $1.element.start : $0.offset < $1.offset }
            .map(\.element)
        var out: [Segment] = []
        var cur: Segment?
        func flush() { if let c = cur { out.append(c); cur = nil } }
        for r in sorted {
            if let c = cur, r.start - c.end >= gapBreak { flush() }
            if var c = cur {
                c.end = max(c.end, r.end)
                c.text += " " + r.text
                cur = c
            } else {
                cur = Segment(start: r.start, end: r.end, text: r.text)
            }
            if let c = cur {
                let len = c.end - c.start
                if len >= hardMax { flush() }
                else if len >= softMax, let last = c.text.last, ".?!".contains(last) { flush() }
            }
        }
        flush()
        return out
    }
}

public enum TranscriptText {
    /// Index of the segment playing at `time` (binary search; last segment with start <= time).
    /// nil only when empty; a time before the first start gives 0.
    public static func currentIndex(in segments: [Segment], at time: Double) -> Int? {
        guard !segments.isEmpty else { return nil }
        var lo = 0, hi = segments.count - 1, ans = 0
        while lo <= hi {
            let mid = (lo + hi) / 2
            if segments[mid].start <= time { ans = mid; lo = mid + 1 } else { hi = mid - 1 }
        }
        return ans
    }
    /// Segment texts joined with blank lines.
    public static func plainText(_ segments: [Segment]) -> String {
        segments.map(\.text).joined(separator: "\n\n")
    }
    /// "[0:12] text" per line, for the summary prompt and Copy text.
    public static func stampedText(_ segments: [Segment]) -> String {
        segments.map { "[\(Format.stamp($0.start))] \($0.text)" }.joined(separator: "\n")
    }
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
