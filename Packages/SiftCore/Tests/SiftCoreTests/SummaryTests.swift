import XCTest
@testable import SiftCore

final class SummaryTests: XCTestCase {
    let good = #"{"title":"Budget plan","summary":"We met. We set the budget.","keyPoints":["A","B"],"actionItems":["Send it"]}"#

    func wrap(_ text: String) -> Data {
        let o: [String: Any] = ["status": "completed", "output": [
            ["type": "reasoning", "summary": []],
            ["type": "message", "content": [["type": "output_text", "text": text]]],
        ]]
        return try! JSONSerialization.data(withJSONObject: o)
    }
    func json(_ d: Data) -> [String: Any] { try! JSONSerialization.jsonObject(with: d) as! [String: Any] }

    func testBodyShape() {
        let d = SummaryRequest.body(model: "gpt-x", transcript: "[0:01] hi")
        let o = json(d)
        XCTAssertEqual(o["model"] as? String, "gpt-x")
        XCTAssertEqual(o["input"] as? String, "[0:01] hi")
        XCTAssertEqual(o["instructions"] as? String, SummaryRequest.instructions)
        XCTAssertEqual(o["store"] as? Bool, false)
        XCTAssertNil(o["stream"])
        let f = (o["text"] as! [String: Any])["format"] as! [String: Any]
        XCTAssertEqual(f["type"] as? String, "json_schema")
        XCTAssertEqual(f["name"] as? String, "summary")
        XCTAssertEqual(f["strict"] as? Bool, true)
        let s = f["schema"] as! [String: Any]
        XCTAssertEqual(s["type"] as? String, "object")
        XCTAssertEqual(s["additionalProperties"] as? Bool, false)
        XCTAssertEqual(Set(s["required"] as! [String]), ["title", "summary", "keyPoints", "actionItems"])
        let p = s["properties"] as! [String: Any]
        XCTAssertEqual((p["title"] as! [String: Any])["type"] as? String, "string")
        let kp = p["keyPoints"] as! [String: Any]
        XCTAssertEqual(kp["type"] as? String, "array")
        XCTAssertEqual((kp["items"] as! [String: Any])["type"] as? String, "string")
        XCTAssertEqual((p["actionItems"] as! [String: Any])["type"] as? String, "array")
    }

    func testBodyStreamFlagAndDeterminism() {
        XCTAssertEqual(json(SummaryRequest.body(model: "m", transcript: "t", stream: true))["stream"] as? Bool, true)
        XCTAssertEqual(SummaryRequest.body(model: "m", transcript: "t"), SummaryRequest.body(model: "m", transcript: "t"))
    }

    func testInstructionsContent() {
        let i = SummaryRequest.instructions
        XCTAssertGreaterThan(i.count, 400)
        for w in ["title", "summary", "keyPoints", "actionItems", "Never invent", "em dashes"] {
            XCTAssertTrue(i.contains(w), w)
        }
        XCTAssertFalse(i.contains("\u{2014}"))
        XCTAssertFalse(i.contains("stub"))
    }

    func testParseGood() throws {
        let r = try SummaryParser.parse(wrap(good))
        XCTAssertEqual(r, SummaryResult(title: "Budget plan", summary: "We met. We set the budget.", keyPoints: ["A", "B"], actionItems: ["Send it"]))
    }

    func testParseMultipleTextPartsConcatenate() throws {
        let o: [String: Any] = ["output": [["type": "message", "content": [
            ["type": "output_text", "text": #"{"title":"T","summ"#],
            ["type": "output_text", "text": #"ary":"S"}"#],
        ]]]]
        let r = try SummaryParser.parse(try JSONSerialization.data(withJSONObject: o))
        XCTAssertEqual(r.title, "T"); XCTAssertEqual(r.summary, "S")
    }

    func testFencedAndMissingFields() throws {
        let r = try SummaryParser.parse(wrap("```json\n{\"summary\":\"  Only this  \",\"keyPoints\":[\" a \",\"\",\"  \"]}\n```"))
        XCTAssertEqual(r, SummaryResult(title: "", summary: "Only this", keyPoints: ["a"], actionItems: []))
        XCTAssertEqual(try SummaryParser.parseText("```\n\(good)\n```").title, "Budget plan")
        XCTAssertEqual(try SummaryParser.parseText("{}"), SummaryResult(title: "", summary: "", keyPoints: [], actionItems: []))
    }

    func testBadJSON() {
        XCTAssertThrowsError(try SummaryParser.parseText("not json")) { XCTAssertEqual($0 as? SummaryError, .badJSON) }
        XCTAssertThrowsError(try SummaryParser.parse(wrap("nope"))) { XCTAssertEqual($0 as? SummaryError, .badJSON) }
        XCTAssertThrowsError(try SummaryParser.parse(Data("xx".utf8))) { XCTAssertEqual($0 as? SummaryError, .badJSON) }
    }

    func testRefusal() {
        let o: [String: Any] = ["output": [["type": "message", "content": [["type": "refusal", "refusal": "No can do"]]]]]
        let d = try! JSONSerialization.data(withJSONObject: o)
        XCTAssertThrowsError(try SummaryParser.parse(d)) { XCTAssertEqual($0 as? SummaryError, .refusal("No can do")) }
    }

    func testErrorJSON() {
        let d = Data(#"{"error":{"message":"Bad key","type":"auth"}}"#.utf8)
        XCTAssertThrowsError(try SummaryParser.parse(d)) { XCTAssertEqual($0 as? SummaryError, .api("Bad key")) }
    }

    func testIncompleteAndNoOutput() {
        let inc = Data(#"{"status":"incomplete","incomplete_details":{"reason":"max_output_tokens"},"output":[]}"#.utf8)
        XCTAssertThrowsError(try SummaryParser.parse(inc)) { XCTAssertEqual($0 as? SummaryError, .incomplete("max_output_tokens")) }
        XCTAssertThrowsError(try SummaryParser.parse(Data(#"{"status":"completed","output":[]}"#.utf8))) {
            XCTAssertEqual($0 as? SummaryError, .noOutput)
        }
    }

    // MARK: SSE
    func delta(_ s: String) -> [String] {
        let d = try! JSONSerialization.data(withJSONObject: ["type": "response.output_text.delta", "delta": s])
        return ["event: response.output_text.delta", "data: " + String(data: d, encoding: .utf8)!, ""]
    }

    func testStreamDeltas() throws {
        var lines = ["event: response.created", #"data: {"type":"response.created"}"#, ""]
        let parts = [#"{"title":"Hi","#, #""summary":"S","keyPoints":["k"],"#, #""actionItems":[]}"#]
        for p in parts { lines += delta(p) }
        lines += ["event: response.output_text.done", #"data: {"type":"response.output_text.done"}"#]
        let r = try SummaryParser.parseStream(lines)
        XCTAssertEqual(r, SummaryResult(title: "Hi", summary: "S", keyPoints: ["k"], actionItems: []))
    }

    func testStreamCompletedPreferred() throws {
        let full: [String: Any] = ["type": "response.completed", "response": [
            "output": [["type": "message", "content": [["type": "output_text", "text": good]]]]]]
        let data = try JSONSerialization.data(withJSONObject: full)
        var lines = delta(#"{"title":"Partial"}"#)
        lines += ["event: response.completed", "data: " + String(data: data, encoding: .utf8)!]
        XCTAssertEqual(try SummaryParser.parseStream(lines).title, "Budget plan")
    }

    func testStreamFailedAndError() {
        let failed = ["event: response.failed", #"data: {"type":"response.failed","response":{"error":{"message":"Overloaded"}}}"#]
        XCTAssertThrowsError(try SummaryParser.parseStream(failed)) { XCTAssertEqual($0 as? SummaryError, .api("Overloaded")) }
        let err = ["event: error", #"data: {"type":"error","message":"Boom"}"#]
        XCTAssertThrowsError(try SummaryParser.parseStream(err)) { XCTAssertEqual($0 as? SummaryError, .api("Boom")) }
    }

    func testStreamRefusalAndEmpty() {
        let ref = [#"data: {"type":"response.refusal.delta","delta":"No "}"#, #"data: {"type":"response.refusal.delta","delta":"way"}"#]
        XCTAssertThrowsError(try SummaryParser.parseStream(ref)) { XCTAssertEqual($0 as? SummaryError, .refusal("No way")) }
        XCTAssertThrowsError(try SummaryParser.parseStream([])) { XCTAssertEqual($0 as? SummaryError, .noOutput) }
    }
}
