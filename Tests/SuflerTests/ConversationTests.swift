import XCTest

@testable import Sufler

final class ConversationTests: XCTestCase {
    func testSpokenQuestionCanStartWithoutShowingAnUnconfirmedDraft() {
        func input(_ text: String) -> CallInput { CallInput(line: Utterance(speaker: .other, text: text)) }
        for question in ["Сколько ног у паука!", "Что входит в стоимость.", "Назовите основные этапы."] {
            XCTAssertTrue(input(question).canStartImmediately)
            XCTAssertFalse(input(question).explicit)
        }
        XCTAssertTrue(input("А он?").canStartImmediately)
        XCTAssertFalse(input("Сколько стоит").canStartImmediately)
        XCTAssertFalse(input("Когда мы начали работу, уже стемнело.").canStartImmediately)
        XCTAssertFalse(input("А для небольшой команды.").canStartImmediately)
    }

    func testHandsFreeGate() {
        var gate = QuestionGate()
        for text in [
            "А кто будет принимать решение?", "Сколько стоит внедрение", "Расскажите о своем опыте",
            "Подскажите, когда начало", "Можете привести пример", "Чем отличается одно от другого",
            "Что если мы захотим добавить людей",
        ] {
            XCTAssertTrue(gate.accept(Utterance(speaker: .other, text: text), mode: .normal), text)
            XCTAssertFalse(gate.accept(Utterance(speaker: .me, text: text), mode: .normal))
            XCTAssertFalse(gate.accept(Utterance(speaker: .other, text: text), mode: .normal))
        }
        for text in [
            "Я расскажу, как это работает", "Когда мы начали работу, уже стемнело.", "Спасибо",
            "Я хочу купить продукт.", "Меня слышно?",
        ] {
            XCTAssertFalse(QuestionGate.detect(text), text)
        }
        XCTAssertFalse(QuestionGate.detect("Опишите процедуру", .strict))
        XCTAssertTrue(QuestionGate.detect("Слишком дорого", .broad))
        XCTAssertFalse(QuestionGate.detect("Слишком дорого", .normal))
    }

    func testRankingAndSource() {
        let materials = [
            Material(name: "План", text: "Обучение команды проходит в четверг."),
            Material(name: "КП", text: "Базовый тариф составляет 1200 рублей за сотрудника."),
            Material(name: "Кант", text: "Категорический императив — принцип этики Канта."),
        ]
        let index = MaterialIndex(materials)
        let result = index.search("Сколько стоит подписка?")
        XCTAssertEqual(result.first?.source, "КП")
        XCTAssertEqual(index.search("В чём смысл категорического императива?").first?.source, "Кант")
        let prompt = Prompt(question: "тест", context: [], passages: result, prefs: Preferences())
        XCTAssertNil(prompt.parse("[1"))
        XCTAssertNil(prompt.parse("[skip]"))
        XCTAssertEqual(prompt.parse("[1] Ответ")?.1, ["КП"])
        XCTAssertEqual(prompt.parse("[1,0,К] Тезис")?.1, ["КП", "Общие знания", "Из разговора"])
        XCTAssertEqual(prompt.parse("[888] Неверно")?.1, ["Источник не подтверждён"])
    }

    func testHistory() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let vault = Vault(root: root)
        defer { try? FileManager.default.removeItem(at: root) }
        let call = Meeting(scenario: .study, transcript: [Utterance(speaker: .me, text: "Ответ")], hints: [.example])
        vault.write(call, file: call.path)
        vault.drain()
        let loaded = try XCTUnwrap(vault.read(Meeting.self, file: call.path))
        XCTAssertEqual(loaded.hints, call.hints)
        XCTAssertEqual(loaded.transcript, call.transcript)
        XCTAssertTrue(loaded.exported.contains("План пилота"))
        try vault.delete(call.path)
        XCTAssertNil(try vault.read(Meeting.self, file: call.path))
    }

    @MainActor func testLiveSubscription() async throws {
        guard ProcessInfo.processInfo.environment["SUFLER_LIVE_TEST"] == "1" else {
            throw XCTSkip("Opt-in ChatGPT test")
        }
        let client = CodexClient()
        defer { client.close() }
        let choices = try await client.connect()
        let model = try XCTUnwrap(choices.first(where: { $0.id == "gpt-6-luna" }) ?? choices.first)
        let question = "Чем категорический императив Канта отличается от утилитаризма?"
        var prefs = Preferences()
        prefs.scenario = .study
        let prompt = Prompt(question: question, context: [], passages: [], prefs: prefs)
        let start = Date()
        var chunks = 0
        let result = try await client.respond(prompt, model: model.id, fast: false) { part in
            if prompt.parse(part) != nil {
                if chunks == 0 { print("First readable chunk", Date().timeIntervalSince(start)) }
                chunks += 1
            }
        }
        print("Time", Date().timeIntervalSince(start), "chunks", chunks, result)
        XCTAssertGreaterThan(chunks, 1)
        XCTAssertEqual(prompt.parse(result)?.1, ["Общие знания"])
        XCTAssertTrue(result.count > 30)
    }
}
