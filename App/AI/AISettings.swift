import Foundation

/// Summary model choice. Names checked on developers.openai.com/api/docs/models (2026-12-09).
enum AISettings {
    struct Model: Identifiable, Hashable {
        let id: String
        let name: String
    }

    static let models: [Model] = [
        Model(id: "gpt-6.2-sol", name: "GPT-6.2 Sol"),
        Model(id: "gpt-6-luna", name: "GPT-6 Luna"),
        Model(id: "gpt-6.2-astra", name: "GPT-6.2 Astra"),
    ]
    static let defaultModel = "gpt-6.2-sol"
    private static let key = "summaryModel"

    static var model: String {
        get { UserDefaults.standard.string(forKey: key) ?? defaultModel }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }

    /// Sign in with ChatGPT is not in build 1 (see docs/SIWC.md).
    static let chatGPTSignInEnabled = false
}
