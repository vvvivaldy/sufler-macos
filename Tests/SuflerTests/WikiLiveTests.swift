import XCTest

@testable import Sufler

final class WikiLiveTests: XCTestCase {
    static var sampleURL: URL {
        URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent(".build/wiki-synthetic-v1.json")
    }

    @MainActor func testCompileSyntheticNotes() async throws {
        guard ProcessInfo.processInfo.environment["SUFLER_LIVE_WIKI"] == "1" else {
            throw XCTSkip("Opt-in ChatGPT indexing of synthetic texts only")
        }
        let library = MaterialLibrary(WikiFixture.files)
        let url = Self.sampleURL
        let previous = (try? JSONDecoder().decode(WikiBook.self, from: Data(contentsOf: url))) ?? WikiBook()
        let compiler = WikiCompiler(model: Preferences().model)
        let start = Date()
        var last = previous
        let book = try await compiler.run(library: library, book: previous) { book, status in
            guard last != book else { return }
            last = book
            print("Wiki checkpoint", status, book.notes.count, book.syntheses.count, -start.timeIntervalSinceNow)
            do { try JSONEncoder().encode(book).write(to: url, options: .atomic) } catch {
                XCTFail(error.localizedDescription)
            }
        }
        print(
            "WIKI-COMPILE", Preferences().model, -start.timeIntervalSinceNow, compiler.requests,
            "pages", book.notes.count, "topics", Set(book.notes.values.map(\.topicKey)).count,
            "comparisons", book.syntheses.count)
        XCTAssertEqual(book.notes.count, WikiFixture.files.count)
        XCTAssertTrue(book.missingGroups.isEmpty)
        let repeatCompiler = WikiCompiler { _ in
            XCTFail("No unchanged text should leave the Mac")
            return ""
        }
        let same = try await repeatCompiler.run(library: library, book: book)
        XCTAssertEqual(same, book)
        XCTAssertEqual(repeatCompiler.requests, 0)
    }

    @MainActor func testAnswerFromParaphrasesAcrossBothChannels() async throws {
        guard ProcessInfo.processInfo.environment["SUFLER_LIVE_WIKI"] == "1" else {
            throw XCTSkip("Opt-in ChatGPT answers from the synthetic wiki")
        }
        if !FileManager.default.fileExists(atPath: Self.sampleURL.path) { try await testCompileSyntheticNotes() }
        let book = try JSONDecoder().decode(WikiBook.self, from: Data(contentsOf: Self.sampleURL))
        let files = WikiFixture.files
        let box = CollectionBox(title: "Учебный справочник", materials: files)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let vault = Vault(root: root)
        vault.write(box, file: box.path)
        vault.saveWiki(book, id: box.id, render: MaterialLibrary(files), title: box.title)
        vault.drain()
        let store = SessionStore(vault: vault, present: false)
        defer {
            store.finishQuit()
            try? FileManager.default.removeItem(at: root)
        }
        store.prefs.setID = box.id
        store.prefs.fast = true
        await store.connect()
        try await store.client.preflight(model: store.prefs.model)
        await store.prepareIndex()
        store.beginMeeting()
        let which = [0, 3, 12, 22]
        let cases = which.map { WikiFixture.cases[$0] }
        let start = Date()
        store.receivePage(ScreenPage(text: cases.dropFirst().map(\.question).joined(separator: "\n")))
        store.receive(.phrase(Utterance(speaker: .other, text: cases[0].question)))
        for _ in 0..<650 {
            if store.meeting?.hints.count == which.count { break }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        print(
            "WIKI-ANSWERS first speech", store.firstWords ?? -1, "first board", store.screen.firstWords ?? -1,
            "end", -start.timeIntervalSinceNow)
        let hints = store.sessionHints
        for hint in hints { print(hint.question, "=>", hint.body, hint.sources) }
        XCTAssertEqual(store.meeting?.hints.count, which.count)
        for (i, c) in cases.enumerated() {
            let item = try XCTUnwrap(hints.first { $0.question == c.question })
            XCTAssertNil(item.problem)
            XCTAssertTrue(item.body.filter { !$0.isWhitespace }.normalized.contains(c.fact.normalized), item.body)
            XCTAssertTrue(item.sources.contains(files[which[i] * 2].name), item.sources.description)
        }
    }

    @MainActor func testFreshCompilationDistinguishesConflictingSources() async throws {
        guard ProcessInfo.processInfo.environment["SUFLER_LIVE_WIKI"] == "1" else {
            throw XCTSkip("Opt-in two synthetic documents and a comparison using ChatGPT")
        }
        let first = Material(
            name: "Правила А",
            text: "Входной билет в музей «Белая чайка» для взрослого в будни в июне 2026 года стоит 730 рублей.")
        let second = Material(
            name: "Правила Б",
            text: "Входной билет в музей «Белая чайка» для взрослого в будни в июне 2026 года стоит 920 рублей.")
        let library = MaterialLibrary([first, second])
        let compiler = WikiCompiler(model: Preferences().model)
        var book = try await compiler.run(library: library, book: WikiBook())
        XCTAssertEqual(book.notes.count, 2)
        let summary = try XCTUnwrap(book.syntheses.values.first)
        XCTAssertFalse(summary.conflict.isEmpty)
        print("WIKI-CONFLICT", summary.conflict)
        let passages = MaterialIndex(library: library, wiki: book).search("Сколько стоит билет в музей?")
        XCTAssertEqual(Set(passages.map(\.source)), [first.name, second.name])
        book.reconcile(MaterialLibrary([first]))
        XCTAssertTrue(book.syntheses.isEmpty)
        XCTAssertEqual(book.notes.count, 1)
    }
}
