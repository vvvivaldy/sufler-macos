import Foundation

@MainActor
protocol ScreenAnswerClient: AnyObject {
    func connect() async throws -> [ModelChoice]
    func prepareTurn(model: String)
    func respond(_ prompt: Prompt, model: String, fast: Bool, update: (String) -> Void) async throws -> String
    func cancel(_ reason: Error)
    func close()
}

extension CodexClient: ScreenAnswerClient {}

/// Independent of the speech queue. Only the current slide can add work.
/// A request already producing other unchanged answers may finish, but no
/// outdated item can be displayed or written to history.
@MainActor
final class ScreenAnswers {
    struct Selection: Equatable {
        var ids: [UUID] = []
        var focus: UUID?
        var revision = UUID()
    }

    private struct Entry {
        let task: ScreenTask
        var hint: Hint
        var retried = false
    }

    private let client: ScreenAnswerClient

    init(client: ScreenAnswerClient? = nil) {
        self.client = client ?? CodexClient(instructions: ScreenBatch.instructions)
    }

    private var warmup: Task<Void, Never>?
    private var response: Task<Void, Never>?
    private var generation = UUID()
    private var pending: [Entry] = []
    private var running: [Entry] = []
    private var evidence: ScreenEvidence?
    private var visible: [ScreenTask] = []
    private var recent: [String: (id: UUID, at: Date)] = [:]
    private(set) var selection = Selection()
    private(set) var firstWords: TimeInterval?
    var generating: Bool { !running.isEmpty || !pending.isEmpty }
    var drafts: [Hint] { (running + pending).map(\.hint) }
    var selectedTask: ScreenTask? {
        guard let id = selection.focus else { return nil }
        return visible.first { identifier($0) == id }
    }

    var makeBatch: (([ScreenTask], ScreenEvidence) async -> ScreenBatch)?
    var changed: (([Hint]) -> Void)?
    var failed: (([ScreenTask]) -> Void)?

    func prepare(model: String) {
        guard warmup == nil, !generating else { return }
        warmup = Task { [weak self] in
            guard let self else { return }
            defer { if !Task.isCancelled { self.warmup = nil } }
            guard (try? await self.client.connect()) != nil, !Task.isCancelled else { return }
            self.client.prepareTurn(model: model)
        }
    }

    private func identifier(_ task: ScreenTask) -> UUID? {
        let key = task.key
        return recent[key]?.id ?? running.first { $0.task.key == key }?.hint.id
            ?? pending.first { $0.task.key == key }?.hint.id
    }

    @discardableResult
    func focus(_ text: String) -> Bool {
        guard let task = visible.first(where: { $0.text == text }), let id = identifier(task) else { return false }
        selection.focus = id
        selection.revision = UUID()
        changed?([])
        return true
    }

    func move(_ step: Int) {
        guard let id = selection.focus, let position = selection.ids.firstIndex(of: id),
              selection.ids.indices.contains(position + step) else { return }
        selection.focus = selection.ids[position + step]
        selection.revision = UUID()
        changed?([])
    }

    func synchronize(_ tasks: [ScreenTask], input: ScreenEvidence?, at now: Date) {
        if tasks == visible && input == nil { return }
        let keys = Set(tasks.map(\.key))
        let oldKeys = Set(visible.map(\.key))
        visible = tasks
        // Short-lived reuse when the presenter briefly hides the same
        // document. Do not reuse a graph solely on the basis of its title.
        recent = recent.filter { key, hit in
            keys.contains(key) && oldKeys.contains(key) ||
                (!ScreenPage.visual(key) && abs(now.timeIntervalSince(hit.at)) <= 75)
        }
        pending.removeAll { !keys.contains($0.task.key) }
        if !running.isEmpty && running.allSatisfy({ !keys.contains($0.task.key) }) {
            cancelActive()
        } else {
            // Keep the original batch indices in the worker, not in the UI.
            running.removeAll { !keys.contains($0.task.key) }
        }
        if let input {
            evidence = input
            for task in input.tasks where identifier(task) == nil {
                let hint = Hint(question: task.text, origin: .screen, screenNumber: task.number)
                pending.append(Entry(task: task, hint: hint))
            }
        }
        if tasks.isEmpty { evidence = nil }
        let ids = tasks.compactMap(identifier)
        if selection.ids != ids {
            let newID = input?.tasks.first.flatMap(identifier)
            let target = newID ?? selection.focus.flatMap { ids.contains($0) ? $0 : nil } ?? ids.first
            selection = Selection(ids: ids, focus: target)
        }
        changed?([])
        next()
    }

    private func next() {
        guard response == nil, !pending.isEmpty, let evidence, let makeBatch else { return }
        // One bounded request for the usual slide. A malformed response
        // retries only missing items, once, in single-question format.
        let count = pending.first!.retried ? 1 : min(5, pending.prefix { !$0.retried }.count)
        running = Array(pending.prefix(count))
        pending.removeFirst(count)
        let entries = running
        firstWords = nil
        let token = UUID()
        generation = token
        response = Task { [weak self] in
            guard let self, self.generation == token, !Task.isCancelled else { return }
            let batch = await makeBatch(entries.map(\.task), evidence)
            guard self.generation == token, !Task.isCancelled else { return }
            for (i, excerpt) in batch.previews {
                guard let index = self.running.firstIndex(where: { $0.hint.id == entries[i].hint.id }) else { continue }
                self.running[index].hint.body = excerpt.text
                self.running[index].hint.sources = ["Фрагмент · " + excerpt.source]
            }
            if !batch.previews.isEmpty { self.changed?([]) }
            let started = Date()
            do {
                let raw = try await self.client.respond(batch.prompt, model: batch.model, fast: batch.fast) {
                    [weak self] part in
                    guard let self, self.generation == token else { return }
                    self.apply(batch, raw: part, entries: entries, started: started, final: false)
                }
                guard self.generation == token else { return }
                self.apply(batch, raw: raw, entries: entries, started: started, final: true)
            } catch {
                guard self.generation == token, !Task.isCancelled else { return }
                let problems = self.running.map { entry in
                    var hint = entry.hint
                    hint.problem = error.localizedDescription
                    return hint
                }
                self.failed?(self.running.map(\.task))
                self.running = []
                self.changed?(problems)
            }
            self.response = nil
            if self.pending.isEmpty {
                self.evidence = nil
                self.client.prepareTurn(model: batch.model)
            } else {
                self.next()
            }
        }
    }

    private func apply(_ batch: ScreenBatch, raw: String, entries: [Entry], started: Date, final: Bool) {
        let parts = batch.parts(raw)
        var completed: [Hint] = []
        var changedBody = false
        for (i, entry) in entries.enumerated() {
            guard let index = running.firstIndex(where: { $0.hint.id == entry.hint.id }) else { continue }
            let value = parts[i] ?? ""
            if let (body, sources) = batch.prompt.parse(value, final: final) {
                if firstWords == nil { firstWords = -started.timeIntervalSinceNow }
                if running[index].hint.body != body || running[index].hint.sources != sources {
                    running[index].hint.body = body
                    running[index].hint.sources = sources
                    changedBody = true
                }
                // A new ID ends the preceding line. Commit it right away
                // so a slide change or pause cannot erase a complete answer.
                if final || (entries.count > 1 && parts[i + 1] != nil) {
                    let hint = running.remove(at: index).hint
                    completed.append(hint)
                    recent[entry.task.key] = (hint.id, Date())
                }
            } else if final && entries.count > 1 && !entry.retried && !value.lowercased().contains("skip") {
                var retry = entry
                retry.retried = true
                pending.append(retry)
            } else if final {
                // A deliberate skip is not resubmitted on every video frame.
                failed?([entry.task])
                selection.ids.removeAll { $0 == entry.hint.id }
                if selection.focus == entry.hint.id { selection.focus = selection.ids.first }
                selection.revision = UUID()
            }
        }
        if final { running = [] }
        if changedBody || final || !completed.isEmpty { changed?(completed) }
    }

    private func cancelActive() {
        generation = UUID()
        response?.cancel()
        response = nil
        client.cancel(CancellationError())
        running = []
    }

    func pause() -> [ScreenTask] {
        let interrupted = (running + pending).map(\.task)
        cancelActive()
        pending = []
        evidence = nil
        warmup?.cancel()
        warmup = nil
        return interrupted
    }

    func close() {
        _ = pause()
        visible = []
        recent = [:]
        selection = Selection()
        firstWords = nil
        client.close()
    }
}
