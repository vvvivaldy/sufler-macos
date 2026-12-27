import AVFoundation
import XCTest

@testable import Sufler

final class FollowUpTests: XCTestCase {
    func testMissingTopicTagAndTopicSwitch() {
        let root = "Назовите основные этапы процесса."
        let previous = Hint(question: "Что было упущено?",
                            body: "Мы пропустили тестирование. Анализ, проектирование, разработка, тестирование, запуск.",
                            topic: root)
        let call = Meeting(scenario: .study, hints: [previous])
        let line = Utterance(speaker: .other, text: "Теперь в обратном порядке.")
        let memory = ReplyContext(line: line, meeting: call)
        let answer = "Запуск, тестирование, разработка, проектирование, анализ."
        XCTAssertEqual(memory.topicForAnswer(answer, input: CallInput(line: line), marked: false), root)
        XCTAssertNil(memory.topicForAnswer("Экономия — 120 тысяч рублей.", input: CallInput(line: line), marked: false))
        XCTAssertNil(memory.topicForAnswer(answer, input: CallInput(line: line, origin: .screen), marked: true))
        let change = Utterance(speaker: .other, text: "Какие исследования подтверждают эффективность покрытия модульными тестами?")
        XCTAssertNil(memory.topicForAnswer(answer, input: CallInput(line: change), marked: false))
    }

    func testPunctuationLostBetweenTurns() {
        var gate = QuestionGate()
        let opening = Utterance(speaker: .other, text: "Какие этапы проекта вы знаете?")
        XCTAssertTrue(gate.accept(opening, mode: .normal))
        for text in ["А по порядку и вы пропустили какую-то.", "А прям по порядку назовите.",
                     "Вы один этап упустили.", "И дальше.", "Почему.", "А для небольшой команды.", "Можно подробнее.",
                     "Перевернём эту логику с конца к началу.", "Глазами финансового директора.", "На пальцах."] {
            let line = Utterance(speaker: .other, text: text)
            XCTAssertTrue(gate.accept(line, mode: .normal), text)
            XCTAssertFalse(gate.accept(line, mode: .normal), "Duplicate")
        }
    }
}

extension FollowUpTests {
    func testLaterRepeatAndFalseTriggers() {
        var gate = QuestionGate()
        let opening = Utterance(speaker: .other, text: "С чего начать проект?")
        let first = Utterance(speaker: .other, text: "Прям по порядку назовите.")
        let second = Utterance(at: first.at.addingTimeInterval(26), speaker: .other, text: first.text)
        XCTAssertTrue(gate.accept(opening, mode: .normal))
        XCTAssertTrue(gate.accept(first, mode: .normal))
        XCTAssertTrue(gate.accept(second, mode: .normal))
        XCTAssertFalse(gate.accept(Utterance(speaker: .me, text: "А по порядку?"), mode: .normal))
        for text in ["Ага.", "Хорошо, спасибо.", "А, понятно.", "Вы меня слышите?", "Угу.", "Да, да.", "А вы меня слышите?"] {
            XCTAssertFalse(gate.accept(Utterance(speaker: .other, text: text), mode: .normal), text)
        }
        let fragment = Utterance(speaker: .other, text: "По шагам.")
        XCTAssertFalse(gate.accept(fragment, mode: .strict))
        // An unknown request must reach the semantic check, even on a fresh call.
        var fresh = QuestionGate()
        XCTAssertTrue(fresh.accept(fragment, mode: .normal))
        XCTAssertTrue(fresh.accept(Utterance(speaker: .other, text: "Прям по порядку назовите."), mode: .normal))
    }

    func testTopicAcrossTurnsAndRetrieval() {
        let first = Hint(question: "Каковы этапы сертификации?", body: "Ранее предлагалось начать с регистрации.")
        let line = Utterance(speaker: .other, text: "А по порядку.")
        var call = Meeting(scenario: .sales, hints: [first])
        call.transcript = (1...18).map { Utterance(speaker: .other, text: "Часть разговора №\($0)") }
        call.transcript += [Utterance(speaker: .me, text: "Я уже подал заявление."), line,
                            Utterance(speaker: .other, text: "Будущий вопрос")]
        let memory = ReplyContext(line: line, meeting: call)
        let index = MaterialIndex([Material(name: "Бланки", text: "Оформление документов по порядку."),
                                   Material(name: "План", text: "Этапы сертификации начинаются с подачи заявления.")])
        let passages = memory.passages(for: line.text, in: index)
        XCTAssertTrue(passages.contains { $0.source == "План" })
        let prompt = Prompt(question: line.text, context: memory.dialogue, passages: passages,
                            prefs: Preferences(), memory: memory)
        for value in [first.question, first.body, "Я уже подал заявление."] {
            XCTAssertTrue(prompt.text.contains(value), value)
        }
        XCTAssertFalse(prompt.text.contains("Будущий вопрос"))
        call.hints.append(Hint(question: line.text, body: "Второй ответ", topic: memory.topic))
        let repeatLine = Utterance(speaker: .other, text: "А по порядку?")
        let next = ReplyContext(line: repeatLine, meeting: call)
        XCTAssertTrue(next.repeated)
        XCTAssertEqual(next.topic, first.question)
        XCTAssertEqual(next.previous?.body, "Второй ответ")
        XCTAssertTrue(prompt.continuesTopic("[+1,К] Перечисляю"))
        XCTAssertFalse(prompt.continuesTopic("[0] Новый предмет"))
        XCTAssertEqual(prompt.parse("[+1,К] Ответ")?.1, [passages[0].source, "Из разговора"])
        XCTAssertNil(prompt.parse("[skip]"))
        XCTAssertNil(prompt.parse("(skip)"))
        XCTAssertNil(prompt.parse("(+1,"))
        XCTAssertTrue(prompt.continuesTopic("(+1,К) Ответ"))
        XCTAssertEqual(prompt.parse("(+1,К) Ответ")?.0, "Ответ")
        XCTAssertEqual(prompt.parse("(+1,К) Ответ")?.1, [passages[0].source, "Из разговора"])
        XCTAssertEqual(prompt.parse("(Как правило) да", final: true)?.0, "(Как правило) да")
        XCTAssertNil(ReplyContext(line: line, meeting: nil).previous)
    }

    @MainActor func testLiveFollowUp() async throws {
        let env = ProcessInfo.processInfo.environment
        guard env["SUFLER_LIVE_FOLLOWUP"] == "1" else { throw XCTSkip("Opt-in contextual response test") }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = SessionStore(vault: Vault(root: root), present: false)
        defer { store.finishQuit(); try? FileManager.default.removeItem(at: root) }
        store.prefs.scenario = .study
        if let model = env["SUFLER_TEST_MODEL"] { store.prefs.model = model }
        await store.connect()
        XCTAssertTrue(store.connected)
        try await store.client.preflight(model: store.prefs.model)
        store.addCollection("Учебный пример")
        let id = try XCTUnwrap(store.prefs.setID)
        store.updateCollection(id) {
            $0.materials = [Material(name: "Этапы", text:
                "В этом курсе принята схема периодизации философии. Античность, Средневековье, Возрождение, Новое время, Просвещение, немецкая классика, современная философия.")]
        }
        await store.prepareIndex()
        store.beginMeeting()
        let prior = Hint(question: "Какие эпохи философии вы знаете?", body: "Античность, Средневековье, Возрождение, Новое время и современная философия.")
        store.meeting?.transcript.append(Utterance(speaker: .other, text: prior.question))
        store.meeting?.hints.append(prior)
        store.receive(.phrase(Utterance(speaker: .me, text: "Античность, Средневековье, Возрождение, Новое время, Просвещение, современная философия.")))
        let line = Utterance(speaker: .other, text: "А по порядку и вы пропустили какую-то.")
        store.receive(.phrase(line))
        for _ in 0..<300 {
            if store.meeting?.hints.count == 2 { break }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        let answer = try XCTUnwrap(store.meeting?.hints.dropFirst().first)
        print("Contextual response", store.prefs.model, answer.body, answer.sources, "first words", store.firstWords ?? -1)
        XCTAssertNil(answer.problem)
        XCTAssertTrue(answer.body.normalized.contains("немецк"))
        XCTAssertTrue(answer.body.normalized.contains("античн"))
        XCTAssertTrue(answer.sources.contains("Этапы"))
        XCTAssertEqual(answer.topic, prior.question)

        // This is a statement about the caller's own next action. It must
        // not create a hint, nor make the previous one disappear.
        store.receive(.phrase(Utterance(speaker: .other, text: "Сейчас на минуту отойду за тетрадью.")))
        try await Task.sleep(nanoseconds: 300_000_000)
        for _ in 0..<300 where store.generating { try await Task.sleep(nanoseconds: 100_000_000) }
        XCTAssertFalse(store.generating)
        XCTAssertEqual(store.sessionHints, [prior, answer])
        print("After unrelated statement, hints:", store.sessionHints.count)

        let query = Utterance(speaker: .other, text: "Прям по порядку назовите.")
        store.receive(.phrase(query))
        for _ in 0..<300 {
            if store.meeting?.hints.count == 3 { break }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        let ordered = try XCTUnwrap(store.meeting?.hints.last)
        print("Second clarification", ordered.body, "first words", store.firstWords ?? -1)
        XCTAssertEqual(ordered.question, query.text)
        XCTAssertNil(ordered.problem)
        XCTAssertTrue(ordered.body.normalized.contains("античн"))
        XCTAssertEqual(ordered.topic, prior.question)

        // Change topic and ask for an implicit calculation without a question word.
        store.receive(.phrase(Utterance(speaker: .me, text: "Теперь про наш проект. Мы экономим 10 часов в месяц. Час стоит тысячу рублей.")))
        let transfer = Utterance(speaker: .other, text: "Мне бы эту экономию в рублях за год.")
        store.receive(.phrase(transfer))
        for _ in 0..<300 {
            if store.meeting?.hints.count == 4 { break }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        let calculation = try XCTUnwrap(store.meeting?.hints.last)
        print("Topic switch", calculation.body, calculation.sources)
        XCTAssertEqual(calculation.question, transfer.text)
        XCTAssertNil(calculation.topic)
        XCTAssertNil(calculation.problem)
        XCTAssertTrue(calculation.body.contains("120") || calculation.body.normalized.contains("сто двадцать"))
        store.stop()
        for _ in 0..<100 where store.active { try await Task.sleep(nanoseconds: 20_000_000) }
    }
}

extension FollowUpTests {
    func testMaterialCoverageAcrossTopicChange() {
        let prior = Hint(question: "Этапы производства шоколада", body: "Какао дробят.")
        let line = Utterance(speaker: .other, text: "Порядок.")
        let memory = ReplyContext(line: line, meeting: Meeting(scenario: .study, hints: [prior]))
        var files = (1...7).map { Material(name: "Бланк \($0)", text: "Порядок заполнения бланка номер \($0).") }
        files.append(Material(name: "Технология", text: "Этапы производства шоколада и обработка какао."))
        let matches = memory.passages(for: line.text, in: MaterialIndex(files))
        XCTAssertEqual(matches.count, 4)
        XCTAssertTrue(matches.contains { $0.source == "Технология" })
        XCTAssertTrue(matches.first?.source.hasPrefix("Бланк") == true)
    }
}

extension FollowUpTests {
    func testSpokenFragments() throws {
        guard let path = ProcessInfo.processInfo.environment["SUFLER_FOLLOWUP_AUDIO"] else {
            throw XCTSkip("Set SUFLER_FOLLOWUP_AUDIO to the synthetic clips folder")
        }
        for name in ["request", "correction"] {
            let url = URL(fileURLWithPath: path).appendingPathComponent(name + ".aiff")
            let input = try AVAudioFile(forReading: url)
            let buf = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: input.processingFormat,
                                                    frameCapacity: AVAudioFrameCount(input.length)))
            try input.read(into: buf)
            let floats = try XCTUnwrap(buf.floatChannelData?[0])
            let audio = Array(UnsafeBufferPointer(start: floats, count: Int(buf.frameLength)))
            let resources = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(".vendor")
            var lines: [Utterance] = []
            let engine = try SpeechEngine(resources: resources, microphone: false) {
                if case .phrase(let line) = $0 { lines.append(line) }
            }
            let rate = input.processingFormat.sampleRate
            for i in stride(from: 0, to: audio.count, by: 1024) {
                engine.feed(Array(audio[i..<min(audio.count, i + 1024)]), hz: rate, from: .other)
            }
            for _ in 0..<50 { engine.feed(Array(repeating: 0, count: 1600), hz: 16000, from: .other) }
            engine.finish()
            var gate = QuestionGate()
            print("Spoken request", lines.map(\.text))
            XCTAssertTrue(lines.contains { gate.accept($0, mode: .normal) })
            XCTAssertTrue(lines.map(\.text).joined().contains("порядк"))
        }
    }
}
