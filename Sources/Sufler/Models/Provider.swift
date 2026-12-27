import Foundation

/// A preset fixes the destination as well as the wire protocol. A saved key
/// for one destination can never be selected by editing another preset.
enum Provider: String, Codable, CaseIterable, Identifiable {
    case deepSeek, gemini, claude, openRouter, openAI, ollama, lmStudio, compatible
    case antigravity, copilot, claudeCode, ollamaCloud

    var id: String { rawValue }
    static var apiCases: [Provider] { allCases.filter { !$0.plan } }
    static var plans: [Provider] { allCases.filter(\.plan) }
    var plan: Bool { cli != nil || self == .ollamaCloud }
    var cli: String? {
        switch self {
        case .antigravity: "agy"
        case .copilot: "copilot"
        case .claudeCode: "claude"
        default: nil
        }
    }

    var signIn: String {
        switch self {
        case .antigravity: "agy login"
        case .copilot: "copilot login"
        case .claudeCode: "claude auth login"
        case .ollamaCloud: "ollama signin"
        default: ""
        }
    }

    var installURL: URL? {
        switch self {
        case .antigravity: URL(string: "https://antigravity.google/docs/getting-started/?app=antigravity&tab=cli")
        case .copilot:
            URL(string: "https://docs.github.com/en/copilot/how-tos/copilot-cli/set-up-copilot-cli/install-copilot-cli")
        case .claudeCode: URL(string: "https://code.claude.com/docs/en/setup")
        case .ollamaCloud: URL(string: "https://ollama.com/download/mac")
        default: nil
        }
    }

    var usageURL: URL? {
        switch self {
        case .copilot: URL(string: "https://github.com/settings/billing/usage")
        case .claudeCode: URL(string: "https://claude.ai/settings/usage")
        case .ollamaCloud: URL(string: "https://ollama.com/settings")
        default: nil
        }
    }

    static func cloudModel(_ value: String) -> Bool {
        value.hasSuffix(":cloud") || value.hasSuffix("-cloud")
    }

    var name: String {
        switch self {
        case .antigravity: "Gemini · Google Antigravity"
        case .copilot: "GitHub Copilot"
        case .claudeCode: "Claude Code"
        case .ollamaCloud: "Ollama Cloud"
        case .deepSeek: "DeepSeek"
        case .gemini: "Google Gemini"
        case .claude: "Claude"
        case .openRouter: "OpenRouter"
        case .openAI: "OpenAI API"
        case .ollama: "Ollama"
        case .lmStudio: "LM Studio"
        case .compatible: "Свой сервер"
        }
    }

    var base: String {
        switch self {
        case .deepSeek: "https://api.deepseek.com"
        case .gemini: "https://generativelanguage.googleapis.com/v1beta/openai"
        case .claude: "https://api.anthropic.com/v1"
        case .openRouter: "https://openrouter.ai/api/v1"
        case .openAI: "https://api.openai.com/v1"
        case .ollama, .ollamaCloud: "http://127.0.0.1:11434/v1"
        case .lmStudio: "http://127.0.0.1:1234/v1"
        case .compatible, .antigravity, .copilot, .claudeCode: ""
        }
    }

    var suggestedModel: String {
        switch self {
        case .antigravity: "gemini-4-hydrogen-low"
        case .copilot: "gpt-5.4-mini"
        case .claudeCode: "haiku"
        case .ollamaCloud: "gemma4:cloud"
        case .deepSeek: "deepseek-flash"
        case .gemini: "gemini-3.1-flash-lite"
        case .claude: "claude-haiku-5-5"
        case .openAI: "gpt-5.4-mini"
        case .openRouter, .ollama, .lmStudio, .compatible: ""
        }
    }

    var local: Bool { self == .ollama || self == .lmStudio }
    var keyRequired: Bool { !plan && !local && self != .compatible }
}

/// This is the only part written to preferences. A key, if any, lives in
/// Keychain under the normalized service URL including its port and path.
struct ProviderProfile: Codable, Equatable {
    var provider: Provider
    var model: String
    var address: String
    var images: Bool
    var keyed: Bool

    init(_ provider: Provider, model: String? = nil, address: String = "", images: Bool = false, keyed: Bool = false) {
        self.provider = provider
        self.model = model ?? provider.suggestedModel
        self.address = address
        self.images = images
        self.keyed = keyed || provider.keyRequired
    }

    func endpoint() throws -> URL {
        let raw = provider == .compatible ? address.clean : provider.base
        let badAddress = Issue(
            "Нужен базовый адрес HTTPS без логина, ключа и параметров. Для сервера на этом Mac можно использовать HTTP."
        )
        guard raw.count <= 1024, !raw.contains("\\"),
            var url = URLComponents(string: raw, encodingInvalidCharacters: false),
            let host = url.host?.lowercased(), !host.isEmpty,
            let scheme = url.scheme?.lowercased(),
            scheme == "https" || (scheme == "http" && ["127.0.0.1", "localhost", "[::1]", "::1"].contains(host)),
            url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
            !(url.percentEncodedHost ?? "").contains("%"), !url.percentEncodedPath.contains("%"),
            (1...65535).contains(url.port ?? 443),
            !url.path.split(separator: "/").contains(where: { $0 == "." || $0 == ".." })
        else { throw badAddress }
        url.scheme = scheme
        url.host = host
        while url.path.hasSuffix("/") { url.path.removeLast() }
        let suffix = "/chat/completions"
        if url.path.hasSuffix(suffix) { url.path.removeLast(suffix.count) }
        guard let result = url.url else { throw badAddress }
        return result
    }

    var name: String {
        if provider == .compatible, let host = try? endpoint().host { return host }
        return provider.name
    }

    func normalized(needsModel: Bool = true) throws -> Self {
        var value = self
        if provider.plan {
            guard !keyed, address.isEmpty, !images || provider.cli == nil else {
                throw Issue("Для подписки используйте вход в официальный клиент.")
            }
        }
        if provider.cli == nil {
            let base = try endpoint()
            value.address = provider == .compatible ? base.absoluteString : ""
        }
        value.model = model.clean
        value.keyed = keyed || provider.keyRequired
        if needsModel {
            guard !value.model.isEmpty, value.model.utf8.count <= 256, !value.model.contains(where: \.isNewline)
            else { throw Issue("Выберите модель из списка или введите её идентификатор.") }
            if provider.cli != nil {
                guard value.model.utf8.count <= 120,
                    value.model.range(of: "^[a-zA-Z0-9][a-zA-Z0-9._-]*$", options: .regularExpression) != nil,
                    provider != .antigravity || value.model.hasPrefix("gemini-"),
                    provider != .claudeCode || ["haiku", "sonnet", "opus"].contains(value.model)
                        || value.model.hasPrefix("claude-")
                else { throw Issue("Выберите доступную модель из списка этого клиента.") }
            }
            if provider == .ollamaCloud && !Provider.cloudModel(value.model) {
                throw Issue("Укажите облачную модель Ollama с окончанием :cloud или -cloud.")
            }
        }
        return value
    }

    func keyAccount() throws -> String { try provider.rawValue + "|" + endpoint().absoluteString }
}

/// Intentionally neither Codable nor a part of SessionStore's published state.
struct ProviderAccess: CustomStringConvertible {
    var description: String { "ProviderAccess(\(profile.provider.rawValue))" }
    let profile: ProviderProfile
    let key: String
    // Share only the last account snapshot across all answer lanes. Each
    // request still has its own process, prompt and cancellation handle.
    let planClient: PlanClient?

    init(
        _ profile: ProviderProfile, key: String, needsModel: Bool = true,
        locate: @escaping (Provider) throws -> PlanProcess.Installation = PlanProcess.Installation.find
    ) throws {
        self.profile = try profile.normalized(needsModel: needsModel)
        self.key = key.clean
        planClient = profile.provider.cli == nil ? nil : PlanClient(self.profile, locate: locate)
        guard self.key.isEmpty == !self.profile.keyed, self.key.utf8.count <= 4096,
            self.key.utf8.allSatisfy({ (33...126).contains($0) })
        else { throw Issue("Проверьте API-ключ в разделе «Подключение».") }
    }
}
