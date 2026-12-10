import Foundation
import SiftCore

/// One summary on the user's ChatGPT plan: POST /v1/responses with the OAuth access token, store false,
/// stream true, success only after response.completed. Never falls back to the API key or anything else.
/// Never logs request bodies, response bodies or tokens.
enum ChatGPTClient {
    private struct SendFailure: Error {
        let failure: ChatGPTFailure
        let status: Int?
    }

    @MainActor
    static func summarize(transcript: String, model: String) async -> Result<SummaryResult, ChatGPTFailure> {
        let account = ChatGPTAccount.shared
        var token: String
        do { token = try await account.accessToken() } catch { return .failure(ChatGPTAccount.failure(error)) }
        var structured = true
        var retriedAuth = false
        while true {
            switch await send(transcript: transcript, model: model, token: token, structured: structured) {
            case .success(let result):
                return .success(result)
            case .failure(let f) where f.status == 401:
                // Refresh once (unless another request already did), then retry once.
                guard !retriedAuth else {
                    account.tokenRejected(token)
                    return .failure(.signedOut)
                }
                retriedAuth = true
                do { token = try await account.accessToken(replacing: token) } catch {
                    return .failure(ChatGPTAccount.failure(error))
                }
            case .failure(let f):
                // Structured output may not be supported on this route: ask again without text.format.
                if case .unsupported(let param) = f.failure, structured, param?.hasPrefix("text") ?? true {
                    structured = false
                    continue
                }
                return .failure(f.failure)
            }
        }
    }

    private static func send(transcript: String, model: String, token: String,
                             structured: Bool) async -> Result<SummaryResult, SendFailure> {
        var request = URLRequest(url: ChatGPTAuth.responsesURL, cachePolicy: .reloadIgnoringLocalCacheData,
                                 timeoutInterval: 120)
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        request.httpBody = SummaryRequest.chatGPTBody(model: model, transcript: transcript, structured: structured)

        let bytes: URLSession.AsyncBytes
        let response: URLResponse
        do {
            (bytes, response) = try await ChatGPTNet.session.bytes(for: request)
        } catch {
            return .failure(SendFailure(failure: ChatGPTAccount.failure(error), status: nil))
        }
        guard let http = response as? HTTPURLResponse else {
            return .failure(SendFailure(failure: .unavailable, status: nil))
        }
        guard (200..<300).contains(http.statusCode) else {
            var body = Data()
            do {
                for try await byte in bytes {
                    body.append(byte)
                    if body.count > 65_536 { break }
                }
            } catch {}
            return .failure(SendFailure(failure: ChatGPTFailure.classify(status: http.statusCode, body: body),
                                        status: http.statusCode))
        }

        var lines: [String] = []
        do {
            for try await line in bytes.lines { lines.append(line) }
        } catch {
            return .failure(SendFailure(failure: ChatGPTAccount.failure(error), status: nil))
        }
        do {
            return .success(try SummaryParser.parseStream(lines, requireCompleted: true))
        } catch let e as SummaryError {
            return .failure(SendFailure(failure: ChatGPTFailure.from(e), status: nil))
        } catch {
            return .failure(SendFailure(failure: .failed(nil), status: nil))
        }
    }
}
