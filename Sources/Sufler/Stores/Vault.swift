import Foundation

/// Writes are FIFO. Flush this queue before quitting or deleting a meeting.
final class Vault {
    let root: URL
    private let queue = DispatchQueue(label: "sufler.vault", qos: .utility)
    private let fm = FileManager.default
    var report: ((String) -> Void)?

    init(root: URL? = nil) {
        self.root =
            root
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Sufler", isDirectory: true)
    }

    private func folder(_ type: String) throws -> URL {
        let url = root.appendingPathComponent(type, isDirectory: true)
        try fm.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return url
    }

    func checkStorage() throws {
        try queue.sync {
            for path in ["", "Materials", "Meetings"] {
                let probe = try folder(path).appendingPathComponent(".check-" + UUID().uuidString)
                let bytes = Data("Sufler".utf8)
                try bytes.write(to: probe, options: .withoutOverwriting)
                defer { try? fm.removeItem(at: probe) }
                guard try Data(contentsOf: probe) == bytes else {
                    throw Issue("Не удалось прочитать данные Суфлёра.")
                }
            }
        }
    }

    func read<T: Decodable>(_ type: T.Type, file: String) throws -> T? {
        let url = root.appendingPathComponent(file)
        guard fm.fileExists(atPath: url.path) else { return nil }
        return try JSONDecoder().decode(type, from: Data(contentsOf: url))
    }

    func readMany<T: Decodable>(_ type: T.Type, folder path: String) throws -> [T] {
        let list = try fm.contentsOfDirectory(at: folder(path), includingPropertiesForKeys: nil)
        return list.filter { $0.pathExtension == "json" }.compactMap { url in
            do { return try JSONDecoder().decode(type, from: Data(contentsOf: url)) } catch {
                report?("Не удалось прочитать \(url.lastPathComponent). Файл сохранён на диске.")
                return nil
            }
        }
    }

    func write<T: Encodable>(_ value: T, file: String) {
        queue.async { [self] in
            do {
                let url = root.appendingPathComponent(file)
                try fm.createDirectory(
                    at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                    attributes: [.posixPermissions: 0o700])
                try JSONEncoder().encode(value).write(to: url, options: .atomic)
                try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            } catch { report?("Не удалось сохранить \(file). \(error.localizedDescription)") }
        }
    }

    func delete(_ file: String) throws {
        try queue.sync {
            let url = root.appendingPathComponent(file)
            if fm.fileExists(atPath: url.path) { try fm.removeItem(at: url) }
        }
    }

    func drain() { queue.sync {} }
}

extension Meeting { var path: String { "Meetings/\(id).json" } }
extension CollectionBox { var path: String { "Materials/\(id).json" } }
