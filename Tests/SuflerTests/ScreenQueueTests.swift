import XCTest
@testable import Sufler

@MainActor
private final class SimulatedScreenClient: ScreenAnswerClient {
    var streams: [AsyncStream<String>.Continuation] = []
    func connect() async throws -> [ModelChoice] { [] }
    func prepareTurn(model: String) {}
    func respond(_ prompt: Prompt, model: String, fast: Bool, update: (String) -> Void) async throws -> String {
        let (source, sink) = AsyncStream<String>.makeStream()
        streams.append(sink)
        var last = ""
        for await text in source {
            last = text
            update(text)
        }
        // Deliberately return an old buffer on cancellation. The next
        // slide must still reject it, independently of transport behavior.
        return last
    }
    func cancel(_ reason: Error) { streams.last?.finish() }
    func close() { streams.last?.finish() }
}

@MainActor
private final class TestBoard {
    let client = SimulatedScreenClient()
    let answers: ScreenAnswers
    var memory = ScreenMemory()
    var saved: [Hint] = []
    init() {
        answers = ScreenAnswers(client: client)
        answers.makeBatch = {
            ScreenBatch($0, evidence: $1, prefs: Preferences(), models: [], index: MaterialIndex(), dialogue: [])
        }
        answers.changed = { [weak self] in self?.saved += $0 }
        answers.failed = { [weak self] in self?.memory.allowSpokenRetry($0) }
    }
    func show(_ text: String) {
        let page = ScreenPage(text: text)
        let input = memory.update(page)
        answers.synchronize(memory.visible, input: input?.screen, at: page.captured)
    }
    func expect(_ predicate: () -> Bool) async throws {
        for _ in 0..<100 {
            if predicate() { return }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        throw Issue("Не дождались состояния очереди.")
    }
}

final class ScreenQueueTests: XCTestCase {
    let first = "Какая планета ближе всего к Солнцу?"
    let second = "Какая планета больше всех?"
    let other = "Какая столица у Италии?"

    @MainActor func testLateReplyAndBlankSlideCannotOverrideReplacement() async throws {
        let board = TestBoard()
        defer { board.answers.close() }
        board.show(first)
        try await board.expect { board.client.streams.count == 1 }
        board.client.streams[0].yield("[0] Мерк")
        try await board.expect { board.answers.drafts.first?.body == "Мерк" }
        board.show("")
        XCTAssertFalse(board.answers.generating)
        XCTAssertTrue(board.answers.drafts.isEmpty)
        board.show(other)
        try await board.expect { board.client.streams.count == 2 }
        board.client.streams[0].yield("[0] Меркурий")
        board.client.streams[1].yield("[0] Рим")
        board.client.streams[1].finish()
        try await board.expect { !board.answers.generating }
        XCTAssertEqual(board.saved.map(\.body), ["Рим"])
        board.show("")
        board.show(other)
        XCTAssertEqual(board.answers.selection.focus, board.saved.first?.id)
        XCTAssertFalse(board.answers.generating)
        XCTAssertEqual(board.client.streams.count, 2)
    }

    @MainActor func testPauseRetainsFinishedRowsAndResumesOnlyMissingOnes() async throws {
        let board = TestBoard()
        defer { board.answers.close() }
        let page = first + "\n" + second
        board.show(page)
        try await board.expect { board.client.streams.count == 1 }
        board.client.streams[0].yield("1|[0] Меркурий\n2|[0] Юп")
        try await board.expect { board.saved.count == 1 }
        XCTAssertEqual(board.saved.first?.body, "Меркурий")
        board.memory.release(board.answers.pause())
        board.memory.pause()
        board.show(page)
        try await board.expect { board.client.streams.count == 2 }
        XCTAssertEqual(board.answers.drafts.map(\.question), [second])
        board.client.streams[1].yield("[0] Юпитер")
        board.client.streams[1].finish()
        try await board.expect { !board.answers.generating }
        XCTAssertEqual(board.saved.map(\.body), ["Меркурий", "Юпитер"])
        XCTAssertTrue(board.answers.focus(first))
        XCTAssertEqual(board.answers.selection.focus, board.saved.first?.id)
        board.answers.move(1)
        XCTAssertEqual(board.answers.selection.focus, board.saved.last?.id)
        XCTAssertEqual(board.client.streams.count, 2)
    }

    @MainActor func testIncompleteResponseRetriesOnlyMissingIDsAndRespectsSkip() async throws {
        let board = TestBoard()
        defer { board.answers.close() }
        let page = [first, second, other].joined(separator: "\n")
        board.show(page)
        try await board.expect { board.client.streams.count == 1 }
        board.client.streams[0].yield("1|[0] Меркурий\n3|[skip]")
        board.client.streams[0].finish()
        try await board.expect { board.client.streams.count == 2 }
        XCTAssertEqual(board.answers.drafts.map(\.question), [second])
        board.client.streams[1].yield("[0] Юпитер")
        board.client.streams[1].finish()
        try await board.expect { !board.answers.generating }
        XCTAssertEqual(board.saved.map(\.body), ["Меркурий", "Юпитер"])
        board.show(page)
        XCTAssertFalse(board.answers.generating)
        XCTAssertEqual(board.client.streams.count, 2)
        XCTAssertNotNil(board.memory.spoken(Utterance(speaker: .me, text: other), origin: .reading))
    }
}
