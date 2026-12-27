import CryptoKit
import Foundation

/// Official arm64 releases. A new pin needs both a reviewed archive hash and
/// a successful check of the publisher's Apple Developer ID on a real Mac.
enum SubscriptionClient: String, CaseIterable {
    case codex, agy, copilot, claude, ollama

    init?(_ provider: Provider?) {
        switch provider {
        case nil: self = .codex
        case .antigravity: self = .agy
        case .copilot: self = .copilot
        case .claudeCode: self = .claude
        case .ollamaCloud: self = .ollama
        default: return nil
        }
    }

    struct Release {
        let version: String
        let url: URL
        let member: String
        let bytes: Int64
        let digest: String
        let team: String
        let identifier: String
    }

    var name: String {
        switch self {
        case .codex: "Codex"
        case .agy: "Google Antigravity"
        case .copilot: "GitHub Copilot"
        case .claude: "Claude Code"
        case .ollama: "Ollama"
        }
    }

    var release: Release {
        switch self {
        case .codex:
            Release(
                version: "0.180.0",
                url: URL(
                    string:
                        "https://github.com/openai/codex/releases/download/rust-v0.180.0/codex-aarch64-apple-darwin.tar.gz"
                )!,
                member: "codex-aarch64-apple-darwin", bytes: 121_714_133,
                digest: "831d567bcae971710c6f8ea876dc25c386d25b1f4c9149fad421e506ab5ade8a",
                team: "2DC432GLL2", identifier: "codex")
        case .agy:
            Release(
                version: "1.6.4",
                url: URL(
                    string:
                        "https://storage.googleapis.com/antigravity-public/antigravity-cli/1.6.4-4620199824064512/darwin-arm/cli_mac_arm64.tar.gz"
                )!,
                member: "antigravity", bytes: 113_847_356,
                digest: "3efb2d78bd8f0d22fa8114b04c915b242511fe7c857ebba16ab70a7126fa5ad8",
                team: "EQHXZ8M8AV", identifier: "cli")
        case .copilot:
            Release(
                version: "1.0.129",
                url: URL(
                    string:
                        "https://github.com/github/copilot-cli/releases/download/v1.0.129/copilot-darwin-arm64.tar.gz")!,
                member: "copilot", bytes: 172_653_518,
                digest: "27bfe735803d9b3aabfe1d56a56467e25b651314219c57f7c4657742d6cf1397",
                team: "VEKTX9H2N7", identifier: "copilot")
        case .claude:
            Release(
                version: "2.1.358",
                url: URL(
                    string:
                        "https://registry.npmjs.org/@anthropic-ai/claude-code-darwin-arm64/-/claude-code-darwin-arm64-2.1.358.tgz"
                )!,
                member: "package/claude", bytes: 160_566_728,
                digest: "bb345530426aaeb2bf1b40647c33735f4f14af0ba16f0ff03e4e618aa07310ee",
                team: "Q6L2SF6YDW", identifier: "com.anthropic.claude-code")
        case .ollama:
            Release(
                version: "0.40.26",
                url: URL(string: "https://github.com/ollama/ollama/releases/download/v0.40.26/ollama-darwin.tgz")!,
                member: "ollama", bytes: 199_141_603,
                digest: "9398294c675959cbe0e01aa87682dc01efd36a38d307eaa7ce1ba4bae040ab3c",
                team: "3MU9H2V9Y9", identifier: "ai.ollama.ollama")
        }
    }

    static var folder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Sufler/Clients.noindex", isDirectory: true)
    }

    func path(in root: URL) -> URL {
        root.appendingPathComponent(rawValue + "-" + release.version, isDirectory: true).appendingPathComponent(
            rawValue)
    }

    // Existing user installations always win. Do not edit their files or PATH.
    func existing() -> URL? {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path
        var paths = [home + "/.local/bin/" + rawValue]
        if self == .codex {
            paths += [
                home + "/.codex/packages/standalone/current/bin/codex",
                "/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex",
                "/Applications/Codex.app/Contents/Resources/codex",
            ]
        }
        paths += ["/opt/homebrew/bin/", "/usr/local/bin/", home + "/.npm-global/bin/"].map { $0 + rawValue }
        if self == .ollama { paths += ["/Applications/Ollama.app/Contents/Resources/ollama"] }
        paths.append(path(in: Self.folder).path)
        return paths.first(where: fm.isExecutableFile(atPath:)).map(URL.init(fileURLWithPath:))
    }

    var size: String { ByteCountFormatter.string(fromByteCount: release.bytes, countStyle: .file) }

    func allowsDownload(_ url: URL) -> Bool {
        guard url.scheme == "https", url.user == nil, url.password == nil, url.port == nil,
            url.fragment == nil
        else { return false }
        if url == release.url { return true }
        return release.url.host == "github.com" && url.host == "release-assets.githubusercontent.com"
    }

    func download(in root: URL = Self.folder, progress: @escaping @Sendable (Int) -> Void = { _ in }) async throws
        -> URL
    {
        let delegate = DownloadPolicy(client: self, progress: progress)
        let config = URLSessionConfiguration.ephemeral
        config.urlCredentialStorage = nil
        config.httpCookieStorage = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCache = nil
        config.timeoutIntervalForResource = 600
        let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        do {
            try Task.checkCancellation()
            let (archive, response) = try await session.download(from: release.url)
            defer { try? FileManager.default.removeItem(at: archive) }
            guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                let final = http.url, allowsDownload(final)
            else { throw Issue("Загрузка \(name) отклонена. Повторите позже.") }
            progress(100)
            return try install(archive: archive, in: root)
        } catch {
            try Task.checkCancellation()
            if let issue = error as? Issue { throw issue }
            throw Issue("Не удалось загрузить \(name). Проверьте интернет и свободное место.")
        }
    }

    func install(archive: URL, in root: URL) throws -> URL {
        try Task.checkCancellation()
        let fm = FileManager.default
        let file = try FileHandle(forReadingFrom: archive)
        defer { try? file.close() }
        let corrupt = Issue("Пакет \(name) не прошёл проверку целостности. Запуск отменён.")
        guard try file.seekToEnd() == UInt64(release.bytes) else { throw corrupt }
        try file.seek(toOffset: 0)
        var hash = SHA256()
        while let chunk = try file.read(upToCount: 1024 * 1024), !chunk.isEmpty {
            try Task.checkCancellation()
            hash.update(data: chunk)
        }
        guard hash.finalize().map({ String(format: "%02x", $0) }).joined() == release.digest else { throw corrupt }
        let stage = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: stage, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: stage) }
        let executable = stage.appendingPathComponent(rawValue)
        guard fm.createFile(atPath: executable.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
            throw corrupt
        }
        // Read a single regular executable from the verified archive. No
        // installer scripts, symlinks or archive paths are installed.
        let output = try FileHandle(forWritingTo: executable)
        defer { try? output.close() }
        try run("/usr/bin/tar", ["-xOzf", archive.path, release.member], output: output)
        try output.close()
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        try verify(executable)
        try Task.checkCancellation()
        let target = path(in: root)
        if fm.fileExists(atPath: target.path) {
            try verify(target)
        } else {
            try fm.moveItem(at: stage, to: target.deletingLastPathComponent())
        }
        return target
    }

    func verify(_ file: URL) throws {
        let rule =
            "anchor apple generic and certificate leaf[subject.OU] = \"\(release.team)\" and identifier \"\(release.identifier)\""
        guard try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]).isRegularFile == true,
            try file.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true
        else { throw Issue("Не удалось проверить файл клиента.") }
        try run("/usr/bin/codesign", ["--verify", "--strict", "-R=" + rule, file.path])
    }

    private func run(_ tool: String, _ arguments: [String], output: FileHandle = .nullDevice) throws {
        try Task.checkCancellation()
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = arguments
        p.environment = ["PATH": "/usr/bin:/bin"]
        p.standardInput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        p.standardOutput = output
        try p.run()
        let deadline = Date().addingTimeInterval(80)
        while p.isRunning {
            if Task.isCancelled || Date() > deadline {
                p.terminate()
                try Task.checkCancellation()
                throw Issue("Время проверки \(name) истекло.")
            }
            Thread.sleep(forTimeInterval: 0.04)
        }
        if p.terminationStatus != 0 {
            throw Issue("Не удалось распаковать или подтвердить подпись \(name). Файл не запущен.")
        }
    }
}

private final class DownloadPolicy: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    let client: SubscriptionClient
    let progress: @Sendable (Int) -> Void
    private var percent = 0  // Accessed only from the serial session delegate queue.
    init(client: SubscriptionClient, progress: @escaping @Sendable (Int) -> Void) {
        self.client = client
        self.progress = progress
    }
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(request.url.map(client.allowsDownload) == true ? request : nil)
    }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
    }
    func urlSession(
        _ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64
    ) {
        guard totalBytesWritten <= client.release.bytes else {
            downloadTask.cancel()
            return
        }
        let next = Int(totalBytesWritten * 100 / client.release.bytes)
        if next > percent && next < 100 {
            percent = next
            progress(next)
        }
    }
}
