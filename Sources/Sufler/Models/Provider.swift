import Foundation

/// A preset fixes the destination as well as the wire protocol. A saved key
/// for one destination can never be selected by editing another preset.
enum Provider: String, Codable, CaseIterable, Identifiable {
    case deepSeek, gemini, claude, openRouter, openAI, ollama, lmStudio, compatible
    var id: String { rawValue }

    var name: String {
        switch self {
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
        case .ollama: "http://127.0.0.1:11434/v1"
        case .lmStudio: "http://127.0.0.1:1234/v1"
        case .compatible: ""
        }
    }

    var suggestedModel: String {
        switch self {
        case .deepSeek: "deepseek-flash"
        case .gemini: "gemini-3.1-flash-lite"
        case .claude: "claude-haiku-5-5"
        case .openAI: "gpt-5.4-mini"
        case .openRouter, .ollama, .lmStudio, .compatible: ""
        }
    }

    var local: Bool { self == .ollama || self == .lmStudio }
    var keyRequired: Bool { !local && self != .compatible }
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
        let base = try endpoint()
        value.address = provider == .compatible ? base.absoluteString : ""
        value.model = model.clean
        value.keyed = keyed || provider.keyRequired
        if needsModel {
            guard !value.model.isEmpty, value.model.utf8.count <= 256, !value.model.contains(where: \.isNewline)
            else { throw Issue("Выберите модель из списка или введите её идентификатор.") }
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

    init(_ profile: ProviderProfile, key: String, needsModel: Bool = true) throws {
        self.profile = try profile.normalized(needsModel: needsModel)
        self.key = key.clean
        guard self.key.isEmpty == !self.profile.keyed, self.key.utf8.count <= 4096,
            self.key.utf8.allSatisfy({ (33...126).contains($0) })
        else { throw Issue("Проверьте API-ключ в разделе «Подключение».") }
    }
}
