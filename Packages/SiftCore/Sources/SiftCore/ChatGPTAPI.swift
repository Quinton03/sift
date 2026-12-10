import Foundation

/// Why a ChatGPT-plan request failed. Each case has one short line for the recording page.
/// No case ever switches the request to another billing path.
public enum ChatGPTFailure: Error, Equatable, Sendable {
    case usageLimit
    case notEligible
    case signedOut
    case planOff
    case unavailable
    case accessDenied
    case noConnection
    case modelNotFound
    case unsupported(param: String?)
    case failed(String?)

    public var message: String {
        switch self {
        case .usageLimit: return "ChatGPT usage limit reached"
        case .notEligible: return "This ChatGPT plan cannot be used in Sift"
        case .signedOut: return "Signed out of ChatGPT"
        case .planOff: return "ChatGPT plan use is off"
        case .unavailable: return "ChatGPT is not available. Try again later."
        case .accessDenied: return "ChatGPT access denied"
        case .noConnection: return "No connection"
        case .modelNotFound: return "Model not available"
        case .unsupported: return "ChatGPT does not support this request"
        case .failed(let text): return text ?? "Summary failed"
        }
    }

    /// The recording page offers "Manage usage" for this one.
    public static let usageLimitMessage = ChatGPTFailure.usageLimit.message
    /// The recording page offers "Sign in" for these.
    public static let signInMessages: Set<String> = [ChatGPTFailure.signedOut.message, ChatGPTFailure.planOff.message]

    /// From a known error code first, then the HTTP status.
    public static func classify(code: String?, status: Int?, param: String? = nil, message: String? = nil) -> ChatGPTFailure {
        switch code ?? "" {
        case "subscription_sharing_usage_limit_exceeded": return .usageLimit
        case "subscription_sharing_user_not_eligible": return .notEligible
        case "subscription_sharing_usage_unavailable", "subscription_sharing_user_unavailable": return .unavailable
        case "subscription_sharing_invalid_user": return .signedOut
        case "subscription_sharing_unsupported_capability": return .unsupported(param: param)
        case "subscription_sharing_route_not_supported", "chatpass_v2_scope_not_authorized",
             "chatpass_v2_invalid_authorization_context": return .accessDenied
        case "model_not_found": return .modelNotFound
        case "rate_limit_exceeded", "insufficient_quota": return .usageLimit
        default: break
        }
        switch status ?? 0 {
        case 401: return .signedOut
        case 403: return .accessDenied
        case 404: return .modelNotFound
        case 429: return .usageLimit
        case 500...599: return .unavailable
        default: return .failed(shortLine(message))
        }
    }

    /// A non-2xx body: {"error": {code, message, param}}, {"error": "code"} or {"detail": "..."}.
    public static func classify(status: Int, body: Data) -> ChatGPTFailure {
        let obj = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
        if let err = obj?["error"] as? [String: Any] {
            return classify(code: err["code"] as? String, status: status, param: err["param"] as? String,
                            message: err["message"] as? String)
        }
        if let code = obj?["error"] as? String { return classify(code: code, status: status) }
        // {"detail": ...} is diagnostic text, not a code.
        return classify(code: nil, status: status, message: nil)
    }

    /// A summary stream error (response.failed / error event).
    public static func from(_ error: SummaryError) -> ChatGPTFailure {
        switch error {
        case .failed(let code, let message, let param): return classify(code: code, status: nil, param: param, message: message)
        case .api(let message): return .failed(shortLine(message))
        case .refusal: return .failed("The model refused")
        case .incomplete, .noOutput, .badJSON: return .failed(nil)
        }
    }

    static func shortLine(_ text: String?) -> String? {
        guard let text else { return nil }
        let line = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !line.isEmpty, !line.hasPrefix("{"), !line.hasPrefix("[") else { return nil }
        return line.count > 160 ? String(line.prefix(157)) + "..." : line
    }
}

/// GET /v1/models for the signed-in ChatGPT account.
public enum ModelCatalog {
    public struct Entry: Codable, Equatable, Sendable, Identifiable {
        public var slug: String
        public var name: String
        public var id: String { slug }
        public init(slug: String, name: String) { self.slug = slug; self.name = name }
    }

    /// Default order for summaries: the everyday model first, then faster ones.
    public static let preferred = ["gpt-6.2-sol", "gpt-6.1-terra", "gpt-6-luna"]

    /// {"models": [{slug, display_name, visibility}]}: keep visibility "list", in server order.
    public static func parse(_ data: Data) -> [Entry] {
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let models = obj["models"] as? [[String: Any]] else { return [] }
        var seen = Set<String>()
        return models.compactMap { m in
            guard (m["visibility"] as? String) == "list",
                  let slug = m["slug"] as? String, !slug.isEmpty, seen.insert(slug).inserted else { return nil }
            let name = (m["display_name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? slug
            return Entry(slug: slug, name: name)
        }
    }

    /// The saved choice if the account still lists it, else the first preferred one listed, else the first listed.
    public static func pick(saved: String?, entries: [Entry], preferred: [String] = preferred) -> String? {
        let slugs = entries.map(\.slug)
        if let saved, slugs.contains(saved) { return saved }
        if let p = preferred.first(where: { slugs.contains($0) }) { return p }
        return slugs.first
    }
}
