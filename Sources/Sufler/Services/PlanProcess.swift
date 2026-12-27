import Foundation

/// A one-shot, private CLI transport. Protocol bytes never appear in argv,
/// a log or an error shown to the user. No shell is involved.
final class PlanProcess {
    typealias Object = [String: Any]
    static let invalid = Issue("Клиент не вернул готовый ответ. Проверьте версию, модель и лимиты.")
    private static let maxBytes = 8 * 1024 * 1024
    private let task = Process()
    private let input = Pipe()
    private let output = Pipe()
    private let deadline: TimeInterval
    private let cancelled: () -> Bool
    private var buffer = Data()
    private var received = 0
    private var closed = false
    let folder: URL

    struct Installation {
        let home: URL
        let binary: URL

        static func find(_ provider: Provider) throws -> Self {
            let fm = FileManager.default
            let home = fm.homeDirectoryForCurrentUser
            guard let tool = SubscriptionClient(provider), let binary = tool.existing() else {
                throw Issue("Откройте «Подключение» для входа в \(provider.name).")
            }
            return Self(home: home, binary: binary)
        }
    }

    /// The worker is the sole owner of Process and both pipes. The only
    /// cross-thread operation is setting this flag, including before launch.
    private final class Stop: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        var requested: Bool { lock.withLock { value } }
        func request() { lock.withLock { value = true } }
    }

    static func run<T>(
        _ installation: Installation, _ args: [String], timeout: TimeInterval = 15,
        _ body: @escaping (PlanProcess) throws -> T
    ) async throws -> T {
        let stop = Stop()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    do {
                        if stop.requested { throw CancellationError() }
                        let cli = try PlanProcess(installation, args, timeout) { stop.requested }
                        defer { cli.shutdown() }
                        let result = try body(cli)
                        try cli.check()
                        continuation.resume(returning: result)
                    } catch {
                        continuation.resume(
                            throwing: stop.requested ? CancellationError() : (error as? Issue ?? invalid))
                    }
                }
            }
        } onCancel: {
            stop.request()
        }
    }

    private init(
        _ installation: Installation, _ args: [String], _ timeout: TimeInterval, _ cancelled: @escaping () -> Bool
    ) throws {
        self.cancelled = cancelled
        deadline = ProcessInfo.processInfo.systemUptime + timeout
        let fm = FileManager.default
        folder = fm.temporaryDirectory.appendingPathComponent("Sufler-\(UUID().uuidString).noindex", isDirectory: true)
        let home = installation.home.path
        let policy = try CodexClient.restrictedArguments(installation.binary, home: installation.home)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        task.executableURL = CodexClient.launcher
        task.arguments = policy + args
        task.currentDirectoryURL = folder
        task.environment = [
            "HOME": home, "USER": NSUserName(), "LANG": "en_US.UTF-8", "NO_COLOR": "1", "TERM": "dumb",
            "PATH": "/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin:\(home)/.local/bin",
            "TMPDIR": folder.path, "DISABLE_AUTOUPDATER": "1",
            "COPILOT_DISABLE_LOGIN_SHELL_ENV": "1",
            "COPILOT_PROVIDERS_CONFIG": folder.appendingPathComponent("providers.json").path,
            "CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC": "1",
        ]
        task.standardInput = input
        task.standardOutput = output
        task.standardError = FileHandle.nullDevice
        do {
            try task.run()
            let writer = input.fileHandleForWriting.fileDescriptor
            guard fcntl(writer, F_SETNOSIGPIPE, 1) != -1,
                fcntl(writer, F_SETFL, O_NONBLOCK) != -1
            else { throw Self.invalid }
        } catch {
            shutdown()
            throw Issue("Не удалось запустить официальный клиент. Проверьте установку.")
        }
    }

    private func check() throws {
        if cancelled() { throw CancellationError() }
        if ProcessInfo.processInfo.systemUptime >= deadline {
            throw Issue("Клиент не ответил вовремя. Проверьте вход и сеть.")
        }
    }

    private func shutdown() {
        finishInput()
        try? output.fileHandleForReading.close()
        if task.isRunning {
            task.terminate()
            for _ in 0..<20 where task.isRunning { usleep(10_000) }
            if task.isRunning { kill(task.processIdentifier, SIGKILL) }
        }
        try? FileManager.default.removeItem(at: folder)
    }

    func finishInput() {
        if !closed { try? input.fileHandleForWriting.close() }
        closed = true
    }

    private func wait(_ fd: Int32, _ events: Int32) throws {
        var item = pollfd(fd: fd, events: Int16(events), revents: 0)
        while true {
            try check()
            let status = poll(&item, 1, 80)
            if status > 0 { return }
            if status < 0 && errno != EINTR { throw Self.invalid }
        }
    }

    func send(_ bytes: Data) throws {
        guard !closed, bytes.count <= Self.maxBytes else { throw Self.invalid }
        let fd = input.fileHandleForWriting.fileDescriptor
        try bytes.withUnsafeBytes { block in
            var offset = 0
            while offset < block.count {
                try wait(fd, POLLOUT)
                let n = Darwin.write(fd, block.baseAddress!.advanced(by: offset), min(4096, block.count - offset))
                if n < 0 && (errno == EAGAIN || errno == EINTR) { continue }
                guard n > 0 else { throw Self.invalid }
                offset += n
            }
        }
    }

    private func receive() throws -> Bool {
        let fd = output.fileHandleForReading.fileDescriptor
        try wait(fd, POLLIN)
        var chunk = [UInt8](repeating: 0, count: 16384)
        let n = Darwin.read(fd, &chunk, chunk.count)
        if n < 0 && errno == EINTR { return true }
        received += n
        guard n >= 0, received <= Self.maxBytes else { throw Self.invalid }
        buffer.append(contentsOf: chunk.prefix(n))
        return n > 0
    }

    func exitStatus() throws -> Int32 {
        finishInput()
        while try receive() { buffer.removeAll(keepingCapacity: true) }
        while task.isRunning {
            try check()
            usleep(10_000)
        }
        return task.terminationStatus
    }

    func waitForLogin() throws {
        guard try exitStatus() == 0 else { throw Self.invalid }
    }

    func complete() throws -> Data {
        finishInput()
        while try receive() {}
        while task.isRunning {
            try check()
            usleep(10_000)
        }
        guard task.terminationStatus == 0 else { throw Self.invalid }
        return buffer
    }

    func next(framed: Bool = false) throws -> Object {
        let divider = Data((framed ? "\r\n\r\n" : "\n").utf8)
        while true {
            while buffer.range(of: divider) == nil {
                if try !receive() { throw Self.invalid }
            }
            guard let boundary = buffer.range(of: divider) else { throw Self.invalid }
            var data = Data(buffer[..<boundary.lowerBound])
            buffer.removeSubrange(..<boundary.upperBound)
            if framed {
                let header = String(decoding: data, as: UTF8.self).lowercased()
                guard
                    let line = header.components(separatedBy: "\r\n").first(where: { $0.hasPrefix("content-length:") }),
                    let length = Int(String(line.dropFirst(15)).clean), (1...Self.maxBytes).contains(length)
                else { throw Self.invalid }
                while buffer.count < length { if try !receive() { throw Self.invalid } }
                data = Data(buffer.prefix(length))
                buffer.removeFirst(length)
            }
            if data.isEmpty && !framed { continue }
            guard let object = try JSONSerialization.jsonObject(with: data) as? Object else { throw Self.invalid }
            return object
        }
    }
}
