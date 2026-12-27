import AppKit
import Foundation

/// A setup attempt is local to the sheet. No preferences, active clients or
/// Keychain entries owned by Sufler change until the new connection is ready.
@MainActor
final class BrowserSignIn: ObservableObject {
    nonisolated static let expired = Issue("Время ожидания входа истекло. Попробуйте ещё раз.")
    @Published private(set) var status = ""
    private var downloadID: UUID?
    private let open: (URL) -> Bool
    private let ollama: OllamaSession

    init(open: @escaping (URL) -> Bool = { NSWorkspace.shared.open($0) }, ollama: OllamaSession? = nil) {
        self.open = open
        self.ollama = ollama ?? .shared
    }

    nonisolated static func trusted(_ url: URL, for client: SubscriptionClient) -> Bool {
        guard url.scheme == "https", url.user == nil, url.password == nil, url.fragment == nil,
            url.port == nil, let host = url.host?.lowercased()
        else { return false }
        switch client {
        case .codex: return ["auth.openai.com", "auth.chatgpt.com", "chatgpt.com"].contains(host)
        case .ollama: return host == "ollama.com" && url.path == "/connect"
        default: return false  // these clients open their own browser
        }
    }

    private func prepare(_ tool: SubscriptionClient) async throws -> URL {
        try Task.checkCancellation()
        if let file = tool.existing() {
            if file == tool.path(in: SubscriptionClient.folder) {
                status = "Проверяю подпись \(tool.name)…"
                try await Task.detached { try tool.verify(file) }.value
            }
            return file
        }
        let id = UUID()
        downloadID = id
        defer { downloadID = nil }
        status = "Загружаю \(tool.name) · \(tool.size)"
        return try await tool.download { [weak self] value in
            Task { @MainActor in
                guard let self, self.downloadID == id else { return }
                self.status =
                    value == 100 ? "Проверяю пакет и подпись \(tool.name)…" : "Загружаю \(tool.name) · \(value)%"
            }
        }
    }

    func chatGPT() async throws {
        defer { status = "" }
        let executable = try await prepare(.codex)
        try Task.checkCancellation()
        status = "Проверяю подключение ChatGPT…"
        let client = CodexClient(binary: executable)
        defer { client.close() }
        try await client.browserLogin { url in
            status = "Подтвердите вход в браузере"
            return open(url)
        }
    }

    func authorize(_ access: ProviderAccess) async throws {
        defer { status = "" }
        guard let tool = SubscriptionClient(access.profile.provider) else { throw PlanProcess.invalid }
        if tool == .ollama {
            let wasRunning = ollama.ownsServer
            do {
                if !(await ollama.running()) {
                    let binary = try await prepare(tool)
                    status = "Запускаю Ollama…"
                    try await ollama.ensureRunning(binary: binary)
                }
                status = "Проверяю аккаунт Ollama…"
                try await ollama.signIn { url in
                    status = "Подтвердите вход в браузере"
                    return open(url)
                }
            } catch {
                if !wasRunning { ollama.stop() }
                throw error
            }
        } else {
            _ = try await prepare(tool)
            try Task.checkCancellation()
            guard let plan = access.planClient else { throw PlanProcess.invalid }
            status = "Проверяю вход в \(tool.name)…"
            try await plan.authorize { [weak self] in
                self?.status = "Завершите вход в браузере · \(tool.name)"
            }
        }
    }

    func probe(_ access: ProviderAccess, http: ProviderHTTP) async throws -> Double {
        status = "Проверяю ответ модели…"
        defer { status = "" }
        let started = Date()
        if let plan = access.planClient {
            try await plan.probe()
        } else {
            let reply = try await http.probe(access)
            if access.profile.provider == .ollamaCloud
                && !["4", "4.", "четыре", "четыре."].contains(reply.clean.lowercased())
            {
                throw Issue("Ollama Cloud не вернула ожидаемый ответ. Проверьте модель и лимиты.")
            }
        }
        try Task.checkCancellation()
        return -started.timeIntervalSinceNow
    }
}
