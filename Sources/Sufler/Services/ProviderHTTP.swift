import Foundation

private final class BlockRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

/// A short-lived setup client or a reusable connection for one meeting lane.
/// Do not propagate API response bodies, request URLs, or headers into history.
final class ProviderHTTP: Sendable {
    private let session: URLSession

    init(timeout: TimeInterval = 45, configuration: URLSessionConfiguration = .ephemeral) {
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForResource = timeout
        configuration.waitsForConnectivity = false
        session = URLSession(configuration: configuration, delegate: BlockRedirects(), delegateQueue: nil)
    }

    deinit { session.invalidateAndCancel() }

    static func serviceError(_ type: String?) -> Issue {
        switch type {
        case "authentication_error", "permission_error":
            Issue("Сервис отклонил API-ключ или доступ к выбранной модели.")
        case "rate_limit_error":
            Issue("Достигнут лимит запросов. Проверьте баланс и ограничения сервиса.")
        case "overloaded_error":
            Issue("Сервис перегружен. Повторите попытку позже.")
        default:
            Issue("Сервис вернул ошибку. Проверьте модель, параметры и баланс.")
        }
    }

    static func validate(_ response: URLResponse) throws {
        guard let status = (response as? HTTPURLResponse)?.statusCode else { throw ProviderStream.invalid }
        switch status {
        case 200...299: return
        case 300...399: throw Issue("Сервис перенаправляет запрос. Укажите конечный адрес API.")
        case 401, 403: throw serviceError("authentication_error")
        case 402, 429: throw serviceError("rate_limit_error")
        case 404, 405: throw Issue("Модель или метод API не найдены. Проверьте адрес и название модели.")
        case 400, 413, 422:
            throw Issue("Сервис отклонил запрос. Проверьте модель, размер контекста и поддержку изображений.")
        case 500...599: throw serviceError("overloaded_error")
        default: throw serviceError(nil)
        }
    }

    private static func safe(_ error: Error) -> Error {
        if let known = error as? Issue { return known }
        if Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled {
            return CancellationError()
        }
        if (error as? URLError)?.code == .timedOut {
            return Issue("Истекло время ожидания. Проверьте, запущена ли модель.")
        }
        return Issue("Не удалось связаться с сервисом. Проверьте адрес, сеть и запуск локального сервера.")
    }

    func publicOpenRouterModels() async throws -> [String] {
        let base = try ProviderProfile(.openRouter).endpoint()
        return try await catalog(URLRequest(url: base.appending(path: "models"), timeoutInterval: 12), for: .openRouter)
    }

    func models(_ access: ProviderAccess) async throws -> [String] {
        try await catalog(access.modelsRequest(), for: access.profile.provider)
    }

    private func catalog(_ request: URLRequest, for provider: Provider) async throws -> [String] {
        do {
            let (bytes, response) = try await session.bytes(for: request)
            defer { bytes.task.cancel() }
            try Self.validate(response)
            var data = Data()
            for try await byte in bytes {
                guard data.count < 12_000_000 else { throw ProviderStream.invalid }
                data.append(byte)
            }
            return try Self.modelIDs(data, provider: provider)
        } catch { throw Self.safe(error) }
    }

    static func modelIDs(_ data: Data, provider: Provider) throws -> [String] {
        typealias Object = [String: Any]
        let catalog = try? JSONSerialization.jsonObject(with: data) as? Object
        let key = provider == .gemini ? "models" : "data"
        let rows = catalog?[key] as? [Object] ?? []
        let ids = rows.compactMap { row -> String? in
            var id: String
            if provider == .gemini {
                guard let name = row["name"] as? String, name.hasPrefix("models/"),
                    (row["supportedGenerationMethods"] as? [String])?.contains("generateContent") == true
                else { return nil }
                id = String(name.dropFirst("models/".count))
            } else {
                guard let name = row["id"] as? String else { return nil }
                id = name
            }
            if provider == .ollamaCloud && !Provider.cloudModel(id) { return nil }
            if provider == .ollama && Provider.cloudModel(id) { return nil }
            if provider == .openRouter {
                let capabilities = row["architecture"] as? Object
                if let outputs = capabilities?["output_modalities"] as? [String], !outputs.contains("text") {
                    return nil
                }
                if id.hasSuffix(":batch") { return nil }
            }
            guard !id.clean.isEmpty, id.utf8.count <= 256, !id.contains(where: \.isNewline) else { return nil }
            return id
        }
        guard !ids.isEmpty else { throw Issue("Нет доступных моделей. Загрузите модель или введите её имя вручную.") }
        return Set(ids).sorted()
    }

    typealias Stream = AsyncThrowingStream<String, Error>

    func answer(_ request: URLRequest) -> (stream: Stream, continuation: Stream.Continuation) {
        let pair = Stream.makeStream(bufferingPolicy: .bufferingNewest(1))
        let sink = pair.continuation
        let work = Task.detached(priority: .userInitiated) { [self] in
            do {
                try Task.checkCancellation()
                let (bytes, response) = try await session.bytes(for: request)
                defer { bytes.task.cancel() }
                try Self.validate(response)
                var decoder = ProviderStream()
                var sent = 0
                for try await line in bytes.lines {
                    try Task.checkCancellation()
                    try decoder.receive(line)
                    if decoder.text.utf8.count > sent {
                        sent = decoder.text.utf8.count
                        sink.yield(decoder.text)
                    }
                    if decoder.finished { break }
                }
                try Task.checkCancellation()
                let text = try decoder.result()
                if sent != text.utf8.count { sink.yield(text) }
                sink.finish()
            } catch { sink.finish(throwing: Self.safe(error)) }
        }
        sink.onTermination = { _ in work.cancel() }
        return pair
    }

    /// The setup probe never includes user prompts, screen contents or notes.
    func probe(_ access: ProviderAccess) async throws -> String {
        let request = try access.answerRequest(
            instructions: "Дай короткий ответ по-русски.",
            text: "Сколько будет два плюс два? Ответь одной цифрой.", images: [], maxTokens: 256, timeout: 40)
        var final = ""
        for try await part in answer(request).stream { final = part }
        try Task.checkCancellation()
        guard !final.clean.isEmpty else { throw ProviderStream.invalid }
        return final.clean
    }
}
