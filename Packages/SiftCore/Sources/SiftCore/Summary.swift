import Foundation

public struct SummaryResult: Codable, Equatable, Sendable {
    public var title: String
    public var summary: String
    public var keyPoints: [String]
    public var actionItems: [String]
    public init(title: String, summary: String, keyPoints: [String], actionItems: [String]) {
        self.title = title; self.summary = summary; self.keyPoints = keyPoints; self.actionItems = actionItems
    }
}

public enum SummaryError: Error, Equatable, Sendable {
    case refusal(String)
    case api(String)          // error.message from an error JSON
    case incomplete(String)   // status incomplete, reason
    case noOutput
    case badJSON
}

public enum SummaryRequest {
    /// The instructions sent with every request. Plain English, STE-like output.
    public static let instructions: String = "stub"
    /// JSON body for POST /v1/responses: model, instructions, input (transcript), store false,
    /// text.format {type json_schema, name "summary", strict true, schema}. stream adds "stream": true.
    public static func body(model: String, transcript: String, stream: Bool = false) -> Data { fatalError("stub") }
}

public enum SummaryParser {
    /// Parse a non-streaming Responses API body. output[] type "message" -> content[] type "output_text" -> text
    /// -> JSON SummaryResult. Tolerant: code fences, missing arrays -> [], missing title -> "".
    /// Refusal part -> .refusal; top-level "error" -> .api; status "incomplete" -> .incomplete.
    public static func parse(_ data: Data) throws -> SummaryResult { fatalError("stub") }
    /// Parse the JSON text itself (after extraction).
    public static func parseText(_ text: String) throws -> SummaryResult { fatalError("stub") }
    /// Parse SSE lines ("event: ..." / "data: {...}"). Collects response.output_text.delta, or takes
    /// response.completed's full response; response.failed / error -> throws.
    public static func parseStream(_ lines: [String]) throws -> SummaryResult { fatalError("stub") }
}
