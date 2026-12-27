import XCTest
@testable import Sufler

final class ScreenLogicTests: XCTestCase {
    let list = """
    1. Основные этапы развития философии.
    2. Философия Древнего Китая.
    3. Философия Древней Индии.
    4. Основные направления античной философии.
    """

    func testReadingCueRequiresLocalIntent() {
        let start = Date()
        var cue = ReadingCue()
        func hear(_ text: String, _ seconds: Double = 0, _ who: Speaker = .me, list: Bool = false) -> String? {
            cue.receive(Utterance(at: start.addingTimeInterval(seconds), speaker: who, text: text), list: list)
        }
        XCTAssertNil(hear("В чём смысл жизни?"))
        XCTAssertNil(hear("Это и так вопрос спорный."))
        XCTAssertEqual(hear("Так, вопрос: что такое время?"), "что такое время?")
        XCTAssertNil(hear("Так, вопрос."))
        XCTAssertNil(hear("Этот вопрос не должен сбрасывать активацию", 1, .other))
        XCTAssertEqual(hear("Сравните эти понятия.", 2), "Сравните эти понятия.")
        XCTAssertNil(hear("Какие понятия?", 3))
        XCTAssertNil(hear("Так.", 4))
        XCTAssertNil(hear("Вопрос.", 5))
        XCTAssertEqual(hear("Зачем нужны доказательства?", 7), "Зачем нужны доказательства?")
        XCTAssertNil(hear("Следующий вопрос.", 8))
        XCTAssertNil(hear("Идём дальше?", 20))
        XCTAssertNil(hear("Второй.", 21))
        XCTAssertEqual(hear("Так, второй вопрос.", 22, list: true), "Так, второй вопрос.")
        XCTAssertNil(hear("Первый раз слышу.", 23, list: true))
    }

    func testOptionsAndLists() throws {
        var memory = ScreenMemory()
        XCTAssertNil(memory.update(ScreenPage(text: list)))
        XCTAssertTrue(memory.hasList)
        func selected(_ t: String) -> String? {
            memory.spoken(Utterance(speaker: .other, text: t), origin: .remote)?.screen?.selection
        }
        XCTAssertEqual(selected("Ответьте на третий вопрос."), "Философия Древней Индии.")
        XCTAssertEqual(selected("А теперь следующий."), "Основные направления античной философии.")
        XCTAssertEqual(selected("Второй"), "Философия Древнего Китая.")
        XCTAssertNil(selected("В прошлом году продали два билета."))
        let options = ScreenPage(text: "Кто написал «Критику чистого разума»?\n1. Гегель\n2. Кант\n3. Аристотель")
        XCTAssertTrue(options.list.isEmpty)
        XCTAssertNotNil(memory.update(options))
        XCTAssertNotNil(ScreenPage(text: "Вопрос №2\nОбоснуйте ответ без примеров").question)
        XCTAssertNil(ScreenPage(text: "Обзор курса\nИстория идей\nМодуль 3").question)
    }

    func testSilenceDuplicatesAndCorrection() throws {
        let page = ScreenPage(text: "Какова сумма платежа за 15 дней?")
        var memory = ScreenMemory()
        let input = try XCTUnwrap(memory.update(page))
        XCTAssertEqual(input.origin, .screen)
        XCTAssertNil(memory.update(page))
        XCTAssertNil(memory.update(ScreenPage(text: "  Какова СУММА платежа\nза 15 дней?")))
        XCTAssertNil(memory.spoken(Utterance(speaker: .other, text: "Какова сумма платежа за 15 дней."), origin: .remote))
        XCTAssertNotNil(memory.spoken(Utterance(speaker: .other, text: "Какова сумма платежа за 16 дней?"), origin: .remote))
        XCTAssertNotNil(memory.spoken(Utterance(speaker: .other, text: "Сделайте скидку."), origin: .remote))
        memory.pause()
        XCTAssertNil(memory.current)
        XCTAssertNil(memory.previous)
        XCTAssertNil(memory.update(page))
        XCTAssertNotNil(memory.update(ScreenPage(text: "Какова сумма платежа за 10 дней?")))
        let repeated = Utterance(at: Date().addingTimeInterval(22), speaker: .other,
                                 text: "Какова сумма платежа за 10 дней?")
        XCTAssertNotNil(memory.spoken(repeated, origin: .remote))
        var reverse = ScreenMemory()
        XCTAssertNotNil(reverse.spoken(Utterance(speaker: .other, text: page.text), origin: .remote))
        XCTAssertNil(reverse.update(page))
    }

    func testImageContextAndNoImageInHistory() throws {
        var memory = ScreenMemory()
        let first = Data("private-picture-number-one".utf8)
        let second = Data("private-picture-number-two".utf8)
        let start = Date()
        let text = ScreenPage(text: "Что такое инвестиции?", image: first, captured: start)
        let plain = try XCTUnwrap(memory.update(text))
        XCTAssertTrue(plain.screen?.images.isEmpty == true)
        let visual = try XCTUnwrap(memory.update(ScreenPage(text: "Какой график отражает спрос?", image: second,
                                                           captured: start.addingTimeInterval(1))))
        XCTAssertEqual(visual.screen?.images, [second])
        let compare = Utterance(at: start.addingTimeInterval(2), speaker: .other, text: "Чем отличается от предыдущего?")
        let context = try XCTUnwrap(memory.spoken(compare, origin: .remote)?.screen)
        XCTAssertEqual(context.images, [first, second])
        let prompt = Prompt(question: compare.text, context: [], passages: [], prefs: Preferences(), screen: context)
        XCTAssertFalse(prompt.text.contains(first.base64EncodedString()))
        XCTAssertEqual(prompt.parse("[+Э,0] Новая кривая")?.1, ["Данные экрана", "Общие знания"])
        memory.expire(at: start.addingTimeInterval(30))
        XCTAssertNil(memory.previous)
        XCTAssertEqual(memory.spoken(compare, origin: .remote)?.screen?.images, [second])
        let m = Meeting(scenario: .study, hints: [Hint(question: visual.line.text, body: "Ответ", origin: .screen)])
        let data = try JSONEncoder().encode(m)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains(second.base64EncodedString()))
        XCTAssertTrue(m.exported.contains("С экрана"))
    }

    func testSelectionCoordinates() {
        let size = CGSize(width: 600, height: 300)
        XCTAssertEqual(VideoRegion.drag(from: CGPoint(x: 450, y: 150), to: .zero, in: size),
                       CGRect(x: 0, y: 0, width: 0.75, height: 0.5))
        XCTAssertEqual(VideoRegion.drag(from: .zero, to: CGPoint(x: 1000, y: 500), in: size), VideoRegion.whole)
        XCTAssertNil(VideoRegion.drag(from: .zero, to: CGPoint(x: 10, y: 10), in: size))
    }

    func testVisualModelChoice() {
        let terra = ModelChoice(id: "gpt-6.1-terra", name: "Terra", fastTier: "priority")
        let astra = ModelChoice(id: "gpt-6.3-astra", name: "Astra", fastTier: "priority")
        let image = Data([1, 2])
        var input = CallInput(line: Utterance(speaker: .other, text: "Что на графике?"),
                              screen: ScreenEvidence(text: "План", images: [image]))
        XCTAssertEqual(input.model(preferred: terra.id, choices: [terra, astra]), terra.id)
        input.screen?.text = "x² + 3 = 7"
        XCTAssertEqual(input.model(preferred: terra.id, choices: [terra, astra]), astra.id)
        XCTAssertEqual(input.model(preferred: terra.id, choices: [terra]), terra.id)
        input.screen?.text = "Два слайда"
        input.screen?.images = [image, image]
        XCTAssertEqual(input.model(preferred: terra.id, choices: [terra, astra]), astra.id)
    }

    func testChangingConferenceChromeAndListAfterPause() {
        var memory = ScreenMemory()
        let task = "Цена 7,5 рублей за штуку.\nСколько стоят 5 штук?"
        XCTAssertNotNil(memory.update(ScreenPage(text: "Запись 00:25\n" + task + "\nУчастники (3)")))
        XCTAssertNil(memory.update(ScreenPage(text: "Запись 00:26\n" + task + "\nУчастники (4)")))
        XCTAssertNotNil(memory.update(ScreenPage(text: "Цена 75 рублей за штуку.\nСколько стоят 5 штук?")))
        XCTAssertNotNil(memory.update(ScreenPage(text: "Дано время 15:06.\nСколько осталось до 16:00?")))
        XCTAssertNotNil(memory.update(ScreenPage(text: "Дано время 15:07.\nСколько осталось до 16:00?")))
        let separated = ScreenPage(text: "1.\nНазовите автора.\n2.\nУкажите дату.")
        XCTAssertEqual(memory.update(separated)?.screen?.tasks.map(\.number), [1, 2])
        let first = memory.spoken(Utterance(speaker: .me, text: "Первый"), origin: .reading)
        XCTAssertEqual(first?.screen?.selection, "Назовите автора.")
        memory.pause()
        XCTAssertNil(memory.update(separated))
        let next = memory.spoken(Utterance(speaker: .other, text: "Следующий"), origin: .remote)
        XCTAssertEqual(next?.screen?.selection, "Укажите дату.")
    }
}

extension ScreenLogicTests {
    func testWrappedQuestionSurvivesHistoryAndSpokenDeduplication() throws {
        var memory = ScreenMemory()
        let expected = "Какой океан самый большой на Земле?"
        let page = ScreenPage(text: "Запись 02:10\nГеография\nКакой океан самый\nбольшой на Земле?\nУчастники (3)")
        let input = try XCTUnwrap(memory.update(page))
        XCTAssertEqual(input.line.text, expected)
        XCTAssertNil(memory.spoken(Utterance(speaker: .other, text: expected), origin: .remote))
        XCTAssertEqual(ScreenPage(text: "Сколько стоит\n1\nмесяц подписки?").question,
                       "Сколько стоит 1 месяц подписки?")
        XCTAssertEqual(ScreenPage(text: "Вопрос №2\nВ чём различие между\nматерией и сознанием?").question,
                       "В чём различие между материей и сознанием?")
        XCTAssertEqual(ScreenPage(text: "Объясните различие\nмежду опытом и знанием.").question,
                       "Объясните различие между опытом и знанием.")
        XCTAssertEqual(ScreenPage(text: "География\nкакая столица\nу Испании?").question, "какая столица у Испании?")
        XCTAssertEqual(ScreenPage(text: "Кто\nВы?").question, "Кто Вы?")
        XCTAssertEqual(ScreenPage(text: "Доклад окончен.\nКто\nправ?").question, "Кто прав?")
        XCTAssertEqual(ScreenPage(text: "Что такое\nИИ?\n1. Ответ А\n2. Ответ Б").question, "Что такое ИИ?")
        let history = Meeting(scenario: .study, hints: [Hint(question: input.line.text, body: "Тихий.")])
        let saved = try JSONDecoder().decode(Meeting.self, from: JSONEncoder().encode(history))
        XCTAssertTrue(saved.exported.contains(expected))
    }

    func testWrappedListItemsAndOptionsStaySeparate() throws {
        let page = ScreenPage(text: "1. В чём\nсмысл жизни?\n2. Почему\nнебо голубое?")
        XCTAssertNil(page.question)
        XCTAssertEqual(page.list.map(\.text), ["В чём смысл жизни?", "Почему небо голубое?"])
        let plain = ScreenPage(text: "Почему вода\nзамерзает?\nГде находится\nЮжный полюс?")
        XCTAssertNil(plain.question)
        XCTAssertEqual(plain.list.map(\.text), ["Почему вода замерзает?", "Где находится Южный полюс?"])
        let numbered = ScreenPage(text: "1. Какая из планет\nближе к Солнцу?\nА) Венера\nБ) Меркурий")
        XCTAssertEqual(numbered.question, "1. Какая из планет ближе к Солнцу?")
        XCTAssertEqual(ScreenPage(text: "Задание 3\nНазовите автора этой книги").question, "Назовите автора этой книги")
        XCTAssertNil(ScreenPage(text: "Тема лекции\nИстория развития\nкомпании").question)
    }
}

extension ScreenLogicTests {
    func testPeripheralBadgesDoNotDropConditionsOrOptions() {
        let prompt = CGRect(x: 130, y: 180, width: 280, height: 25)
        let badge = CGRect(x: 680, y: 18, width: 110, height: 11)
        let size = CGSize(width: 840, height: 420)
        let question = "Сколько заплатим за весь заказ?"
        for text in ["15 штук по 25 рублей", "Скидка 20%", "б) Пятьсот", "Назовите город",
                     "Что делать?", "x = 3", "Всего 10."] {
            let rows = SlideReader.excludingBadges([(question, prompt),(text, badge)], size: size)
            XCTAssertEqual(rows.map(\.0), [question, text])
        }
        let rows = SlideReader.excludingBadges([(question, prompt),("Олег Петров", badge)], size: size)
        XCTAssertEqual(rows.map(\.0), [question])
    }
}
