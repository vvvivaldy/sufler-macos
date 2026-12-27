import Combine
import Foundation

/// Keeps one prepared collection. A call may start during wiki compilation,
/// using completed pages and the full local index of originals immediately.
@MainActor
final class MaterialShelf: ObservableObject {
    struct Snapshot {
        let library: MaterialLibrary
        let book: WikiBook
        let index: MaterialIndex
        let missing: Int
        let batches: Int
        let comparisons: Int
        let topics: Int
        let error: String?

        init(_ library: MaterialLibrary, book: WikiBook, error: String? = nil) {
            self.library = library
            self.book = book
            self.error = error
            index = MaterialIndex(library: library, wiki: book)
            let batches = book.batches(library)
            missing = batches.reduce(0) { $0 + $1.count }
            self.batches = batches.count
            comparisons = book.missingGroups.count
            topics = Set(book.notes.values.map(\.topicKey)).count
        }

        var ready: Bool { missing == 0 && comparisons == 0 && !book.notes.isEmpty }
    }

    private let vault: Vault
    private var box: CollectionBox?
    private var preparation: Task<Snapshot, Never>?
    private var generation = UUID()
    private var compiler: WikiCompiler?
    private var job: Task<Void, Never>?
    private var runID = UUID()
    private var draft: WikiBook?
    @Published private(set) var progress: String?
    @Published private(set) var report: String?
    @Published private(set) var snapshot: Snapshot?
    var compiling: Bool { job != nil }

    init(vault: Vault) { self.vault = vault }

    func select(_ selection: CollectionBox?, changed: Bool = false) {
        if selection?.id == box?.id && !changed { return }
        stop(reload: false)
        preparation?.cancel()
        generation = UUID()
        preparation = nil
        box = selection
        snapshot = nil
        report = nil
        guard let selection else { return }
        let task = Task.detached(priority: .userInitiated) { [vault] in
            let library = MaterialLibrary(selection.materials)
            do {
                var book = try vault.readWiki(selection.id)
                book.reconcile(library)
                return Snapshot(library, book: book)
            } catch {
                return Snapshot(
                    library, book: WikiBook(),
                    error: "Не удалось открыть вики. Доступен поиск по оригиналам.")
            }
        }
        observe(task)
    }

    private func observe(_ task: Task<Snapshot, Never>) {
        let token = UUID()
        generation = token
        preparation = task
        Task { [weak self] in
            let value = await task.value
            guard let self, self.generation == token, let box = self.box, !task.isCancelled else { return }
            self.snapshot = value
            self.preparation = nil
            let index = self.vault.wikiFolder(box.id).appendingPathComponent("index.md")
            if value.error == nil, !value.book.log.isEmpty,
                !FileManager.default.fileExists(atPath: index.path)
            {
                self.vault.saveWiki(value.book, id: box.id, render: value.library, title: box.title)
            }
        }
    }

    func index(for selected: CollectionBox?) async -> MaterialIndex {
        select(selected)
        if compiling { stop() }
        if let preparation { return await preparation.value.index }
        return snapshot?.index ?? MaterialIndex()
    }

    func build(model: String, destination: AnswerDestination = .subscription, using testCompiler: WikiCompiler? = nil) {
        guard !compiling, let box, let snapshot, snapshot.error == nil,
            !snapshot.ready, !snapshot.library.parts.isEmpty
        else { return }
        let compiler = testCompiler ?? WikiCompiler(model: model, destination: destination)
        self.compiler = compiler
        let token = UUID()
        runID = token
        draft = snapshot.book
        report = nil
        progress = "Готовлю вики…"
        job = Task { [weak self] in
            do {
                let book = try await compiler.run(library: snapshot.library, book: snapshot.book) {
                    [weak self] book, status in
                    guard let self, self.runID == token else { return }
                    self.progress = status
                    if self.draft?.log.count != book.log.count {
                        self.draft = book
                        self.vault.saveWiki(book, id: box.id)
                    }
                }
                guard let self, self.runID == token, !Task.isCancelled else { return }
                self.draft = book
                self.finish(reload: true, message: nil)
            } catch {
                guard let self, self.runID == token, !Task.isCancelled else { return }
                self.finish(reload: true, message: error.localizedDescription)
            }
        }
    }

    func stop(reload: Bool = true) {
        guard compiling else { return }
        runID = UUID()
        job?.cancel()
        compiler?.close()
        finish(reload: reload, message: "Сборка остановлена. Готовые страницы сохранены.")
    }

    private func finish(reload: Bool, message: String?) {
        job = nil
        compiler = nil
        progress = nil
        report = message
        defer { draft = nil }
        guard let box, let book = draft, let old = snapshot, book != old.book else { return }
        vault.saveWiki(book, id: box.id, render: old.library, title: box.title)
        if reload {
            snapshot = nil
            let task = Task.detached(priority: .userInitiated) { Snapshot(old.library, book: book) }
            observe(task)
        }
    }

    func close() {
        stop(reload: false)
        generation = UUID()
        preparation?.cancel()
        preparation = nil
    }
}
