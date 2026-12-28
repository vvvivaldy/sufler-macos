import AppKit
import XCTest

@testable import Sufler

final class CallRegressionTests: XCTestCase {
    let list = """
        1) Объясните механизм солнечного затмения.
        2) Что такое магнитное поле?
        3) Какие планеты имеют кольца?
        """

    func testSpokenTopicTakesPriorityOverRelativeNavigation() throws {
        var memory = ScreenMemory()
        let tasks = try XCTUnwrap(memory.update(ScreenPage(text: list))?.screen?.tasks)
        func ask(_ text: String) -> CallInput? {
            memory.spoken(Utterance(speaker: .other, text: text), origin: .remote)
        }
        let question = try XCTUnwrap(ask("Теперь следующее задание, смотрите, механизм солнечного затмения"))
        XCTAssertEqual(question.searchText, tasks[0].text)
        XCTAssertEqual(question.screen?.selection, tasks[0].text)
        XCTAssertTrue(question.screen?.isReferenced == true)
        XCTAssertEqual(ask("Следующий вопрос")?.screen?.selection, tasks[1].text)
        XCTAssertNil(ask("Следующая тема — законы Ньютона.")?.screen?.selection)
        XCTAssertNil(ask("Вопрос о цене двух книг за 3 дня")?.screen?.selection)
        XCTAssertEqual(ask("Предыдущий вопрос")?.screen?.selection, tasks[0].text)
        XCTAssertEqual(ask("Задание номер 3")?.screen?.selection, tasks[2].text)
    }

    func testFastPathPreservesTypingDelay() {
        XCTAssertTrue(ScreenPage(text: list).completeList)
        XCTAssertFalse(ScreenPage(text: String(list.dropLast())).completeList)
        XCTAssertFalse(ScreenPage(text: "Сколько стоит билет?").completeList)
        XCTAssertFalse(ScreenPage(text: "1. Заголовок\n2. Как?").completeList)
    }

    func testMenuAndNotificationsLeaveStableSlideAndFocusAlone() throws {
        var memory = ScreenMemory()
        let tasks = try XCTUnwrap(memory.update(ScreenPage(text: list))?.screen?.tasks)
        memory.focus(tasks[1])
        for overlay in [
            "Микрофон Вкл.\nГоворите", "Камера Выкл.", "Нажмите ПРОБЕЛ,\nчтобы включить",
            "Подождите...", "Проверка сети и устройств\nСкопировать ссылку\nНастройки",
        ] {
            let covered = list.replacingOccurrences(of: "поле", with: "п\n" + overlay + "\nле")
            XCTAssertNil(memory.update(ScreenPage(text: covered)))
            XCTAssertEqual(memory.visible, tasks)
            XCTAssertEqual(memory.current?.text, list)
            XCTAssertNil(memory.update(ScreenPage(text: list)))
        }
        let turn = memory.spoken(Utterance(speaker: .other, text: "Следующий"), origin: .remote)
        XCTAssertEqual(turn?.screen?.selection, tasks[2].text)
        let edited = list.replacingOccurrences(of: "планеты имеют", with: "планеты не имеют")
        XCTAssertEqual(memory.update(ScreenPage(text: edited))?.screen?.tasks.map(\.number), [3])
        XCTAssertNotNil(memory.update(ScreenPage(text: "Почему камера выключена и как включить микрофон?")))
        XCTAssertNil(memory.update(ScreenPage(text: "")))
        XCTAssertTrue(memory.visible.isEmpty)
    }

    func testRecoverMissingPhysicalRowWithLocalVision() throws {
        let surface = try XCTUnwrap(
            CGContext(
                data: nil, width: 560, height: 330, bitsPerComponent: 8,
                bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        surface.setFillColor(CGColor(gray: 1, alpha: 1))
        surface.fill(CGRect(x: 0, y: 0, width: 560, height: 330))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: surface, flipped: false)
        ("методы" as NSString).draw(
            at: CGPoint(x: 48, y: 134),
            withAttributes: [.font: NSFont.boldSystemFont(ofSize: 33), .foregroundColor: NSColor.black])
        NSGraphicsContext.restoreGraphicsState()
        let rows: [(String, CGRect)] = [
            ("Вопрос 3", CGRect(x: 50, y: 265, width: 178, height: 34)),
            ("Научные", CGRect(x: 50, y: 200, width: 190, height: 30)),
            ("познания мира", CGRect(x: 50, y: 80, width: 255, height: 30)),
        ]
        let restored = SlideReader.restoreHeading(rows, frame: try XCTUnwrap(surface.makeImage()))
        let page = ScreenPage(text: restored.map(\.0).joined(separator: "\n"))
        XCTAssertEqual(page.question?.normalized, "научные методы познания мира")
        var memory = ScreenMemory()
        XCTAssertNotNil(memory.update(page))
        XCTAssertNil(memory.update(ScreenPage(text: "Научные\nметоды\nпознания мира")))
        XCTAssertEqual(memory.visible.first?.text, page.question)
        XCTAssertNil(memory.update(page))
        XCTAssertNotNil(memory.update(ScreenPage(text: "Вопрос 3\nНаучные\nметоды\nанализа данных")))
    }

    func testResidualSpeechCanArriveInEitherOrder() {
        let start = Date()
        for localFirst in [true, false] {
            let local = Utterance(at: start, speaker: .me, text: "Обсудим это завтра.")
            let remote = Utterance(at: start.addingTimeInterval(0.23), speaker: .other, text: local.text)
            var transcript: [Utterance] = []
            for line in (localFirst ? [local, remote] : [remote, local]) {
                _ = QuestionGate.record(line, in: &transcript)
            }
            XCTAssertEqual(transcript, [remote])
        }
        let remote = Utterance(at: start, speaker: .other, text: "Хорошо, теперь мы можем обсудить план поездки.")
        XCTAssertTrue(QuestionGate.echo("Теперь мы можем обсудить план поездки это...", previous: [remote], at: start))
        for text in [
            "Хорошо, теперь мы не можем обсудить план поездки.",
            "Хорошо, теперь мы можем обсудить план поездки в пятницу.",
            "Мы можем обсудить поездку за 8 дней.", "Так, вопрос. Теперь мы можем обсудить план поездки?",
        ] {
            XCTAssertFalse(QuestionGate.echo(text, previous: [remote], at: start))
        }
        XCTAssertFalse(QuestionGate.echo(remote.text, previous: [remote], at: start.addingTimeInterval(5)))
        let yes = Utterance(at: start, speaker: .other, text: "Да.")
        XCTAssertFalse(QuestionGate.echo(yes.text, previous: [yes], at: start))
    }

    func testLongEchoRequiresTwoMatchingRunsAndRejectsAnAddedReply() {
        let local = Utterance(
            speaker: .me,
            text:
                "Мы сделали заказ по почте и теперь ждем данные о том когда будет готов наш проект там может остаться пара строк"
        )
        let remote = Utterance(
            at: local.at.addingTimeInterval(2.4), speaker: .other,
            text:
                "Утром мы сделали заказ по почте и теперь ждем сообщение с расчетами когда будет готов наш проект для сдачи"
        )
        var meeting = Meeting(scenario: .study)
        XCTAssertTrue(meeting.record(local))
        XCTAssertTrue(meeting.record(remote))
        XCTAssertEqual(meeting.transcript, [remote])
        XCTAssertTrue(
            meeting.record(
                Utterance(
                    at: local.at, speaker: .me,
                    text: local.text + " потому что я собираюсь внести важные исправления")))
        XCTAssertEqual(meeting.transcript.count, 2)
    }

    func testNameAtRollCallIsNotAnAnswerOrAStopWord() {
        let start = Date()
        var gate = QuestionGate()
        func accept(_ text: String, _ seconds: Double) -> Bool {
            gate.accept(Utterance(at: start.addingTimeInterval(seconds), speaker: .other, text: text), mode: .normal)
        }
        _ = accept("Сейчас пойдём по списку.", 0)
        _ = accept("Следующая у нас Ирина.", 2)
        XCTAssertFalse(accept("Ирина.", 7))
        XCTAssertTrue(accept("Кант?", 8))
        XCTAssertTrue(accept("Ирина, что такое категорический императив?", 10))
        XCTAssertTrue(accept("Ирина?", 47))
        let prompt = Prompt(question: "Ирина.", context: [], passages: [], prefs: Preferences())
        XCTAssertNil(prompt.parse("[0] Да, я з"))
        XCTAssertNil(prompt.parse("[0] Да, я здесь.", final: true))
        XCTAssertNotNil(prompt.parse("[0] Это имя греческого происхождения.", final: true))
    }

    func testSharedVocabularyDoesNotJustifyAnUnrelatedPreview() {
        let task = "Объясните влияние приливов на развитие прибрежной экосистемы"
        let weak = Passage(source: "A", text: "Влияние образования на развитие личности.", relevant: true)
        let strong = Passage(
            source: "B", text: "Влияние приливов на развитие прибрежной экосистемы заметно весной.", relevant: true)
        XCTAssertNil(weak.excerpt(for: task))
        XCTAssertEqual(strong.excerpt(for: task), strong)
    }
}
