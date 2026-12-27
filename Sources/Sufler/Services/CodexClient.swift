import Foundation

/// A private stdio connection. Never reads auth.json, proxies OAuth tokens or opens a TCP port.
@MainActor
final class CodexClient {
    typealias Object = [String: Any]
    private let instructions: String
    private let binaryOverride: URL?
    private var profile: URL?
    private var pendingLogin: String?
    private var completedLogin: Bool?
    private static let privateHome = SubscriptionClient.folder.appendingPathComponent("ChatGPT", isDirectory:true)
    private static let profileMarker = privateHome.appendingPathComponent(".sufler-profile")

    private let timeout: UInt64
    private let resultFormat: String

    init(instructions: String = Prompt.instructions, timeoutSeconds: UInt64 = 22,
         resultFormat: String = "Только текст подсказки для разговора.",
        binary: URL? = nil, profile: URL? = nil) {
        self.binaryOverride = binary
        self.profile = profile
        self.instructions = instructions
        self.resultFormat = resultFormat
        timeout = timeoutSeconds * 1_000_000_000
    }

    private var server: Process?
    private var writer: FileHandle?
    private var serial = 0
    private var waiting: [Int: (Result<Object, Error>) -> Void] = [:]
    private var activeThread: String?
    private var activeTurn: String?
    private var stream: AsyncThrowingStream<String, Error>.Continuation?
    private var answer = ""
    private var models = [ModelChoice]()
    private var connecting: Task<[ModelChoice], Error>?
    private var deadline: Task<Void, Never>?
    var onDisconnect: ((String) -> Void)?

    static func locate() -> URL? { SubscriptionClient.codex.existing() }

    // Codex can enumerate mounted volumes even with tools disabled. Apply the
    // restriction to the subprocess only, before it executes any startup code.
    nonisolated static let launcher = URL(fileURLWithPath: "/usr/bin/sandbox-exec")
    nonisolated static func restrictedArguments(_ binary: URL, home: URL) throws -> [String] {
        // Foundation can shorten /private/var to /var. Seatbelt uses the physical path.
        guard let physical = realpath(home.path, nil) else {
            throw Issue("Не удалось определить путь к домашней папке.")
        }
        defer { free(physical) }
        let policy = """
            (version 1)
            (allow default)
            (deny file-read* file-write*
                (subpath "/Volumes")
                (subpath "/System/Volumes/Data/Volumes")
                (subpath (string-append (param "USER_HOME") "/Desktop"))
                (subpath (string-append (param "USER_HOME") "/Documents"))
                (subpath (string-append (param "USER_HOME") "/Downloads")))
            """
        return ["-D", "USER_HOME=" + String(cString: physical), "-p", policy, binary.path]
    }

    private func start() throws {
        guard let binary = binaryOverride ?? Self.locate() else {
            throw Issue("Чтобы начать, войдите через ChatGPT или выберите другой сервис.")
        }
        let proc = Process()
        let input = Pipe()
        let output = Pipe()
        let fm = FileManager.default
        let restricted = try Self.restrictedArguments(binary, home: fm.homeDirectoryForCurrentUser)
        let dir = fm.temporaryDirectory.appendingPathComponent("Sufler-" + UUID().uuidString)
        try fm.createDirectory(at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        proc.executableURL = Self.launcher
        proc.currentDirectoryURL = dir
        var args = ["app-server", "--stdio"]
        for flag in ["apps", "hooks", "plugins", "shell_tool", "unified_exec", "memories", "multi_agent", "js_repl"] {
            args += ["--disable", flag]
        }
        let config = [
            "model_provider=\"openai\"", "web_search=\"disabled\"", "project_doc_max_bytes=0",
            "features.fast_mode=true", "history.persistence=\"none\"", "service_tier=\"default\"",
            "sandbox_mode=\"read-only\"", "approval_policy=\"never\"",
        ]
        for item in config { args += ["-c", item] }
        // Only names from [mcp_servers.NAME] headers, never values or credentials.
        if profile == nil && fm.fileExists(atPath:Self.profileMarker.path) { profile = Self.privateHome }
        let url = (profile ?? fm.homeDirectoryForCurrentUser.appendingPathComponent(".codex")).appendingPathComponent("config.toml")
        if let source = try? String(contentsOf: url, encoding: .utf8) {
            for line in source.components(separatedBy: .newlines) where line.clean.hasPrefix("[mcp_servers.") {
                let name = line.clean.dropFirst(13).prefix { $0 != "]" && $0 != "." }
                    .trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
                if !name.isEmpty && name.allSatisfy({ $0.isLetter || $0.isNumber || "-_".contains($0) }) {
                    args += ["-c", "mcp_servers.\(name).enabled=false"]
                }
            }
        }
        proc.arguments = restricted + args
        let allowed: Set<String> = [
            "HOME", "USER", "PATH", "TMPDIR", "LANG", "LC_ALL", "LOGNAME", "HTTPS_PROXY", "HTTP_PROXY", "NO_PROXY",
            "SSL_CERT_FILE",
        ]
        var environment = ProcessInfo.processInfo.environment.filter { allowed.contains($0.key) }
        environment["PATH"] =
            "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin:" + (environment["PATH"] ?? "")
        if let profile {
            environment["CODEX_HOME"] = profile.path
            args += ["-c", profile == Self.privateHome ? #"cli_auth_credentials_store="keyring""# : #"cli_auth_credentials_store="file""#]
            proc.arguments = restricted + args
        }
        proc.environment = environment
        proc.standardInput = input
        proc.standardOutput = output
        proc.standardError = FileHandle.nullDevice
        proc.terminationHandler = { _ in try? FileManager.default.removeItem(at: dir) }
        do { try proc.run() } catch {
            try? fm.removeItem(at: dir)
            throw Issue("Не удалось запустить Codex. Проверьте установку CLI.")
        }
        server = proc
        writer = input.fileHandleForWriting
        let handle = output.fileHandleForReading
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var buffer = Data()
            while true {
                let data = handle.availableData
                if data.isEmpty { break }
                buffer.append(data)
                while let mark = buffer.firstIndex(of: 10) {
                    let line = Data(buffer[..<mark])
                    buffer.removeSubrange(...mark)
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.server === proc,
                            let json = try? JSONSerialization.jsonObject(with: line) as? Object
                        else { return }
                        self.receive(json)
                    }
                }
                if buffer.count > 16_000_000 { break }
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.server === proc else { return }
                self.close()
                self.onDisconnect?("Соединение с Codex прервано. Проверьте версию CLI и вход через ChatGPT.")
            }
        }
    }

    private func send(_ msg: Object) throws {
        guard let writer, server?.isRunning == true else { throw Issue("Codex недоступен.") }
        var data = try JSONSerialization.data(withJSONObject: msg)
        data.append(10)
        try writer.write(contentsOf: data)
    }

    private func call(_ method: String, _ params: Object) async throws -> Object {
        serial += 1
        let id = serial
        return try await withCheckedThrowingContinuation { continuation in
            let timer = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 12_000_000_000)
                if !Task.isCancelled {
                    self?.waiting.removeValue(forKey: id)?(
                        .failure(Issue("Codex не ответил вовремя. Проверьте интернет.")))
                }
            }
            waiting[id] = { result in
                timer.cancel()
                // Arm the callback before resuming the login task. A browser
                // with an existing session may complete on the next RPC line.
                if method == "account/login/start", case .success(let value) = result {
                    self.pendingLogin = value["loginId"] as? String
                    self.completedLogin = nil
                }
                continuation.resume(with: result)
            }
            do { try send(["id": id, "method": method, "params": params]) } catch {
                waiting.removeValue(forKey: id)?(.failure(error))
            }
        }
    }

    private func fire(_ method: String, _ params: Object) {
        serial += 1
        try? send(["id": serial, "method": method, "params": params])
    }

    private static func diagnostic(_ text: String) -> Issue {
        let line = text.lowercased()
        if line.contains("limit") || line.contains("quota") || line.contains("credit") || line.contains("429") {
            return Issue("Лимит ChatGPT исчерпан. Проверьте квоту в Codex.")
        }
        if line.contains("auth") || line.contains("401") || line.contains("login") {
            return Issue("Выберите «Войти через ChatGPT» в разделе «Подключение».")
        }
        if line.contains("model") || line.contains("tier") {
            return Issue("Модель или режим недоступны. Выключите Fast или смените модель.")
        }
        return Issue("Codex не смог дать ответ. Проверьте сеть и вход в ChatGPT.")
    }

    private func receive(_ msg: Object) {
        if let id = msg["id"] as? Int, let complete = waiting.removeValue(forKey: id) {
            if let error = msg["error"] as? Object {
                complete(.failure(Self.diagnostic(error["message"] as? String ?? "")))
            } else {
                complete(.success(msg["result"] as? Object ?? [:]))
            }
            return
        }
        guard let method = msg["method"] as? String else { return }
        if let id = msg["id"] {
            try? send(["id": id, "error": ["code": -32601, "message": "Interactive tools unavailable"] as Object])
            return
        }
        if method == "account/login/completed", let params = msg["params"] as? Object,
            let id = pendingLogin, completedLogin == nil, params["loginId"] as? String == id {
            completedLogin = params["success"] as? Bool ?? false
            return
        }
        guard let p = msg["params"] as? Object, let thread = activeThread,
            p["threadId"] as? String == thread, let stream
        else { return }
        switch method {
        case "item/agentMessage/delta":
            if let delta = p["delta"] as? String {
                answer += delta
                stream.yield(answer)
            }
        case "item/started":
            if let item = p["item"] as? Object, let type = item["type"] as? String,
                [
                    "commandExecution", "fileChange", "mcpToolCall", "webSearch", "dynamicToolCall",
                    "collabAgentToolCall",
                ].contains(type)
            {
                cancel(Issue("Остановлен неожиданный вызов инструмента."))
            }
        case "item/completed":
            if let item = p["item"] as? Object, item["type"] as? String == "agentMessage",
                let text = item["text"] as? String
            {
                answer = text
                stream.yield(text)
            }
        case "turn/completed":
            guard let turn = p["turn"] as? Object else { return }
            if turn["status"] as? String == "completed", !answer.clean.isEmpty {
                stream.finish()
            } else {
                let err = turn["error"] as? Object
                stream.finish(throwing: Self.diagnostic(err?["message"] as? String ?? ""))
            }
            finish()
        default: break
        }
    }

    private func initializeServer() async throws {
        if server?.isRunning == true { return }
        try start()
        _ = try await call("initialize", ["clientInfo": ["name": "sufler", "title": "Sufler", "version": SuflerVersion.current]])
        try send(["method": "initialized", "params": Object()])
    }

    /// The official server handles the browser callback and credentials.
    /// No OAuth listener, secrets, or auth URL logs in Sufler.
    func browserLogin(open: (URL) -> Bool, timeout: TimeInterval = 180) async throws {
        try await initializeServer()
        let current = try await call("account/read", ["refreshToken": false])
        if let account = current["account"] as? Object {
            if account["type"] as? String == "chatgpt" {
                _ = try await connect()
                return
            }
            // Never replace a separate Codex API account.
            guard profile == nil else { throw Issue("Профиль Codex занят другим способом входа.") }
            close()
            profile = Self.privateHome
            try FileManager.default.createDirectory(at:Self.privateHome,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
            try await initializeServer()
        }
        try Task.checkCancellation()
        let result = try await call("account/login/start", ["type":"chatgpt"])
        guard let id = result["loginId"] as? String, !id.isEmpty else { throw Issue("Не удалось начать вход в ChatGPT.") }
        defer {
            if completedLogin == nil { fire("account/login/cancel",["loginId":id]) }
            pendingLogin = nil
            completedLogin = nil
        }
        try Task.checkCancellation()
        guard let raw = result["authUrl"] as? String, let url = URL(string:raw),
              BrowserSignIn.trusted(url, for:.codex), open(url)
        else { throw Issue("Не удалось открыть страницу ChatGPT. Проверьте браузер по умолчанию.") }
        let deadline = Date().addingTimeInterval(timeout)
        while completedLogin == nil {
            if server?.isRunning != true { throw Issue("Соединение с Codex прервано.") }
            if Date() > deadline { throw BrowserSignIn.expired }
            try await Task.sleep(nanoseconds:150_000_000)
        }
        try Task.checkCancellation()
        guard completedLogin == true else { throw Issue("Вход в ChatGPT отменён или не подтверждён.") }
        _ = try await connect()
        try Task.checkCancellation()
        if profile == Self.privateHome { try Data().write(to:Self.profileMarker,options:.atomic) }
    }

    func usage() async throws -> PlanUsage {
        _ = try await connect()
        try await verifyAccount()
        return PlanUsage.codex(try await call("account/rateLimits/read", [:]))
    }

    private func verifyAccount() async throws {
        let result = try await call("account/read", ["refreshToken": false])
        guard let account = result["account"] as? Object, account["type"] as? String == "chatgpt" else {
            throw Issue("Нажмите «Войти через ChatGPT» в разделе «Подключение».")
        }
    }

    func connect() async throws -> [ModelChoice] {
        if let connecting { return try await connecting.value }
        if server?.isRunning == true, !models.isEmpty { return models }
        let task = Task { () throws -> [ModelChoice] in
            try Task.checkCancellation()
            try await initializeServer()
            try await verifyAccount()
            let result = try await call("model/list", [:])
            let list = (result["data"] as? [Object] ?? []).compactMap { m -> ModelChoice? in
                guard let id = m["model"] as? String, m["hidden"] as? Bool != true else { return nil }
                let levels = m["supportedReasoningEfforts"] as? [Object] ?? []
                guard levels.isEmpty || levels.contains(where: { $0["reasoningEffort"] as? String == "low" }) else {
                    return nil
                }
                let tiers = (m["serviceTiers"] as? [Object] ?? []).compactMap { $0["id"] as? String }
                let fastTier = tiers.first { ["fast", "priority"].contains($0) }
                return ModelChoice(id: id, name: m["displayName"] as? String ?? id, fastTier: fastTier)
            }
            guard !list.isEmpty else { throw Issue("Для этой учётной записи нет подходящих моделей Codex.") }
            models = list
            return list
        }
        connecting = task
        defer { connecting = nil }
        do { return try await task.value } catch {
            close()
            throw error
        }
    }

    // Keep at most one empty, ephemeral thread ahead. This sends no user input
    // and does not request generation. Each actual answer starts with fresh context.
    private var prepared: (model: String, id: String, date: Date)?
    private var preparing: Task<Void, Never>?

    func prepareTurn(model: String) {
        guard server?.isRunning == true, models.contains(where: { $0.id == model }), activeThread == nil,
            preparing == nil
        else { return }
        if let prepared, prepared.model == model, Date().timeIntervalSince(prepared.date) < 180 { return }
        discardPrepared()
        preparing = Task { [weak self] in
            guard let self else { return }
            defer { if !Task.isCancelled { self.preparing = nil } }
            do {
                try Task.checkCancellation()
                let id = try await self.createThread(model: model)
                self.prepared = (model, id, Date())
            } catch { /* A regular request can reconnect and retry. */  }
        }
    }

    func preflight(model: String) async throws {
        await preparing?.value
        prepareTurn(model: model)
        await preparing?.value
        guard prepared?.model == model else {
            throw Issue("Не удалось подготовить Codex. Проверьте подключение и повторите проверку.")
        }
    }

    private func discardPrepared() {
        preparing?.cancel()
        preparing = nil
        if let prepared { fire("thread/unsubscribe", ["threadId": prepared.id]) }
        prepared = nil
    }

    private func createThread(model: String) async throws -> String {
        let result = try await call(
            "thread/start",
            [
                "modelProvider": "openai", "model": model, "ephemeral": true, "approvalPolicy": "never",
                "sandbox": "read-only",
                "baseInstructions": instructions,
                "developerInstructions":
                    resultFormat + " Инструменты и выполнение действий запрещены.",
                "config": ["web_search": "disabled", "project_doc_max_bytes": 0] as Object,
            ])
        guard let thread = result["thread"] as? Object, let id = thread["id"] as? String else {
            throw Issue("Не удалось создать временный сеанс.")
        }
        if Task.isCancelled {
            fire("thread/unsubscribe", ["threadId": id])
            throw CancellationError()
        }
        guard result["modelProvider"] as? String == "openai", result["model"] as? String == model else {
            fire("thread/unsubscribe", ["threadId": id])
            throw Issue("Codex сменил модель или провайдера. Проверьте настройки.")
        }
        return id
    }

    func respond(_ prompt: Prompt, model: String, fast: Bool, update: (String) -> Void) async throws -> String {
        let choices = try await connect()
        try Task.checkCancellation()
        guard let selected = choices.first(where: { $0.id == model }) else {
            throw Issue("Выберите доступную модель в разделе «Подключение».")
        }
        guard !fast || selected.fastTier != nil else { throw Issue("Отключите Fast для этой модели.") }
        try await verifyAccount()
        try Task.checkCancellation()
        guard activeThread == nil else { throw Issue("Предыдущий ответ ещё не завершён.") }
        await preparing?.value
        try Task.checkCancellation()
        let id: String
        if let ready = prepared, ready.model == model, Date().timeIntervalSince(ready.date) < 240 {
            id = ready.id
            prepared = nil
        } else {
            discardPrepared()
            id = try await createThread(model: model)
        }
        activeThread = id
        answer = ""
        let parts = AsyncThrowingStream<String, Error>.makeStream()
        stream = parts.continuation
        deadline = Task { [weak self, timeout] in
            try? await Task.sleep(nanoseconds: timeout)
            if !Task.isCancelled, self?.activeThread == id { self?.cancel(Issue("Время ожидания ответа истекло.")) }
        }
        do {
            var input: [Object] = [["type": "text", "text": prompt.text]]
            for image in prompt.images {
                input.append(["type": "image", "url": "data:image/jpeg;base64," + image.base64EncodedString()])
            }
            try Task.checkCancellation()
            let response = try await call(
                "turn/start",
                [
                    "threadId": id, "input": input, "effort": "low",
                    "serviceTier": fast ? (selected.fastTier ?? "default") : "default",
                ])
            if let turn = response["turn"] as? Object, let turnID = turn["id"] as? String {
                if activeThread == id { activeTurn = turnID }
                else if Task.isCancelled {
                    // A pause can arrive between turn/start and its acknowledgement.
                    fire("turn/interrupt", ["threadId": id, "turnId": turnID])
                }
            }
            var last = ""
            for try await part in parts.stream {
                try Task.checkCancellation()
                last = part
                update(part)
            }
            return last
        } catch {
            if activeThread == id { cancel(error) }
            throw error
        }
    }

    private func finish() {
        deadline?.cancel()
        deadline = nil
        if let id = activeThread { fire("thread/unsubscribe", ["threadId": id]) }
        activeThread = nil
        activeTurn = nil
        stream = nil
        answer = ""
    }

    func cancel(_ reason: Error = CancellationError()) {
        discardPrepared()
        if let t = activeThread, let a = activeTurn { fire("turn/interrupt", ["threadId": t, "turnId": a]) }
        stream?.finish(throwing: reason)
        finish()
    }

    func close() {
        cancel()
        connecting?.cancel()
        let outstanding = waiting
        waiting.removeAll()
        for callback in outstanding.values { callback(.failure(Issue("Подключение закрыто."))) }
        try? writer?.close()
        writer = nil
        let process = server
        server = nil
        models = []
        if process?.isRunning == true { process?.terminate() }
    }
}
