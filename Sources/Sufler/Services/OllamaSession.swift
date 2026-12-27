import Foundation

/// Only start a loopback service if the user's Ollama isn't already running.
/// Never take ownership of another process or change a launch agent.
@MainActor
final class OllamaSession {
    static let shared = OllamaSession()

    private final class Direct: NSObject, URLSessionTaskDelegate {
        func urlSession(
            _ session: URLSession, task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
            completionHandler: @escaping (URLRequest?) -> Void
        ) { completionHandler(nil) }
    }
    private var child: Process?
    private let address: URL
    private let session: URLSession
    private let home: URL

    init(port: UInt16 = 11434, home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        address = URL(string: "http://127.0.0.1:\(port)")!
        self.home = home
        let config = URLSessionConfiguration.ephemeral
        config.urlCredentialStorage = nil
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.connectionProxyDictionary = [:]
        session = URLSession(configuration: config, delegate: Direct(), delegateQueue: nil)
    }

    var ownsServer: Bool { child?.isRunning == true }

    private func request(_ route: String) async throws -> (Int, [String: Any]) {
        var request = URLRequest(url: address.appending(path: "api/" + route))
        request.timeoutInterval = route == "version" ? 1 : 15
        request.httpMethod = route == "version" ? "GET" : "POST"
        let (bytes, response) = try await session.bytes(for: request)
        defer { bytes.task.cancel() }
        var data = Data()
        for try await byte in bytes {
            guard data.count < 65536 else { throw PlanProcess.invalid }
            data.append(byte)
        }
        guard let status = (response as? HTTPURLResponse)?.statusCode,
            let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else {
            throw Issue("Не удалось проверить локальный сервис Ollama.")
        }
        return (status, object)
    }

    func running() async -> Bool {
        guard let (code, info) = try? await request("version") else { return false }
        return code == 200 && info["version"] is String
    }

    func ensureRunning(binary: URL? = nil) async throws {
        if await running() { return }
        try Task.checkCancellation()
        guard let executable = binary ?? SubscriptionClient.ollama.existing() else {
            throw Issue("Откройте «Подключение» для запуска Ollama Cloud.")
        }
        guard !ownsServer else { throw Issue("Локальная служба Ollama пока недоступна.") }
        let proc = Process()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("Sufler-\(UUID().uuidString).noindex")
        try FileManager.default.createDirectory(
            at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        proc.executableURL = CodexClient.launcher
        proc.arguments = try CodexClient.restrictedArguments(executable, home: home) + ["serve"]
        proc.environment = [
            "HOME": home.path, "PATH": "/usr/bin:/bin", "LANG": "en_US.UTF-8", "TMPDIR": dir.path,
            "OLLAMA_HOST": address.absoluteString, "OLLAMA_NOHISTORY": "1",
        ]
        proc.currentDirectoryURL = dir
        proc.standardInput = FileHandle.nullDevice
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        proc.terminationHandler = { _ in try? FileManager.default.removeItem(at: dir) }
        do { try proc.run() } catch {
            try? FileManager.default.removeItem(at: dir)
            throw Issue("Не удалось запустить Ollama.")
        }
        child = proc
        do {
            for _ in 0..<55 {
                try Task.checkCancellation()
                if !proc.isRunning { break }
                if await running() { return }
                try await Task.sleep(nanoseconds: 200_000_000)
            }
            throw Issue("Ollama не запустилась. Проверьте, свободен ли локальный порт \(address.port ?? 11434).")
        } catch {
            stop()
            throw error
        }
    }

    func signIn(open: (URL) -> Bool, timeout: TimeInterval = 180) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        var opened = false
        while Date() < deadline {
            try Task.checkCancellation()
            let (code, info) = try await request("me")
            try Task.checkCancellation()
            if code == 200, let name = info["name"] as? String, !name.isEmpty { return }
            guard code == 401, let raw = info["signin_url"] as? String, let url = URL(string: raw),
                BrowserSignIn.trusted(url, for: .ollama)
            else {
                throw Issue("Не удалось подтвердить вход в Ollama Cloud. Проверьте доступ к облаку.")
            }
            if !opened {
                guard open(url) else { throw Issue("Не удалось открыть браузер для входа в Ollama.") }
                opened = true
            }
            try await Task.sleep(nanoseconds: 2_000_000_000)
        }
        throw BrowserSignIn.expired
    }

    func stop() {
        if let child, child.isRunning { child.terminate() }
        child = nil
    }
}
