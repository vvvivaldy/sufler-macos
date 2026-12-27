import XCTest
@testable import Sufler

final class ReadingTests: XCTestCase {
    func testBacklogAndStreaming() {
        var feed = ReadingFeed()
        var first = Hint(question: "Первый", body: "Раз два")
        feed.update([first], instant: false)
        XCTAssertEqual(feed.prefix, "Раз")
        first.body += " три\n• Ещё один"
        feed.update([first], instant: false)
        let next = Hint(question: "Второй", body: "Новый ответ")
        feed.update([first, next], instant: false)
        XCTAssertEqual(feed.active?.question, first.question)
        XCTAssertEqual(feed.delay(at: 240), 0.25)
        for _ in 0..<4 { feed.step() }
        XCTAssertEqual(feed.active, first)
        XCTAssertGreaterThan(feed.delay(at: 480), 1)
        feed.step()
        XCTAssertEqual(feed.active?.body, "Новый")
        feed.finish()
        XCTAssertEqual(feed.active, next)
        XCTAssertEqual(feed.items.first, first)
        feed.update([first], instant: false)
        XCTAssertEqual(feed.active, first)
        feed.update([], instant: false)
        XCTAssertNil(feed.active)
    }

    func testOldSettings() throws {
        let json = #"{"size":17,"width":620,"x":0.4,"y":0.2,"opacity":0.8,"hideDelay":15,"showQuestion":true}"#
        var style = try JSONDecoder().decode(OverlaySettings.self, from: Data(json.utf8))
        XCTAssertEqual(style.width, 620)
        XCTAssertEqual(style.wordsPerMinute, 240)
        style.wordsPerMinute = 135
        style.height = 330
        style.instant = true
        XCTAssertEqual(try JSONDecoder().decode(OverlaySettings.self, from: JSONEncoder().encode(style)), style)
    }
}

extension ReadingTests {
    @MainActor func testCompletedAndStreamingHintsStaySeparate() {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = SessionStore(vault: Vault(root: root), present: false)
        defer { store.finishQuit() }
        store.meeting = Meeting(scenario: .study, hints: [.example])
        store.current = .example
        XCTAssertEqual(store.sessionHints, [.example])
        store.current = .followUp
        XCTAssertEqual(store.sessionHints, [.example, .followUp])
        store.current = nil
        XCTAssertEqual(store.sessionHints, [.example])
    }
}

extension ReadingTests {
    func testReadingGapStartsAtLastWordNotNextQuestion() {
        var feed = ReadingFeed()
        let first = Hint(question: "Первый", body: "Рим.")
        let next = Hint(question: "Второй", body: "Тихий океан.")
        feed.update([first], instant: false, now: 3)
        feed.update([first, next], instant: false, now: 3.2)
        XCTAssertEqual(feed.delay(at: 240, now: 3.2), 0.9, accuracy: 0.001)
        XCTAssertEqual(feed.delay(at: 240, now: 8), 0)
        feed.step(now: 8)
        XCTAssertEqual(feed.active?.body, "Тихий")
        XCTAssertEqual(feed.delay(at: 240, now: 8), 0.25)
    }

    func testStreamingCompletesTheCurrentWordWithoutRushingTheNext() {
        var feed = ReadingFeed()
        var hint = Hint(question: "Какая планета?", body: "Мер")
        feed.update([hint], instant: false)
        hint.body += "курий — первая планета."
        feed.update([hint], instant: false)
        XCTAssertEqual(feed.prefix, "Меркурий")
        XCTAssertTrue(feed.hasWords)
        feed.step()
        XCTAssertEqual(feed.prefix, "Меркурий —")
    }
}
