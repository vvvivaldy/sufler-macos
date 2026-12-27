import XCTest

@testable import Sufler

final class WikiTests: XCTestCase {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: dir) }

    @MainActor private func wait(_ condition: () -> Bool) async throws {
        for _ in 0..<600 {
            if condition() { return }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        throw Issue("Не дождались подготовки подборки.")
    }

    private typealias Object = [String: Any]
    private static func fake(_ input: Prompt, missing: Bool = false) throws -> String {
        let request = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(input.text.utf8)) as? Object)
        let rows = try XCTUnwrap(request["rows"] as? [Object])
        let replies: [Object] = try rows.dropLast(missing ? 1 : 0).map { row in
            let id = try XCTUnwrap(row["id"] as? Int)
            if request["mode"] as? String == "compare" {
                return ["id": id, "summary": "Условия расходятся.", "conflict": "Разные размеры выплат."]
            }
            return [
                "id": id, "topic": "Политика", "title": "Справка " + String(id),
                "terms": ["Компенсации"], "summary": "Выдумка 999999 из черновика",
                "queries": ["Оздоровительные абонементы"], "anchor": 1,
            ]
        }
        return String(decoding: try JSONSerialization.data(withJSONObject: ["rows": replies]), as: UTF8.self)
    }

    func testThousandFilesSubfoldersDuplicatesAndIsolation() throws {
        let folder = dir.appendingPathComponent("Выбор")
        let nested = folder.appendingPathComponent("Глубже")
        let fm = FileManager.default
        try fm.createDirectory(at: nested, withIntermediateDirectories: true)
        let outside = dir.appendingPathComponent("secret.txt")
        try "ВНЕ ВЫБОРА".write(to: outside, atomically: true, encoding: .utf8)
        try fm.createSymbolicLink(at: nested.appendingPathComponent("alias.txt"), withDestinationURL: outside)
        try fm.createSymbolicLink(at: nested.appendingPathComponent("loop"), withDestinationURL: folder)
        for i in 0..<1000 {
            let url = (i % 2 == 0 ? folder : nested).appendingPathComponent("Факт \(i).txt")
            try "Номер карточки \(i), время встречи \(i+1010).".write(to: url, atomically: false, encoding: .utf8)
        }
        try "".write(to: folder.appendingPathComponent("empty.md"), atomically: false, encoding: .utf8)
        try "skip".write(to: folder.appendingPathComponent(".private.md"), atomically: false, encoding: .utf8)
        try "skip".write(to: folder.appendingPathComponent("pic.png"), atomically: false, encoding: .utf8)
        let start = Date()
        let batch = MaterialImport([folder, folder.appendingPathComponent("Факт 8.txt")], existing: [])
        print("WIKI-IMPORT", batch.report, "seconds", -start.timeIntervalSinceNow)
        XCTAssertEqual(batch.added.count, 1000)
        XCTAssertEqual(batch.failures, 1)
        XCTAssertEqual(batch.ignored, 3)
        XCTAssertEqual(batch.duplicates, 1)
        XCTAssertFalse(batch.added.contains { $0.text.contains("ВНЕ") })
        let again = MaterialImport([folder], existing: batch.added)
        XCTAssertTrue(again.added.isEmpty)
        XCTAssertEqual(again.duplicates, 1000)
        let index = MaterialIndex(batch.added)
        XCTAssertEqual(index.search("Карточка 442").first?.source, "Факт 442.txt")
    }

    @MainActor func testImportFlowAndIdenticalNamesDoNotOverwrite() async throws {
        let a = dir.appendingPathComponent("a")
        let b = dir.appendingPathComponent("b")
        for (i, path) in [a, b].enumerated() {
            try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
            try "Баланс \(i + 45) монет.".write(
                to: path.appendingPathComponent("note.txt"), atomically: true, encoding: .utf8)
        }
        let store = SessionStore(vault: Vault(root: dir), present: false)
        defer { store.finishQuit() }
        store.addCollection("Группа")
        let id = try XCTUnwrap(store.selected?.id)
        store.importFiles([a, b], into: id)
        try await wait { !store.importing && store.shelf.snapshot != nil }
        XCTAssertEqual(store.selected?.materials.count, 2)
        XCTAssertEqual(store.shelf.snapshot?.index.search("46").first?.source, "note.txt (2)")
        XCTAssertEqual(store.shelf.snapshot?.batches, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.vault.wikiFolder(id).path))
        store.vault.drain()
        let restored = SessionStore(vault: Vault(root: dir), present: false)
        defer { restored.finishQuit() }
        XCTAssertEqual(restored.selected?.materials.count, 2)
        let index = await restored.shelf.index(for: restored.selected)
        XCTAssertTrue(index.search("45").first?.text.contains("45") == true)
    }

    @MainActor func testIncrementalWikiRevisionsAndNoGeneratedEvidence() async throws {
        var files = [
            Material(name: "Первый", text: "Участникам выдадут 417 рублей."),
            Material(name: "Второй", text: "Участникам выдадут 519 рублей."),
        ]
        let library = MaterialLibrary(files)
        var requests: [String] = []
        let compiler = WikiCompiler { prompt in
            requests.append(prompt.text)
            return try Self.fake(prompt)
        }
        let book = try await compiler.run(library: library, book: WikiBook())
        XCTAssertEqual(book.notes.count, 2)
        XCTAssertEqual(book.syntheses.count, 1)
        XCTAssertEqual(requests.count, 2)
        let question = "Сколько стоят оздоровительные абонементы?"
        let indexed = MaterialIndex(files, wiki: book)
        let results = indexed.search(question)
        XCTAssertTrue(results.first?.relevant == true)
        XCTAssertTrue(results.allSatisfy { !$0.text.contains("999999") })
        XCTAssertNil(results.first?.excerpt(for: question))
        XCTAssertNil(indexed.search("999999").first(where: \.relevant))
        XCTAssertTrue(MaterialIndex(files).search(question).allSatisfy { !$0.relevant })
        let screen = ScreenPage(text: question)
        let batch = ScreenBatch(
            screen.tasks, evidence: ScreenEvidence(text: question),
            prefs: Preferences(), models: [], index: indexed, dialogue: [])
        XCTAssertTrue(batch.previews.isEmpty)
        XCTAssertFalse(batch.prompt.text.contains("999999"))
        XCTAssertTrue(batch.prompt.text.contains("417"))
        XCTAssertTrue(batch.prompt.text.contains("519"))

        files[1].text = "Участникам выдадут 712 рублей."
        var current = book
        current.reconcile(MaterialLibrary(files))
        XCTAssertEqual(current.notes.count, 1)
        XCTAssertTrue(current.syntheses.isEmpty)
        let updated = try await compiler.run(library: MaterialLibrary(files), book: current)
        XCTAssertEqual(updated.notes.count, 2)
        XCTAssertEqual(requests.count, 4)
        XCTAssertTrue(requests[2].contains("712"))
        XCTAssertFalse(requests[2].contains("417") || requests[2].contains("519"))
        let noOp = try await compiler.run(library: MaterialLibrary(files), book: updated)
        XCTAssertEqual(noOp, updated)
        XCTAssertEqual(requests.count, 4)
    }

    @MainActor func testPersistentMarkdownCrossLinksAndCleanup() async throws {
        let files = [
            Material(name: "План [Я](https://example.com)", text: "Метка A132"),
            Material(name: "Коллеги", text: "Метка B781"),
            Material(name: "Итоги", text: "Метка С331"),
        ]
        let library = MaterialLibrary(files)
        let box = CollectionBox(title: "Пометки", materials: files)
        let compiler = WikiCompiler { prompt in
            try Self.fake(prompt).replacingOccurrences(of: "Справка", with: "Сводка")
        }
        var book = try await compiler.run(library: library, book: WikiBook())
        let last = try XCTUnwrap(book.notes[library.parts.last!.id])
        let different = WikiBook.Note(
            document: last.document, revision: last.revision, start: 0, anchor: 0,
            name: last.name, title: last.title, topic: "Оформление", summary: last.summary,
            terms: last.terms, queries: last.queries)
        book.append([different])
        let vault = Vault(root: dir)
        vault.saveWiki(book, id: box.id, render: library, title: box.title)
        vault.drain()
        XCTAssertEqual(try vault.readWiki(box.id), book)
        let folder = vault.wikiFolder(box.id)
        let items = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        let topics = items.filter { $0.lastPathComponent.hasPrefix("topic-") }
        XCTAssertEqual(topics.count, 2)
        for topic in topics {
            let body = try String(contentsOf: topic, encoding: .utf8)
            XCTAssertTrue(body.contains("Связанные темы"))
            XCTAssertFalse(body.contains("](https://example.com)"))
        }
        let latest = MaterialLibrary([files[1]])
        book.reconcile(latest)
        vault.saveWiki(book, id: box.id, render: latest, title: box.title)
        vault.drain()
        let refreshed = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        XCTAssertEqual(refreshed.filter { $0.lastPathComponent.hasPrefix("source-") }.count, 1)
        for url in refreshed {
            let body = try String(contentsOf: url, encoding: .utf8)
            XCTAssertFalse(body.contains("A132") || body.contains("С331"))
        }
    }

    @MainActor func testMissingIDRetriesOnlyTheOmissionAndBadInputIsBounded() async throws {
        let lib = MaterialLibrary([
            Material(name: "A", text: "Первая запись."),
            Material(name: "B", text: "Вторая запись."),
        ])
        var requests = 0
        let compiler = WikiCompiler { prompt in
            requests += 1
            if requests == 2 {
                XCTAssertTrue(prompt.text.contains("Вторая запись"))
                XCTAssertFalse(prompt.text.contains("Первая запись"))
            }
            return try Self.fake(prompt, missing: requests == 1)
        }
        let result = try await compiler.run(library: lib, book: WikiBook())
        XCTAssertEqual(result.notes.count, 2)
        XCTAssertEqual(requests, 3)
        let bad = WikiCompiler { _ in #"{"rows":[{"id":999,"anchor":0}]}"# }
        do {
            _ = try await bad.run(library: lib, book: WikiBook())
            XCTFail("Untrusted IDs must not succeed")
        } catch { XCTAssertEqual(bad.requests, 2) }
    }

    @MainActor func testInterruptedBuildAvailableImmediatelyAndSourceDeletion() async throws {
        let store = SessionStore(vault: Vault(root: dir), present: false)
        defer { store.finishQuit() }
        store.addCollection("Заметки")
        let id = try XCTUnwrap(store.selected?.id)
        store.updateCollection(id) { $0.materials = Array(WikiFixture.files.prefix(14)) }
        try await wait { store.shelf.snapshot?.missing == 14 }
        var count = 0
        let compiler = WikiCompiler { prompt in
            count += 1
            if count > 1 { try await Task.sleep(nanoseconds: 30_000_000_000) }
            return try Self.fake(prompt)
        }
        store.shelf.build(model: "local", using: compiler)
        try await wait { count == 2 }
        await store.prepareIndex()
        try await wait { store.shelf.snapshot?.missing == 2 }
        XCTAssertFalse(store.shelf.compiling)
        XCTAssertEqual(try store.vault.readWiki(id).notes.count, 12)
        let fast = WikiCompiler { try Self.fake($0) }
        store.shelf.build(model: "local", using: fast)
        try await wait { store.shelf.snapshot?.ready == true && !store.shelf.compiling }
        XCTAssertEqual(fast.requests, 2)
        let original = try XCTUnwrap(store.selected)
        store.addCollection("Отдельная")
        let emptyIndex = await store.shelf.index(for: store.selected)
        XCTAssertTrue(emptyIndex.search("оздоровительные").isEmpty)
        store.prefs.setID = original.id
        try await wait { store.shelf.snapshot?.book.notes.count == 14 }
        store.updateCollection(id) { $0.materials.removeFirst() }
        try await wait { store.shelf.snapshot?.book.notes.count == 13 }
        XCTAssertEqual(try store.vault.readWiki(id).notes.count, 13)
        store.removeCollection(original)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.vault.wikiFolder(id).path))
    }

    func testLargeFileSplitAndUnrelatedTerms() {
        let large = Material(name: "Книга", text: String(repeating: "Глава книги и длинная строка.\n", count: 3000))
        let lib = MaterialLibrary([large])
        let groups = WikiBook().batches(lib)
        XCTAssertGreaterThan(groups.count, 3)
        XCTAssertTrue(groups.allSatisfy { $0.reduce(0) { $0 + $1.cost } <= 22_000 })
        XCTAssertEqual(lib.parts.flatMap(\.sections), MaterialIndex.sections(large.text))
        XCTAssertEqual(Set(lib.parts.map(\.id)).count, lib.parts.count)
        XCTAssertTrue(MaterialIndex([large]).search("дистанционная").isEmpty)
    }

    @MainActor func testImmediateSwitchCannotLeaveOldWikiOnDisk() async throws {
        let vault = Vault(root: dir)
        let box = CollectionBox(title: "Архив", materials: [Material(name: "Первый.txt", text: "Старая ставка 9541.")])
        let library = MaterialLibrary(box.materials)
        let compiler = WikiCompiler { try Self.fake($0) }
        let book = try await compiler.run(library: library, book: WikiBook())
        vault.write(box, file: box.path)
        vault.saveWiki(book, id: box.id, render: library, title: box.title)
        vault.drain()
        let store = SessionStore(vault: vault, present: false)
        store.prefs.setID = box.id
        store.updateCollection(box.id) { $0.materials[0].text = "Новая ставка 8742." }
        store.prefs.setID = nil
        store.finishQuit()
        XCTAssertTrue(try vault.readWiki(box.id).notes.isEmpty)
        let paths = try FileManager.default.contentsOfDirectory(
            at: vault.wikiFolder(box.id), includingPropertiesForKeys: nil)
        for url in paths {
            XCTAssertFalse(try String(contentsOf: url, encoding: .utf8).contains("9541"))
        }
        XCTAssertEqual(try vault.read(CollectionBox.self, file: box.path)?.materials.first?.text, "Новая ставка 8742.")
    }

    func testTopicSynthesisFindsOriginalsWithoutCitingGeneratedClaims() throws {
        let files = (0...6).map { Material(name: "\($0).md", text: "Инструкция для отдела \($0).") }
        let library = MaterialLibrary(files)
        var book = WikiBook()
        let notes = library.parts.prefix(2).map { part in
            WikiBook.Note(
                document: part.document, revision: part.revision, start: 0, anchor: 0, name: part.name,
                title: "Внутренний документ", topic: "Доставка", summary: "Правила передачи",
                terms: ["вещи"], queries: ["как передать"])
        }
        book.append(notes)
        let group = try XCTUnwrap(book.groups.first)
        book.append([WikiBook.Synthesis(members: group.members, summary: "Негабаритные грузы", conflict: "")])
        let search = MaterialIndex(library: library, wiki: book)
        let passages = search.search("Как поступить с негабаритным грузом?")
        XCTAssertEqual(Set(passages.map(\.source)), ["0.md", "1.md"])
        XCTAssertTrue(passages.allSatisfy { $0.text.hasPrefix("Инструкция") })
    }
}
