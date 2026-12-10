import Foundation

/// Summary route and model choice. API model names checked on developers.openai.com/api/docs/models (2026-12-09).
enum AISettings {
    struct Model: Identifiable, Hashable {
        let id: String
        let name: String
    }

    /// Models for the API key route. The ChatGPT route uses the account's own list (GET /v1/models).
    static let models: [Model] = [
        Model(id: "gpt-6.2-sol", name: "GPT-6.2 Sol"),
        Model(id: "gpt-6-luna", name: "GPT-6 Luna"),
        Model(id: "gpt-6.2-astra", name: "GPT-6.2 Astra"),
    ]
    static let defaultModel = "gpt-6.2-sol"
    private static let key = "summaryModel"
    private static let chatGPTKey = "chatgptModel"

    /// API key route model.
    static var model: String {
        get { UserDefaults.standard.string(forKey: key) ?? defaultModel }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }

    /// ChatGPT route model (a slug from the account's list). Nil = the default pick.
    static var chatGPTModel: String? {
        get { UserDefaults.standard.string(forKey: chatGPTKey) }
        set { UserDefaults.standard.set(newValue, forKey: chatGPTKey) }
    }

    /// How summaries run. Never switches by itself on an error: a ChatGPT failure stays a ChatGPT failure.
    enum Route: Equatable {
        /// The user's ChatGPT plan (signed in, or expired: the page asks the user to sign in again).
        case chatGPT
        /// The user's own OpenAI API key.
        case apiKey
        /// No way to summarize yet.
        case none
    }

    @MainActor
    static var route: Route {
        switch ChatGPTAccount.shared.status {
        case .signedIn, .expired: return .chatGPT
        case .none, .planOff: return Keychain.hasAPIKey ? .apiKey : .none
        }
    }
}
