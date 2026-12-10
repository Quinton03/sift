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
    case failed(code: String, message: String, param: String?)  // a stream error with error.code (ChatGPT plan errors)
    case incomplete(String)   // status incomplete, reason
    case noOutput
    case badJSON
}

public enum SummaryRequest {
    /// The instructions sent with every request. Plain English, STE-like output.
    public static let instructions: String = """
    You summarize one recording for its owner. The input is a timestamped transcript of a meeting, call or talk. \
    Each line looks like "[m:ss] text". The language is English. The transcript has no speaker labels.

    Return one JSON object with exactly these fields:
    - title: 3 to 6 words that name the topic. No date. No quotes.
    - summary: 2 to 3 short plain sentences that say what the recording is about and what came out of it.
    - keyPoints: 3 to 7 items. One short sentence each. Put the most important point first.
    - actionItems: 0 to 8 items. Write each as a command, for example "Send the budget to Sam". \
    Include only tasks that people actually said or clearly agreed to do. Use [] if there are none.

    Style rules:
    - Use plain, simple English. Use short sentences and active voice.
    - Do not use em dashes. Do not use emojis. Do not use markdown.
    - Do not copy long parts of the transcript. Do not mention timestamps.

    Accuracy rules:
    - Never invent facts, names, numbers, dates or tasks. Use only what the transcript says.
    - The transcript may contain speech recognition errors. Do not repeat an obvious error. When unsure, stay general.
    - If the transcript is empty or too short to summarize, still return valid JSON. \
    Use a short honest summary, for example "The recording is too short to summarize.", and use [] for actionItems.
    """

    /// The JSON schema for the summary output.
    public static var schema: [String: Any] {
        [
            "type": "object",
            "properties": [
                "title": ["type": "string"],
                "summary": ["type": "string"],
                "keyPoints": ["type": "array", "items": ["type": "string"]],
                "actionItems": ["type": "array", "items": ["type": "string"]],
            ] as [String: Any],
            "required": ["title", "summary", "keyPoints", "actionItems"],
            "additionalProperties": false,
        ]
    }

    /// JSON body for POST /v1/responses: model, instructions, input (transcript), store false,
    /// text.format {type json_schema, name "summary", strict true, schema}. stream adds "stream": true.
    /// inputAsMessages sends input as [{"role": "user", "content": transcript}]. structured false drops text.format.
    public static func body(model: String, transcript: String, stream: Bool = false,
                            inputAsMessages: Bool = false, structured: Bool = true) -> Data {
        var obj: [String: Any] = [
            "model": model,
            "instructions": instructions,
            "input": inputAsMessages ? [["role": "user", "content": transcript]] as Any : transcript as Any,
            "store": false,
        ]
        if structured {
            obj["text"] = ["format": [
                "type": "json_schema",
                "name": "summary",
                "strict": true,
                "schema": schema,
            ] as [String: Any]]
        }
        if stream { obj["stream"] = true }
        return (try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys])) ?? Data()
    }

    /// ChatGPT plan route (Sign in with ChatGPT): store false, stream true, input as a message array, and none of the
    /// fields this route rejects (max_output_tokens, temperature, top_p, metadata, user, previous_response_id, ...).
    public static func chatGPTBody(model: String, transcript: String, structured: Bool = true) -> Data {
        body(model: model, transcript: transcript, stream: true, inputAsMessages: true, structured: structured)
    }
}

public enum SummaryParser {
    /// Parse a non-streaming Responses API body. output[] type "message" -> content[] type "output_text" -> text
    /// -> JSON SummaryResult. Tolerant: code fences, missing arrays -> [], missing title -> "".
    /// Refusal part -> .refusal; top-level "error" -> .api; status "incomplete" -> .incomplete.
    public static func parse(_ data: Data) throws -> SummaryResult {
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw SummaryError.badJSON
        }
        return try parseResponse(obj)
    }

    static func parseResponse(_ obj: [String: Any]) throws -> SummaryResult {
        if let err = obj["error"] as? [String: Any], let msg = err["message"] as? String, !msg.isEmpty {
            throw SummaryError.api(msg)
        }
        var text = ""
        var refusal: String?
        for item in (obj["output"] as? [[String: Any]]) ?? [] where (item["type"] as? String) == "message" {
            for part in (item["content"] as? [[String: Any]]) ?? [] {
                switch part["type"] as? String {
                case "output_text": text += (part["text"] as? String) ?? ""
                case "refusal": refusal = refusal ?? ((part["refusal"] as? String) ?? (part["text"] as? String) ?? "")
                default: break
                }
            }
        }
        if let refusal { throw SummaryError.refusal(refusal) }
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if (obj["status"] as? String) == "incomplete" {
                let reason = ((obj["incomplete_details"] as? [String: Any])?["reason"] as? String) ?? "unknown"
                throw SummaryError.incomplete(reason)
            }
            throw SummaryError.noOutput
        }
        return try parseText(text)
    }

    /// Parse the JSON text itself (after extraction).
    public static func parseText(_ text: String) throws -> SummaryResult {
        var t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.hasPrefix("```") {
            if let nl = t.firstIndex(of: "\n") { t = String(t[t.index(after: nl)...]) }
            else { t = String(t.dropFirst(3)) }
            t = t.trimmingCharacters(in: .whitespacesAndNewlines)
            if t.hasSuffix("```") { t = String(t.dropLast(3)) }
            t = t.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard let d = t.data(using: .utf8),
              let obj = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else {
            throw SummaryError.badJSON
        }
        func list(_ key: String) -> [String] {
            ((obj[key] as? [Any]) ?? []).compactMap { $0 as? String }
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        }
        func str(_ key: String) -> String {
            ((obj[key] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return SummaryResult(title: str("title"), summary: str("summary"), keyPoints: list("keyPoints"), actionItems: list("actionItems"))
    }

    /// Parse SSE lines ("event: ..." / "data: {...}"). Collects response.output_text.delta, or takes
    /// response.completed's full response; response.failed / error -> throws (.failed when the error has a code).
    /// requireCompleted: success only after response.completed (ChatGPT plan route).
    public static func parseStream(_ lines: [String], requireCompleted: Bool = false) throws -> SummaryResult {
        var deltas = ""
        var refusal = ""
        var sawRefusal = false
        var completed: [String: Any]?
        var event = ""
        for raw in lines {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { event = ""; continue }
            if line.hasPrefix("event:") {
                event = line.dropFirst(6).trimmingCharacters(in: .whitespaces)
                continue
            }
            guard line.hasPrefix("data:") else { continue }
            let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
            if payload == "[DONE]" { continue }
            guard let d = payload.data(using: .utf8),
                  let obj = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { continue }
            let type = (obj["type"] as? String) ?? event
            switch type {
            case "response.output_text.delta":
                deltas += (obj["delta"] as? String) ?? ""
            case "response.refusal.delta":
                sawRefusal = true
                refusal += (obj["delta"] as? String) ?? ""
            case "response.refusal.done":
                sawRefusal = true
                if let r = obj["refusal"] as? String { refusal = r }
            case "response.completed":
                if let r = obj["response"] as? [String: Any] { completed = r }
            case "response.failed":
                let resp = obj["response"] as? [String: Any]
                let err = (resp?["error"] as? [String: Any]) ?? (obj["error"] as? [String: Any])
                let msg = (err?["message"] as? String) ?? "Request failed"
                if let code = err?["code"] as? String, !code.isEmpty {
                    throw SummaryError.failed(code: code, message: msg, param: err?["param"] as? String)
                }
                throw SummaryError.api(msg)
            case "response.incomplete":
                let resp = obj["response"] as? [String: Any]
                let reason = ((resp?["incomplete_details"] as? [String: Any])?["reason"] as? String) ?? "unknown"
                if deltas.isEmpty { throw SummaryError.incomplete(reason) }
            case "error":
                let err = obj["error"] as? [String: Any]
                let msg = (obj["message"] as? String) ?? (err?["message"] as? String) ?? "Request failed"
                if let code = (obj["code"] as? String) ?? (err?["code"] as? String), !code.isEmpty {
                    throw SummaryError.failed(code: code, message: msg, param: (obj["param"] as? String) ?? (err?["param"] as? String))
                }
                throw SummaryError.api(msg)
            default: break
            }
        }
        if sawRefusal { throw SummaryError.refusal(refusal) }
        if requireCompleted && completed == nil { throw SummaryError.incomplete("stream_ended") }
        if let completed, let r = try? parseResponse(completed) { return r }
        if deltas.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if let completed { return try parseResponse(completed) }
            throw SummaryError.noOutput
        }
        return try parseText(deltas)
    }
}
