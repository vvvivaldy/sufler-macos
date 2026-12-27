import AppKit
import XCTest

@testable import Sufler

final class GuidanceTests: XCTestCase {
    func testCurrentTurnIsDistinctFromPastDialogue() throws {
        let earlier = Utterance(speaker: .other, text: "Сколько ног у паука!")
        let call = Meeting(scenario: .study, transcript: [earlier],
                           hints: [Hint(question: earlier.text, body: "Восемь.")])
        for origin in [QuestionOrigin.rewind, .remote, .reading, .screen] {
            let line = Utterance(speaker: .other, text: "А теперь другой вопрос. Какая планета ближе к Солнцу?")
            let memory = ReplyContext(line: line, meeting: call)
            let prompt = Prompt(question: line.text, context: memory.dialogue, passages: [], prefs: Preferences(),
                                memory: memory, origin: origin)
            let object = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(prompt.text.utf8)) as? [String: Any])
            let target = try XCTUnwrap(object["Сейчас"] as? [String: String])
            let context = try XCTUnwrap(object["Контекст"] as? [String: Any])
            XCTAssertEqual(target["Текст"], line.text)
            XCTAssertEqual(target["Повод"] == "Из паузы", origin == .rewind)
            XCTAssertFalse(target.values.contains(where: { $0.contains(earlier.text) }))
            XCTAssertTrue((context["Ранее в разговоре"] as? String)?.contains(earlier.text) == true)
            XCTAssertFalse((context["Ранее в разговоре"] as? String)?.contains(line.text) == true)
            let before = try XCTUnwrap(prompt.text.range(of: earlier.text, options: .backwards))
            let now = try XCTUnwrap(prompt.text.range(of: line.text))
            XCTAssertLessThan(before.upperBound, now.lowerBound)
        }
    }

    /// A recovered question may revisit an earlier topic after an unrelated answer.
    /// The next recovered request can be a genuine elliptical follow-up.
    @MainActor func testLiveRewindChangesTopic() async throws {
        guard ProcessInfo.processInfo.environment["SUFLER_LIVE_CUES"] == "1" else {
            throw XCTSkip("Opt-in synthetic rewind with a topic switch, uses ChatGPT quota")
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = SessionStore(vault: Vault(root: root), present: false)
        defer { store.finishQuit(); try? FileManager.default.removeItem(at: root) }
        store.prefs.scenario = .study
        store.prefs.model = "gpt-6.1-terra"
        store.prefs.fast = true
        await store.connect()
        try await store.client.preflight(model: store.prefs.model)
        store.beginMeeting()
        let planet = "Какая планета находится ближе всего к Солнцу?"
        let prior = [
            Hint(question: planet, body: "Меркурий."),
            Hint(question: "А какая планета идёт сразу после неё?", body: "Венера.", topic: planet),
            Hint(question: "Как называется столица Италии?", body: "Рим.", origin: .rewind),
            Hint(question: "Какой океан самый большой на Земле?", body: "Тихий океан.", origin: .screen),
            Hint(question: "Сколько ног у паука!", body: "Восемь ног. У паука четыре пары ходильных ног.")
        ]
        store.meeting?.transcript = prior.filter { $0.origin != .screen }.map { Utterance(speaker: .other, text: $0.question) }
        store.meeting?.hints = prior
        for (i, pair) in [(planet, "меркур"), ("А какая идёт сразу после неё?", "венер")].enumerated() {
            store.togglePause()
            store.togglePause(rewind: true)
            let expected = prior.count + i + 1
            store.receive(.recovered([Utterance(speaker: .other, text: pair.0)]))
            for _ in 0..<250 {
                if store.meeting?.hints.count == expected { break }
                try await Task.sleep(nanoseconds: 100_000_000)
            }
            let hint = try XCTUnwrap(store.meeting?.hints.last)
            print("Rewind", pair.0, hint.body, "first words", store.firstWords ?? -1)
            XCTAssertEqual(store.meeting?.hints.count, expected)
            XCTAssertEqual(hint.question, pair.0)
            XCTAssertEqual(hint.origin, .rewind)
            XCTAssertNil(hint.problem)
            XCTAssertTrue(hint.body.normalized.contains(pair.1))
            XCTAssertFalse(hint.body.normalized.contains("паук"))
        }
    }

    private func graph() throws -> Data {
        let c = try XCTUnwrap(CGContext(data: nil, width: 800, height: 480, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        c.setFillColor(NSColor.white.cgColor)
        c.fill(CGRect(x: 0, y: 0, width: 800, height: 480))
        for (i, color) in [NSColor.red, .blue, .green, .orange].enumerated() {
            c.setFillColor(color.cgColor)
            c.fill(CGRect(x: 110 + 150 * i, y: 60, width: 90, height: [280, 110, 340, 220][i]))
        }
        let frame = try XCTUnwrap(c.makeImage())
        return try XCTUnwrap(SlideReader.jpeg(frame))
    }

    /// The image is generated in memory. No real window, meeting, history or document is sent.
    @MainActor func testLiveChart() async throws {
        guard ProcessInfo.processInfo.environment["SUFLER_LIVE_CHART"] == "1" else {
            throw XCTSkip("Opt-in comparison on an artificial chart, uses ChatGPT quota")
        }
        let client = CodexClient()
        defer { client.close() }
        let list = try await client.connect()
        let question = "Какие цвета у самого высокого и самого низкого столбцов на диаграмме? Назовите в этом порядке."
        var memory = ScreenMemory()
        let page = ScreenPage(text: question, image: try graph())
        let turn = try XCTUnwrap(memory.update(page))
        let prompt = Prompt(question: turn.line.text, context: [], passages: [], prefs: Preferences(),
                            origin: turn.origin, screen: turn.screen)
        XCTAssertEqual(prompt.images.count, 1)
        let fast = ProcessInfo.processInfo.environment["SUFLER_CHART_FAST"] == "1"
        for name in ["gpt-6.1-terra", "gpt-6.3-astra"] {
            guard let choice = list.first(where: { $0.id == name }) else { continue }
            try await client.preflight(model: name)
            let start = Date()
            var first: Double?
            let raw = try await client.respond(prompt, model: name, fast: fast && choice.fastTier != nil) { value in
                if first == nil && prompt.parse(value) != nil { first = -start.timeIntervalSinceNow }
            }
            print("Graph", name, "fast", fast, "first", first ?? -1, "total", -start.timeIntervalSinceNow, raw)
            let text = try XCTUnwrap(prompt.parse(raw, final: true)?.0.normalized)
            let highest = try XCTUnwrap(text.range(of: "зелен"))
            let lowest = try XCTUnwrap(text.range(of: "син"))
            XCTAssertLessThan(highest.lowerBound, lowest.lowerBound)
            XCTAssertNotNil(first)
        }
    }

    @MainActor func testLiveReadingAndPause() async throws {
        guard ProcessInfo.processInfo.environment["SUFLER_LIVE_CUES"] == "1" else {
            throw XCTSkip("Opt-in synthetic session, uses ChatGPT quota")
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = SessionStore(vault: Vault(root: root), present: false)
        defer { store.finishQuit(); try? FileManager.default.removeItem(at: root) }
        store.prefs.model = "gpt-6.1-terra"
        await store.connect()
        try await store.client.preflight(model: store.prefs.model)
        store.beginMeeting()
        func response(_ n: Int) async throws -> Hint {
            for _ in 0..<300 {
                if let call = store.meeting, call.hints.count >= n {
                    let answer = call.hints[n-1]
                    print("Answer", n, answer.body, answer.sourceLabel, store.firstWords ?? -1)
                    XCTAssertNil(answer.problem)
                    return answer
                }
                try await Task.sleep(nanoseconds: 100_000_000)
            }
            throw Issue("Не получен ответ №\(n).")
        }
        let page = ScreenPage(text: "Ставка 1000 рублей в час. Экономим 10 часов в месяц.\nКакова экономия за год?")
        store.receivePage(page)
        store.receive(.phrase(Utterance(speaker: .other, text: "Какова экономия за год?")))
        let first = try await response(1)
        XCTAssertTrue(first.body.contains("120"))
        XCTAssertEqual(first.origin, .screen)
        store.togglePause()
        store.receive(.phrase(Utterance(speaker: .other, text: "Кто пойдёт за кофе?")))
        store.receivePage(ScreenPage(text: "Есть ли сахар?"))
        try await Task.sleep(nanoseconds: 350_000_000)
        XCTAssertFalse(store.generating)
        XCTAssertEqual(store.meeting?.transcript.count, 1)
        store.togglePause()
        store.receivePage(page)
        store.receive(.phrase(Utterance(speaker: .me, text: "Так, вопрос.")))
        XCTAssertTrue(store.awaitingQuestion)
        store.receive(.phrase(Utterance(speaker: .me, text: "А если вдвое больше часов при той же ставке?")))
        let second = try await response(2)
        XCTAssertEqual(second.origin, .reading)
        XCTAssertTrue(second.body.contains("240"))
        store.receivePage(ScreenPage(text: "1. В чём суть стоицизма?\n2. Сколько будет 19 умножить на 7?\n3. Что такое логика?"))
        store.receive(.phrase(Utterance(speaker: .other, text: "А теперь второй.")))
        let selected = try XCTUnwrap(store.screen.selection.focus)
        _ = try await response(5)
        let answer = try XCTUnwrap(store.sessionHints.first { $0.id == selected })
        XCTAssertTrue(answer.body.contains("133"))
        XCTAssertTrue(answer.question.contains("19"))
        XCTAssertEqual(answer.screenNumber, 2)
        XCTAssertFalse(store.meeting?.exported.contains("кофе") ?? true)
        XCTAssertEqual(store.sessionHints.count, 5)
        XCTAssertEqual(store.sessionHints.suffix(3).map(\.origin), [.screen, .screen, .screen])
        store.receive(.phrase(Utterance(speaker: .me, text: "Окей, третий вопрос.")))
        XCTAssertEqual(store.screen.selectedTask?.number, 3)
        XCTAssertFalse(store.generating)
        XCTAssertFalse(store.screen.generating)
    }
}
