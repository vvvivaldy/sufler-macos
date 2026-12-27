import Foundation

/// A directory grant lasts only through the import. Do not follow aliases,
/// symlinks, application bundles or hidden descendants outside the selection.
struct MaterialImport {
    private struct Key: Hashable {
        let name: String
        let text: String
        init(_ file: Material) {
            name = file.name
            text = file.text
        }
    }
    private var known: Set<Key>
    private var seenPaths = Set<String>()
    private(set) var added: [Material] = []
    private(set) var duplicates = 0
    private(set) var ignored = 0
    private(set) var failures = 0
    private(set) var details: [String] = []
    private var count = 0
    private let progress: (Int) -> Void
    private static let keys: Set<URLResourceKey> = [
        .isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .isAliasFileKey, .isPackageKey,
    ]

    init(_ urls: [URL], existing: [Material], progress: @escaping (Int) -> Void = { _ in }) {
        self.progress = progress
        known = Set(existing.map(Key.init))
        for url in urls where url.isFileURL {
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            open(url, prefix: "", selected: true)
        }
        progress(count)
    }

    var report: String {
        var lines = ["Добавлено \(added.count)"]
        if duplicates > 0 { lines.append("повторов \(duplicates)") }
        if ignored > 0 { lines.append("пропущено \(ignored)") }
        if failures > 0 { lines.append("ошибок \(failures)") }
        return lines.joined(separator: " · ")
    }

    private mutating func open(_ url: URL, prefix: String, selected: Bool) {
        do {
            guard seenPaths.insert(url.standardizedFileURL.path).inserted else {
                duplicates += 1
                return
            }
            let info = try url.resourceValues(forKeys: Self.keys)
            guard info.isSymbolicLink != true, info.isAliasFile != true, info.isPackage != true else {
                ignored += 1
                return
            }
            if info.isDirectory == true {
                let children = try FileManager.default.contentsOfDirectory(
                    at: url, includingPropertiesForKeys: Array(Self.keys), options: [.skipsHiddenFiles])
                let relative = selected ? "" : prefix + url.lastPathComponent + "/"
                for child in children.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                    autoreleasepool { open(child, prefix: relative, selected: false) }
                }
                return
            }
            guard info.isRegularFile == true, DocumentReader.extensions.contains(url.pathExtension.lowercased()) else {
                if selected { throw Issue("Выберите поддерживаемый документ или папку.") }
                ignored += 1
                return
            }
            count += 1
            if count == 1 || count % 25 == 0 { progress(count) }
            var file = try DocumentReader.read(url)
            file.name = prefix + file.name
            if known.insert(Key(file)).inserted { added.append(file) } else { duplicates += 1 }
        } catch {
            failures += 1
            if details.count < 5 { details.append(url.lastPathComponent + " — " + error.localizedDescription) }
        }
    }
}
