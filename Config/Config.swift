import Foundation

/// Loads API configuration from Secrets.plist at runtime.
///
/// SETUP:
///   1. Copy Config/Secrets.sample.plist → Config/Secrets.plist
///   2. Fill in your API key and model details
///   3. Add Secrets.plist to your Xcode target (but NOT to git — add to .gitignore)
///
/// To switch between Claude and OpenAI, change BASE_URL and MODEL_ID in Secrets.plist:
///   Claude  → BASE_URL: https://api.anthropic.com/v1/messages  | MODEL_ID: claude-haiku-4-5
///   OpenAI  → BASE_URL: https://api.openai.com/v1/chat/completions | MODEL_ID: gpt-4o
struct AppConfig {

    static let shared = AppConfig()

    let apiKey: String
    let baseURL: URL
    let modelID: String

    private init() {
        guard
            let url  = Bundle.main.url(forResource: "Secrets", withExtension: "plist"),
            let dict = NSDictionary(contentsOf: url) as? [String: String]
        else {
            // Development fallback — LLM calls will fail gracefully; no crash on launch.
            print("⚠️  Secrets.plist not found. Copy Secrets.sample.plist → Secrets.plist and fill in your key.")
            self.apiKey  = "MISSING_KEY"
            self.baseURL = URL(string: "https://api.anthropic.com/v1/messages")!
            self.modelID = "claude-haiku-4-5"
            return
        }

        self.apiKey  = dict["CLAUDE_API_KEY"] ?? "MISSING_KEY"
        self.baseURL = URL(string: dict["BASE_URL"] ?? "") ?? URL(string: "https://api.anthropic.com/v1/messages")!
        self.modelID = dict["MODEL_ID"] ?? "claude-haiku-4-5"
    }
}
