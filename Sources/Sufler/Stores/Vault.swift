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
            for path in ["", "Materials", "Meetings", "Wiki"] {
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

    private func persist<T: Encodable>(_ value: T, file: String) throws {
        let url = root.appendingPathComponent(file)
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                               attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(value).write(to: url, options: .atomic)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    func write<T: Encodable>(_ value: T, file: String) {
        queue.async { [self] in
            do { try persist(value, file: file) }
            catch { report?("Не удалось сохранить \(file). \(error.localizedDescription)") }
        }
    }

    /// Reconcile even if the user switches collections or quits immediately.
    /// No outgoing requests are triggered by a source change.
    func updateMaterials(_ box: CollectionBox) {
        queue.async { [self] in
            do {
                try persist(box, file: box.path)
                let state = "Wiki/\(box.id.uuidString)/state.json"
                guard var current = try read(WikiBook.self, file: state) else { return }
                let library = MaterialLibrary(box.materials)
                current.reconcile(library)
                try persist(current, file: state)
                try render(current, id: box.id, library: library, title: box.title)
            } catch { report?("Не удалось обновить подборку или вики. \(error.localizedDescription)") }
        }
    }

    func delete(_ file: String) throws {
        try queue.sync {
            let url = root.appendingPathComponent(file)
            if fm.fileExists(atPath: url.path) { try fm.removeItem(at: url) }
        }
    }

    func wikiFolder(_ id: UUID) -> URL {
        root.appendingPathComponent("Wiki/\(id.uuidString)", isDirectory: true)
    }

    func readWiki(_ id: UUID) throws -> WikiBook {
        try queue.sync { try read(WikiBook.self, file: "Wiki/\(id.uuidString)/state.json") ?? WikiBook() }
    }

    /// JSON is the atomic checkpoint. Markdown is rebuilt at completion,
    /// interruption or a source edit on the same FIFO, never on a query.
    func saveWiki(_ book: WikiBook, id: UUID, render library: MaterialLibrary? = nil, title: String = "") {
        queue.async { [self] in
            do {
                try persist(book, file: "Wiki/\(id.uuidString)/state.json")
                if let library { try render(book, id: id, library: library, title: title) }
            } catch { report?("Не удалось сохранить вики. \(error.localizedDescription)") }
        }
    }

    private func generated(_ name: String) -> Bool {
        ["schema.md", "log.md", "index.md", "state.json"].contains(name) ||
            name.range(of: #"^(?:source|topic)-[A-F0-9-]{36}-[0-9]+\.md$"#, options: .regularExpression) != nil
    }

    private func render(_ book: WikiBook, id: UUID, library: MaterialLibrary, title: String) throws {
        let folder = try self.folder("Wiki/\(id.uuidString)")
        let files = WikiMarkdown.files(book, library: library, title: title)
        let previous = try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        for file in previous where files[file.lastPathComponent] == nil && file.lastPathComponent != "state.json" {
            if generated(file.lastPathComponent) { try fm.removeItem(at: file) }
        }
        for (name, content) in files {
            let path = folder.appendingPathComponent(name)
            let data = Data(content.utf8)
            if (try? Data(contentsOf: path)) == data { continue }
            try data.write(to: path, options: .atomic)
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path.path)
        }
    }

    func removeWiki(_ id: UUID) throws {
        try queue.sync {
            let base = wikiFolder(id)
            guard fm.fileExists(atPath: base.path) else { return }
            let paths = try fm.contentsOfDirectory(at: base, includingPropertiesForKeys: nil)
            for url in paths where generated(url.lastPathComponent) {
                guard (try url.resourceValues(forKeys: [.isRegularFileKey])).isRegularFile == true else { continue }
                try fm.removeItem(at: url)
            }
            if try fm.contentsOfDirectory(atPath: base.path).isEmpty { try fm.removeItem(at: base) }
        }
    }

    func drain() { queue.sync {} }
}

extension Meeting { var path: String { "Meetings/\(id).json" } }
extension CollectionBox { var path: String { "Materials/\(id).json" } }
