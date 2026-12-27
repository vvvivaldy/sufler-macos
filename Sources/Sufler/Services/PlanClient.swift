import Foundation

/// Uses only the installed client's public command interface. The application
/// never signs in on the user's behalf or obtains an OAuth credential.
final class PlanClient {
    typealias Object = PlanProcess.Object
    private let profile: ProviderProfile
    private let locate: (Provider) throws -> PlanProcess.Installation
    private let lock = NSLock()
    private var lastClaude = PlanUsage()
    private var recent: (date: Date, usage: PlanUsage)?

    init(
        _ profile: ProviderProfile,
        locate: @escaping (Provider) throws -> PlanProcess.Installation = PlanProcess.Installation.find
    ) {
        self.profile = profile
        self.locate = locate
    }

    private static let google = [
        "--no-server", "--settings",
        #"{"useG1Credits":false,"modelProvider":"","allowNonWorkspaceAccess":false,"permissions":{"deny":["read_file(*)","write_file(*)","read_url(*)","execute_url(*)","download_url(*)","command(*)","mcp(*)"]}}"#,
    ]
    private static let claude = ["--safe-mode", "--restricted"]

    // Opening the connection view after a successful check should not
    // start a second client. Sending a prompt always checks the login again.
    func usage(refresh: Bool = true) async throws -> PlanUsage {
        if !refresh, let snapshot = lock.withLock({ recent }), -snapshot.date.timeIntervalSinceNow < 15 {
            return snapshot.usage
        }
        let value = try await readAccount()
        remember(value)
        return value
    }

    private func remember(_ value: PlanUsage) {
        lock.withLock { recent = (Date(), value) }
    }

    static func signInRequired(_ provider: Provider) -> Issue {
        Issue("Войдите в \(provider.name) в разделе «Подключение».")
    }

    /// The official command owns browser launch, callback, and storage. No
    /// pasted codes or client OAuth credentials enter the application.
    func authorize(willOpen: @escaping @MainActor () -> Void) async throws {
        do {
            try await usage().check()
            return
        } catch let problem as Issue where problem == Self.signInRequired(profile.provider) {
            try Task.checkCancellation()
        }
        let args: [String]
        switch profile.provider {
        case .copilot: args = ["--no-auto-update", "login", "--web-flow"]
        case .antigravity: args = ["--no-server", "login"]
        case .claudeCode: args = ["auth", "login", "--claudeai"]
        default: throw PlanProcess.invalid
        }
        let client = try locate(profile.provider)
        await willOpen()
        do {
            try await PlanProcess.run(client, args, timeout: 180) { cli in try cli.waitForLogin() }
        } catch {
            try Task.checkCancellation()
            throw Issue("Вход в \(profile.name) не подтверждён. Повторите попытку и завершите вход в браузере.")
        }
        try Task.checkCancellation()
        try await usage().check()
    }

    private func readAccount() async throws -> PlanUsage {
        let client = try locate(profile.provider)
        switch profile.provider {
        case .copilot:
            return try await PlanProcess.run(client, CopilotSession.arguments) { try CopilotSession($0).usage() }
        case .antigravity:
            let data: Data
            do {
                data = try await PlanProcess.run(client, Self.google + ["usage", "--json"]) { try $0.complete() }
            } catch let failure as Issue where failure == PlanProcess.invalid {
                let signedIn = try await PlanProcess.run(client, ["--no-server", "login", "--status"]) { cli in
                    try cli.exitStatus() == 0
                }
                if !signedIn { throw Self.signInRequired(.antigravity) }
                throw Issue(
                    "Не удалось подтвердить квоту Gemini. Проверьте личный аккаунт Google и доступ к Antigravity.")
            }
            guard let value = try? JSONSerialization.jsonObject(with: data) as? Object else {
                throw PlanProcess.invalid
            }
            return try .gemini(value)
        case .claudeCode:
            let data: Data
            do {
                data = try await PlanProcess.run(client, Self.claude + ["auth", "status", "--json"]) {
                    try $0.complete()
                }
            } catch let failure as Issue where failure == PlanProcess.invalid {
                throw Self.signInRequired(.claudeCode)
            }
            guard let status = try? JSONSerialization.jsonObject(with: data) as? Object,
                status["loggedIn"] as? Bool == true, status["authMethod"] as? String == "claude.ai",
                (status["apiProvider"] as? String ?? "firstParty") == "firstParty",
                (status["apiKeySource"] as? String ?? "none") == "none"
            else { throw Issue("Нужен вход в Claude Code по подписке. Для API-ключа выберите «API и локальные».") }
            return lock.withLock {
                lastClaude.windows.removeAll { ($0.reset ?? .distantFuture) <= Date() }
                return lastClaude
            }
        default: throw PlanProcess.invalid
        }
    }

    func models() async throws -> [String] {
        let client = try locate(profile.provider)
        let names: [String]
        switch profile.provider {
        case .copilot:
            names = try await PlanProcess.run(client, CopilotSession.arguments) { try CopilotSession($0).models() }
        case .antigravity:
            let data = try await PlanProcess.run(client, Self.google + ["models"]) { try $0.complete() }
            names = String(decoding: data, as: UTF8.self).split(whereSeparator: \.isWhitespace).compactMap { token in
                let name = String(token)
                guard name.hasPrefix("gemini-"), (try? ProviderProfile(.antigravity, model: name).normalized()) != nil
                else { return nil }
                return name
            }
        case .claudeCode: names = ["haiku", "sonnet", "opus"]
        default: throw PlanProcess.invalid
        }
        guard !names.isEmpty else { throw Issue("Клиент не вернул список доступных моделей.") }
        return Set(names).sorted()
    }

    func probe() async throws {
        let result = try await generate(
            system: "Отвечай одной цифрой без пояснений.", text: "Сколько будет два плюс два?",
            timeout: 45, update: { _ in })
        guard ["4", "4.", "четыре", "четыре."].contains(result.clean.lowercased()) else {
            throw Issue("Клиент вернул неожиданный ответ на проверочный вопрос. Подключение не изменено.")
        }
    }

    func answer(system: String, text: String, timeout: TimeInterval) -> (
        stream: ProviderHTTP.Stream, continuation: ProviderHTTP.Stream.Continuation
    ) {
        let pair = ProviderHTTP.Stream.makeStream(bufferingPolicy: .bufferingNewest(1))
        let sink = pair.continuation
        let work = Task {
            do {
                let result = try await generate(system: system, text: text, timeout: timeout) { sink.yield($0) }
                try Task.checkCancellation()
                sink.yield(result)
                sink.finish()
            } catch { sink.finish(throwing: error) }
        }
        sink.onTermination = { _ in work.cancel() }
        return pair
    }

    private func generate(system: String, text: String, timeout: TimeInterval, update: @escaping (String) -> Void)
        async throws -> String
    {
        let value = try profile.normalized()
        let client = try locate(value.provider)
        if value.provider == .copilot {
            return try await PlanProcess.run(client, CopilotSession.arguments, timeout: timeout) { cli in
                let session = try CopilotSession(cli, update: update)
                let usage = try session.usage()
                self.remember(usage)
                try usage.check()
                return try session.answer(model: value.model, system: system, text: text)
            }
        }
        try await usage().check()
        try Task.checkCancellation()
        let args: [String]
        let payload: Data
        switch value.provider {
        case .antigravity:
            args =
                Self.google + [
                    "--disable-slash-commands", "--model", value.model, "--input-format",
                    "stream-json",
                    "--output-format", "stream-json",
                ]
            let message: Object = ["event": "user", "message": ["content": system + "\n\n" + text]]
            payload = try JSONSerialization.data(withJSONObject: message) + Data([10])
        case .claudeCode:
            args =
                Self.claude + [
                    "--tools", "", "--strict-mcp-config", "--disable-slash-commands", "--permission-mode",
                    "dontAsk", "--no-session-persistence", "--no-chrome", "--model", value.model,
                    "--effort", "low", "--print", "--output-format", "stream-json", "--verbose",
                    "--include-partial-messages", "--system-prompt", "Дай только ответ. Не используй инструменты.",
                ]
            payload = Data((system + "\n\n" + text + "\n").utf8)
        default: throw PlanProcess.invalid
        }
        return try await PlanProcess.run(client, args, timeout: timeout) { [self] cli in
            try cli.send(payload)
            cli.finishInput()
            var partial = ""
            while true {
                let object = try cli.next()
                let result: String?
                var delta: String?
                if value.provider == .antigravity {
                    let step = object["step_update"] as? Object ?? [:]
                    guard step["step_type"] as? String != "tool", step["tool_name"] == nil else {
                        throw PlanProcess.invalid
                    }
                    if step["step_type"] as? String == "agent_response" { delta = step["text_delta"] as? String }
                    if object["event"] as? String == "result" {
                        guard let item = object["result"] as? Object, item["status"] as? String == "SUCCESS"
                        else { throw PlanProcess.invalid }
                        result = item["response"] as? String ?? partial
                    } else {
                        result = nil
                    }
                } else {
                    switch object["type"] as? String {
                    case "rate_limit_event":
                        if let info = object["rate_limit_info"] as? Object {
                            try lock.withLock {
                                lastClaude.claude(info)
                                recent = (Date(), lastClaude)
                                try lastClaude.check()
                            }
                        }
                        result = nil
                    case "stream_event":
                        let event = object["event"] as? Object
                        if (event?["content_block"] as? Object)?["type"] as? String == "tool_use" {
                            throw PlanProcess.invalid
                        }
                        if let change = event?["delta"] as? Object, change["type"] as? String == "text_delta" {
                            delta = change["text"] as? String
                        }
                        result = nil
                    case "result":
                        guard object["is_error"] as? Bool == false, object["subtype"] as? String == "success"
                        else { throw PlanProcess.invalid }
                        result = object["result"] as? String ?? partial
                    default: result = nil
                    }
                }
                if let result {
                    guard !result.clean.isEmpty else { throw PlanProcess.invalid }
                    return result
                }
                if let delta, !delta.isEmpty {
                    partial += delta
                    update(partial)
                }
            }
        }
    }
}
