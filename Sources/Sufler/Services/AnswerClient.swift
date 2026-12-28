import Foundation

/// All three lanes use the same explicit destination. A missing key or
/// unavailable service must never cause a request to go to another provider.
enum AnswerDestination {
    case subscription
    case provider(ProviderAccess)
    case unavailable(Issue)
}

@MainActor
final class AnswerClient: ScreenAnswerClient {
    private let codex: CodexClient
    private let instructions: String
    private let conversation: Bool
    private let timeout: TimeInterval
    private let maxTokens: Int
    private var plan: PlanClient? {
        guard case .provider(let access) = destination else { return nil }
        return access.planClient
    }
    private var http: ProviderHTTP?
    private var active: (id: UUID, sink: ProviderHTTP.Stream.Continuation)?
    private(set) var destination: AnswerDestination = .subscription
    var onDisconnect: ((String) -> Void)? {
        didSet { codex.onDisconnect = onDisconnect }
    }

    init(
        instructions: String? = nil, timeoutSeconds: UInt64? = nil,
        maxTokens: Int = 1024, resultFormat: String = "Только текст подсказки для разговора."
    ) {
        conversation = instructions == nil
        let system = instructions ?? Prompt.instructions
        codex = CodexClient(
            instructions: system, timeoutSeconds: timeoutSeconds ?? 22,
            resultFormat: resultFormat)
        self.instructions = system + "\n" + resultFormat + " Никаких действий и инструментов."
        self.timeout = TimeInterval(timeoutSeconds ?? 45)
        self.maxTokens = maxTokens
    }

    func use(_ destination: AnswerDestination) {
        close()
        self.destination = destination
    }

    func usage(refresh: Bool = true) async throws -> PlanUsage {
        if case .subscription = destination { return try await codex.usage() }
        if let plan { return try await plan.usage(refresh: refresh) }
        return PlanUsage()
    }

    func connect() async throws -> [ModelChoice] {
        switch destination {
        case .subscription: return try await codex.connect()
        case .unavailable(let issue): throw issue
        case .provider(let access):
            if let plan { _ = try await plan.usage(refresh: false) }
            let id = access.profile.model
            return [ModelChoice(id: id, name: id, fastTier: nil)]
        }
    }

    func prepareTurn(model: String) {
        if case .subscription = destination { codex.prepareTurn(model: model) }
    }

    func preflight(model: String) async throws {
        switch destination {
        case .subscription: try await codex.preflight(model: model)
        case .unavailable(let issue): throw issue
        case .provider(let access):
            guard model == access.profile.model else { throw Issue("Выберите модель в разделе «Подключение».") }
            if let plan { try await plan.usage().check() }
        }
    }

    func respond(_ prompt: Prompt, model: String, fast: Bool, update: (String) -> Void) async throws -> String {
        switch destination {
        case .subscription:
            return try await codex.respond(prompt, model: model, fast: fast, update: update)
        case .unavailable(let issue):
            throw issue
        case .provider(let access):
            try Task.checkCancellation()
            guard model == access.profile.model else { throw Issue("Проверьте выбранную модель.") }
            guard active == nil else { throw Issue("Предыдущий ответ ещё не завершён.") }
            let system =
                conversation && access.profile.usesLocalPrompt
                ? prompt.localConversationInstructions : instructions + prompt.sourceReminder
            let pair: (stream: ProviderHTTP.Stream, continuation: ProviderHTTP.Stream.Continuation)
            if let plan {
                pair = plan.answer(system: system, text: prompt.text, timeout: timeout)
            } else {
                let connection = http ?? ProviderHTTP(timeout: timeout)
                http = connection
                let request = try access.answerRequest(
                    instructions: system, text: prompt.text, images: prompt.images,
                    maxTokens: maxTokens, timeout: timeout)
                pair = connection.answer(request)
            }
            let id = UUID()
            active = (id, pair.continuation)
            defer { if active?.id == id { active = nil } }
            var last = ""
            for try await part in pair.stream {
                try Task.checkCancellation()
                guard active?.id == id else { throw CancellationError() }
                last = part
                update(part)
            }
            try Task.checkCancellation()
            guard active?.id == id else { throw CancellationError() }
            return last
        }
    }

    func cancel(_ reason: Error = CancellationError()) {
        if case .subscription = destination { codex.cancel(reason) }
        active?.sink.finish(throwing: reason)
        active = nil
    }

    func close() {
        cancel()
        http = nil
        codex.close()
    }
}
