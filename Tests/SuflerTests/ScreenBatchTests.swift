import XCTest

@testable import Sufler

final class ScreenBatchTests: XCTestCase {
    let list = """
    Что такое равноденствие? Сколько раз оно бывает
    в течение года?
    В чём отличие планеты от звезды?
    Что означают понятия экватор и меридиан
    """

    func testListAnswersWithoutSpeechAndKeepsWrappedPromptTogether() throws {
        var memory = ScreenMemory()
        XCTAssertNil(memory.update(ScreenPage(text: "")))
        let page = ScreenPage(text: """
        Главная Вставка Разметка страницы
        АОБОКА? ААББВВГГД
        Обычный 1 Без инте... Заголово...
        """ + "\n" + list)
        let input = try XCTUnwrap(memory.update(page))
        let items = try XCTUnwrap(input.screen?.tasks)
        XCTAssertEqual(items.count, 3)
        XCTAssertEqual(items.map(\.number), [1, 2, 3])
        XCTAssertEqual(items.first?.text, "Что такое равноденствие? Сколько раз оно бывает в течение года?")
        XCTAssertTrue(items.last?.text.hasPrefix("Что означают") == true)
        XCTAssertNil(memory.update(page))
        for (command, number) in [("Ответьте на третий вопрос.", 3), ("Окей, второй вопрос.", 2), ("Так, и первый вопрос.", 1),
                                  ("Следующий вопрос", 2), ("Ну и третий вопрос.", 3)] {
            XCTAssertTrue(ScreenPage.isListCommand(command))
            let turn = memory.spoken(Utterance(speaker: .me, text: command), origin: .reading)
            XCTAssertEqual(turn?.screen?.selection, items[number - 1].text)
        }
    }

    func testUnchangedQuestionsNotResentOnEditingAndReappearance() throws {
        var memory = ScreenMemory()
        func scheduled(_ text: String) -> [ScreenTask] {
            memory.update(ScreenPage(text: text))?.screen?.tasks ?? []
        }
        let first = "1. Какова сумма 15 и 13?"
        let second = "2. Какова разность 14 и 8?"
        let full = first + "\n" + second
        XCTAssertEqual(scheduled(first).count, 1)
        XCTAssertEqual(scheduled(full).map(\.number), [2])
        XCTAssertEqual(scheduled(full + "|"), [])
        let edit = full.replacingOccurrences(of: "14", with: "17")
        XCTAssertEqual(scheduled(edit).map(\.number), [2])
        XCTAssertTrue(scheduled(edit).isEmpty)
        let changed = edit.replacingOccurrences(of: "Какова сумма", with: "Чему не равна сумма")
        XCTAssertEqual(scheduled(changed).map(\.number), [1])
        XCTAssertTrue(scheduled("").isEmpty)
        XCTAssertEqual(scheduled(full).count, 2)
        memory.pause()
        XCTAssertEqual(scheduled(full), [])
        memory.release(memory.visible)
        XCTAssertEqual(scheduled(full).count, 2)
    }

    func testFactsOptionsAndTopicHeadings() {
        XCTAssertEqual(ScreenPage.content("Вычислите |x|"), "Вычислите |x|")
        XCTAssertEqual(ScreenPage.content("Назовите город|"), "Назовите город")
        let options = ScreenPage(text: "Выберите верное определение.\n1. Сила\n2. Масса\n3. Работа")
        XCTAssertEqual(options.tasks.count, 1)
        XCTAssertTrue(ScreenPage(text: "1. Биология\n2. История науки").tasks.isEmpty)
        let changing = "Электричка проходит 235 км.\nСколько километров она пройдёт за два рейса?"
        XCTAssertNotEqual(ScreenPage(text: changing).tasks.first?.key,
                          ScreenPage(text: changing.replacingOccurrences(of: "235", with: "237")).tasks.first?.key)
    }

    func testBatchIDsSourcesAndPartialMarkers() throws {
        let page = ScreenPage(text: list)
        let tasks = Array(page.tasks.suffix(2))
        let prefs = Preferences()
        let index = MaterialIndex([Material(name: "Справочник", text: "У планеты есть орбита вокруг звезды.")])
        let batch = ScreenBatch(tasks, evidence: ScreenEvidence(text: list), prefs: prefs,
                                models: [], index: index, dialogue: [])
        let data = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(batch.prompt.text.utf8)) as? [String: Any])
        let now = try XCTUnwrap(data["Сейчас"] as? [String: Any])
        let answers = try XCTUnwrap(now["Пункты"] as? [[String: String]])
        XCTAssertEqual(answers.first?["id"], "1")
        XCTAssertEqual(answers.first?["задание"], tasks.first?.text)
        let start = "1|[1] Планета обращается вокруг звезды.\n2"
        XCTAssertEqual(batch.parts(start).count, 1)
        let raw = start + "|[Э,0] Это линии на карте."
        let parts = batch.parts(raw)
        XCTAssertEqual(batch.prompt.parse(try XCTUnwrap(parts[0]))?.1, ["Справочник"])
        XCTAssertEqual(batch.prompt.parse(try XCTUnwrap(parts[1]))?.0, "Это линии на карте.")
        XCTAssertNil(batch.parts("3|[0] Ответ вне диапазона.")[0])
        XCTAssertEqual(batch.parts("2. [0] Второй.\n1. [0] Первый.")[0], "[0] Первый.")
        XCTAssertNil(batch.prompt.parse("[skip]", final: true))
    }

    func testPreferencesKeepOldPositionAndIndependentScreenStyle() throws {
        var prefs = Preferences()
        prefs.overlay.x = 0.9
        prefs.overlay.y = 0.95
        prefs.overlay.size = 23
        let legacy = try JSONEncoder().encode(prefs)
        var saved = try JSONDecoder().decode(Preferences.self, from: legacy)
        XCTAssertEqual(saved.overlay, prefs.overlay)
        XCTAssertTrue(saved.screenOverlay.instant)
        XCTAssertLessThan(saved.screenOverlay.y, 0.1)
        saved.screenOverlay.x = 0.15
        saved.screenOverlay.size = 19
        saved.overlay.x = 0.7
        let newer = try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(saved))
        XCTAssertEqual(newer.overlay.size, 23)
        XCTAssertEqual(newer.screenOverlay.size, 19)
        XCTAssertEqual(newer.screenOverlay.x, 0.15)
    }

    func testAnUnrelatedAutomaticAnswerDoesNotTakeOverSpeechContext() {
        let voice = Hint(question: "Стоимость доставки?", body: "550 рублей.", origin: .remote)
        let slide = Hint(question: "Когда открытие?", body: "В ноябре.", origin: .screen)
        let call = Meeting(scenario: .sales, hints: [voice, slide])
        let line = Utterance(speaker: .other, text: "А если за город?")
        XCTAssertEqual(ReplyContext(line: line, meeting: call, screenFocus: slide.id).previous?.id, voice.id)
        let context = ReplyContext(line: line, meeting: call, screenFocus: slide.id, refersToScreen: true)
        XCTAssertEqual(context.previous?.id, slide.id)
    }

    func testImmediateExcerptNeedsItsOwnMatch() {
        let page = ScreenPage(text: "Когда открытие выставки Лазурь?\nКакой спутник у Земли?")
        let index = MaterialIndex([Material(name: "Выставка", text: "Открытие выставки Лазурь состоится 18 ноября.")])
        let batch = ScreenBatch(page.tasks, evidence: ScreenEvidence(text: page.text), prefs: Preferences(),
                                models: [], index: index, dialogue: [])
        XCTAssertTrue(batch.previews[0]?.text.contains("18 ноября") == true)
        XCTAssertNil(batch.previews[1])
    }
}
