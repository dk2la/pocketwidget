import Foundation

/// Where the assistant's answers come from. The two CLI backends spend the
/// user's existing chat subscription instead of metered API credits.
enum AssistantProvider: String, Codable, CaseIterable, Identifiable, Sendable {
    /// Local `claude` CLI — covered by a Claude Pro/Max subscription.
    case claudeCode
    /// Local `codex` CLI — covered by a ChatGPT Plus/Pro subscription.
    case codex
    /// Any OpenAI-compatible HTTP endpoint, billed per token.
    case api

    var id: String { rawValue }

    var title: String {
        switch self {
        case .claudeCode: "Claude"
        case .codex: "ChatGPT"
        case .api: "API"
        }
    }

    /// The command-line program this provider drives, if any. Commands as
    /// documented on 2026-11-25: https://code.claude.com/docs/en/setup and
    /// https://developers.openai.com/codex/cli
    var program: CLIProgram? {
        switch self {
        case .claudeCode:
            CLIProgram(
                name: "claude",
                signIn: "auth login",
                installer: "curl -fsSL https://claude.ai/install.sh | bash",
                cask: "claude-code",
                package: "@anthropic-ai/claude-code"
            )
        case .codex:
            CLIProgram(
                name: "codex",
                signIn: "login",
                // Without the variable the installer stops to ask whether
                // to start Codex right away.
                installer: "curl -fsSL https://chatgpt.com/codex/install.sh | CODEX_NON_INTERACTIVE=1 sh",
                cask: "codex",
                package: "@openai/codex"
            )
        case .api: nil
        }
    }

    var executableName: String? { program?.name }
    var isCLI: Bool { program != nil }
}

/// A provider's command-line program: how it signs in and gets installed.
struct CLIProgram {
    let name: String
    /// What signs the person in, after the program's name or path.
    let signIn: String
    /// The vendor's own installer, which needs only `curl`.
    let installer: String
    /// Homebrew cask and npm package of the same program.
    let cask: String
    let package: String
}

/// Assistant provider configuration. Non-secret parts live in UserDefaults;
/// the API key lives in the Keychain.
struct AssistantConfig: Codable, Equatable {
    var provider: AssistantProvider
    var baseURL: String
    var model: String

    static let defaultsKey = "assistant.config.v1"
    static let keychainService = "com.dk2la.pocket.assistant"
    static let defaultBaseURL = "https://api.openai.com/v1"

    init(provider: AssistantProvider = .api, baseURL: String = defaultBaseURL, model: String = "") {
        self.provider = provider
        self.baseURL = baseURL
        self.model = model
    }

    /// Hand-written so configs stored before providers existed still decode.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        provider = try container.decodeIfPresent(AssistantProvider.self, forKey: .provider) ?? .api
        baseURL = try container.decodeIfPresent(String.self, forKey: .baseURL) ?? Self.defaultBaseURL
        model = try container.decodeIfPresent(String.self, forKey: .model) ?? ""
    }
}

/// Endpoint presets for the API provider — the hosts people actually use.
struct AssistantAPIPreset: Identifiable, Equatable {
    let title: String
    let baseURL: String
    let sampleModel: String

    var id: String { title }

    static let openai = Self(title: "OpenAI", baseURL: "https://api.openai.com/v1", sampleModel: "gpt-5-mini")
    static let anthropic = Self(title: "Anthropic", baseURL: "https://api.anthropic.com/v1", sampleModel: "claude-opus-5")
    static let openrouter = Self(title: "OpenRouter", baseURL: "https://openrouter.ai/api/v1", sampleModel: "anthropic/claude-opus-5")
    static let perplexity = Self(title: "Perplexity", baseURL: "https://api.perplexity.ai", sampleModel: "sonar-pro")
    static let ollama = Self(title: "Ollama", baseURL: "http://localhost:11434/v1", sampleModel: "llama3.2")
    static let all = [openai, anthropic, openrouter, perplexity, ollama]

    static func matching(_ baseURL: String) -> AssistantAPIPreset? {
        let normalized = baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        return all.first { $0.baseURL == normalized }
    }
}

/// One transcript entry. Tool rows render as a mono "⚙ set_timer(25)" line
/// between the user's request and the assistant's summary.
struct AssistantMessage: Identifiable, Equatable {
    enum Role: Equatable {
        case user
        case assistant
        case tool
    }

    let id = UUID()
    var role: Role
    var text: String
    /// For `.tool` rows: the rendered call, e.g. "set_timer(25)".
    var toolLabel: String?
    var isError = false
}
