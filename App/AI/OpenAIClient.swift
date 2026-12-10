import Foundation
import SiftCore

/// POST https://api.openai.com/v1/responses for one summary. Ephemeral session, store false (in the body).
/// Never logs request bodies, response bodies, keys or error text.
enum OpenAIClient {
    static let endpoint = URL(string: "https://api.openai.com/v1/responses")!

    /// A short message for the recording page.
    struct Failure: Error, Equatable {
        let message: String
    }

    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 120
        c.timeoutIntervalForResource = 300
        c.urlCache = nil
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.httpShouldSetCookies = false
        c.httpCookieAcceptPolicy = .never
        c.waitsForConnectivity = false
        return URLSession(configuration: c)
    }()

    static func summarize(transcript: String, model: String, apiKey: String) async -> Result<SummaryResult, Failure> {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return .failure(Failure(message: "Invalid API key")) }

        var request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 120)
        request.httpMethod = "POST"
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = SummaryRequest.body(model: model, transcript: transcript)

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            return .failure(Failure(message: message(for: error)))
        }
        guard let http = response as? HTTPURLResponse else { return .failure(Failure(message: "Summary failed")) }
        guard (200..<300).contains(http.statusCode) else {
            return .failure(Failure(message: message(status: http.statusCode, body: data)))
        }
        do {
            return .success(try SummaryParser.parse(data))
        } catch let error as SummaryError {
            return .failure(Failure(message: message(for: error)))
        } catch {
            return .failure(Failure(message: "Summary failed"))
        }
    }

    // MARK: - Messages

    static func message(status: Int, body: Data) -> String {
        switch status {
        case 401: return "Invalid API key"
        case 403: return "Access denied"
        case 404: return "Model not found"
        case 429: return "Rate limit or quota reached"
        case 500...599: return "OpenAI is not available"
        default: return apiMessage(body) ?? "Summary failed"
        }
    }

    static func message(for error: Error) -> String {
        guard let e = error as? URLError else { return "Summary failed" }
        switch e.code {
        case .notConnectedToInternet, .networkConnectionLost, .cannotFindHost, .cannotConnectToHost,
             .dnsLookupFailed, .dataNotAllowed, .internationalRoamingOff, .callIsActive:
            return "No connection"
        case .timedOut, .badServerResponse:
            return "OpenAI is not available"
        default:
            return "Summary failed"
        }
    }

    static func message(for error: SummaryError) -> String {
        switch error {
        case .refusal: return "The model refused"
        case .api(let text): return short(text) ?? "Summary failed"
        case .failed(_, let text, _): return short(text) ?? "Summary failed"
        case .incomplete, .noOutput, .badJSON: return "Summary failed"
        }
    }

    /// error.message from an error body, as one short line. Never raw JSON.
    private static func apiMessage(_ body: Data) -> String? {
        guard let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              let error = json["error"] as? [String: Any],
              let text = error["message"] as? String else { return nil }
        return short(text)
    }

    private static func short(_ text: String) -> String? {
        let line = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !line.isEmpty, !line.hasPrefix("{"), !line.hasPrefix("[") else { return nil }
        return line.count > 160 ? String(line.prefix(157)) + "..." : line
    }
}
