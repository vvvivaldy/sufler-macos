import AVFoundation
import SwiftUI
import XCTest

@testable import Sufler

final class ReadingCueTests: XCTestCase {
    func testVariantsAndQuestionBoundaries() {
        let cues = ReadingCue(phrases: ["Зачитываю вопрос", "Читаю задание", "Подскажи"])
        for phrase in ["Так я зачитываю вопрос", "Чтож зачитываю вопрос", "Что ж, зачитываю вопрос",
                       "Зачитываю наш вопрос", "Ну что же, я зачитываю вот этот вопрос",
                       "ИТАК, ЗАЧИТЫВАЮ ВОПРОС", "Так, читаю наше задание", "Ну подскажи"] {
            XCTAssertEqual(cues.remainder(phrase), "", phrase)
            XCTAssertEqual(cues.remainder(phrase + ". Сколько будет −5 + 2?"), "Сколько будет −5 + 2?", phrase)
            XCTAssertEqual(cues.remainder(phrase + ": «Что делать?»"), "«Что делать?»", phrase)
        }
        let overlapping = ReadingCue(phrases: ["Метка", "Метка задачи", "Ещё пример"])
        XCTAssertEqual(overlapping.remainder("Метка задачи: -10 + 3"), "-10 + 3")
        XCTAssertEqual(overlapping.remainder("Еще пример. Чем они отличаются?"), "Чем они отличаются?")
    }

    func testNoTriggerForDenialsQuotesAndLookalikes() {
        var cues = ReadingCue()
        for text in ["Не зачитываю вопрос", "Я не зачитываю наш вопрос", "Зачитываю не вопрос, а ответ",
                     "Он сказал, что я зачитываю вопрос", "Я зачитываю отчет, вопрос потом",
                     "Зачитываю вопросы", "Вопрос зачитываю", "Это и так вопрос спорный",
                     "Объясни, что значит «Зачитываю вопрос»", "Такт, вопрос", "Так, я не знаю",
                     "Сейчас читаю задание", "Почему я зачитываю вопрос?", ""] {
            XCTAssertNil(cues.remainder(text), text)
            XCTAssertNil(cues.receive(Utterance(speaker: .me, text: text), list: false), text)
            XCTAssertNil(cues.deadline, text)
        }
        XCTAssertNil(cues.receive(Utterance(speaker: .other, text: "Так я зачитываю вопрос"), list: false))
        XCTAssertNil(cues.deadline)
    }

    func testMultiPartTriggerAndList() {
        var cue = ReadingCue(phrases: ["Читаю задание"])
        let time = Date()
        func hear(_ text: String, _ seconds: Double, list: Bool = false) -> String? {
            cue.receive(Utterance(at: time.addingTimeInterval(seconds), speaker: .me, text: text), list: list)
        }
        XCTAssertNil(hear("Так, я читаю.", 0))
        XCTAssertTrue(cue.recognizes("Наше задание."))
        XCTAssertNil(hear("Наше задание.", 1))
        XCTAssertEqual(hear("Назовите автора.", 10), "Назовите автора.")
        XCTAssertNil(hear("Что ещё?", 11))
        XCTAssertNil(hear("Читаю", 12))
        XCTAssertNil(hear("Задание. Где?", 15))
        XCTAssertNil(hear("Читаю задание", 16))
        XCTAssertNil(hear("Сколько?", 27))
        XCTAssertNil(hear("Так, вопрос. Что делать?", 28))
        XCTAssertEqual(hear("Читаю задание. Второй вопрос", 29, list: true), "Второй вопрос")
        XCTAssertEqual(hear("Следующий вопрос.", 30, list: true), "Следующий вопрос.")
        var off = ReadingCue(phrases: [])
        XCTAssertNil(off.remainder("Так, вопрос. Кто?"))
        XCTAssertEqual(off.receive(Utterance(speaker: .me, text: "Третий вопрос."), list: true), "Третий вопрос.")
    }

    @MainActor func testPreferencesUpgradeReloadAndPause() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let vault = Vault(root: root)
        defer { try? FileManager.default.removeItem(at: root) }
        var legacy = Preferences()
        legacy.brief = "Тема обсуждения"
        legacy.overlay.width = 750
        let old = try JSONEncoder().encode(legacy)
        XCTAssertFalse(String(decoding: old, as: UTF8.self).contains("readingPhrases"))
        XCTAssertEqual(try JSONDecoder().decode(Preferences.self, from: old).triggers, ReadingCue.defaults)
        vault.write(legacy, file: "preferences.json")
        vault.drain()
        let store = SessionStore(vault: vault, present: false)
        store.prefs.triggers = [" Читаю   задание ", "ЧИТАЮ, задание!", "!!!", "Вперёд", "вперед"]
        store.finishQuit()
        let next = SessionStore(vault: Vault(root: root), present: false)
        defer { next.finishQuit() }
        XCTAssertEqual(next.prefs.brief, legacy.brief)
        XCTAssertEqual(next.prefs.overlay.width, 750)
        XCTAssertEqual(next.prefs.triggers, ["Читаю задание", "Вперёд"])
        next.beginMeeting()
        next.receive(.partial(.me, "Так, вопрос"))
        XCTAssertFalse(next.awaitingQuestion)
        next.receive(.partial(.me, "Ну, я читаю наше задание"))
        XCTAssertTrue(next.awaitingQuestion)
        next.receive(.phrase(Utterance(speaker: .me, text: "Читаю это задание.")))
        XCTAssertTrue(next.awaitingQuestion)
        next.togglePause()
        XCTAssertFalse(next.awaitingQuestion)
        next.togglePause()
        next.receive(.phrase(Utterance(speaker: .me, text: "Читаю")))
        next.togglePause()
        next.togglePause()
        next.receive(.phrase(Utterance(speaker: .me, text: "Задание.")))
        XCTAssertFalse(next.awaitingQuestion)
        next.prefs.triggers = []
        next.vault.drain()
        XCTAssertEqual(try next.vault.read(Preferences.self, file: "preferences.json")?.triggers, [])
    }

    @MainActor func testSpokenCues() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let folder = env["SUFLER_TRIGGER_DIR"] else { throw XCTSkip("Set SUFLER_TRIGGER_DIR to AIFF fixtures") }
        let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        let triggers = ["Зачитываю вопрос", "Читаю задание"]
        var reading: [Utterance] = []
        for name in ["intro", "preface", "insert", "custom", "negative"] {
            let path = URL(fileURLWithPath: folder).appendingPathComponent(name + ".aiff")
            let file = try AVAudioFile(forReading: path)
            let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
            try file.read(into: buffer)
            let channel = try XCTUnwrap(buffer.floatChannelData?[0])
            let samples = Array(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
            var resampler = MonoResampler()
            let audio = resampler.process(samples, at: buffer.format.sampleRate)
            var lines: [Utterance] = []
            let engine = try SpeechEngine(resources: cwd.appendingPathComponent(".vendor"), microphone: true) {
                if case .phrase(let line) = $0 { lines.append(line) }
            }
            let pcm = Array(repeating: Float(0), count: 8000) + audio + Array(repeating: 0, count: 32000)
            for i in stride(from: 0, to: pcm.count, by: 320) {
                engine.feed(Array(pcm[i..<min(i + 320, pcm.count)]), hz: 16000, from: .me)
            }
            engine.finish()
            var cue = ReadingCue(phrases: triggers)
            let requests = lines.compactMap { cue.receive($0, list: false) }
            print("Reading", name, lines.map(\.text), "=>", requests)
            XCTAssertFalse(lines.isEmpty)
            if name == "negative" {
                XCTAssertTrue(requests.isEmpty)
                XCTAssertNil(cue.deadline)
            } else {
                XCTAssertEqual(requests.count, 1)
                XCTAssertTrue(requests.first?.normalized.contains("столиц") == true)
                XCTAssertFalse(requests.first?.normalized.contains("читаю") == true)
                if name == "custom" { reading = lines }
            }
        }
        guard env["SUFLER_LIVE_CUES"] == "1", !reading.isEmpty else { return }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = SessionStore(vault: Vault(root: root), present: false)
        defer { store.finishQuit(); try? FileManager.default.removeItem(at: root) }
        store.prefs.triggers = triggers
        await store.connect()
        try await store.client.preflight(model: store.prefs.model)
        store.beginMeeting()
        for line in reading { store.receive(.phrase(line)) }
        for _ in 0..<300 where store.meeting?.hints.isEmpty == true {
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        let answer = try XCTUnwrap(store.meeting?.hints.first)
        print("Reading answer", answer.question, answer.body)
        XCTAssertEqual(answer.origin, .reading)
        XCTAssertTrue(answer.body.normalized.contains("рим"))
        XCTAssertEqual(store.meeting?.hints.count, 1)
    }

    @MainActor func testEditorLayout() async throws {
        guard ProcessInfo.processInfo.environment["SUFLER_SNAPSHOTS"] == "1" else { throw XCTSkip("Opt-in layout") }
        _ = NSApplication.shared
        let host = NSHostingView(rootView: ReadingCueEditor(phrases: .constant(ReadingCue.defaults)))
        let size = host.fittingSize
        XCTAssertEqual(size.width, 520, accuracy: 1)
        XCTAssertLessThan(size.height, 580)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = host
        window.appearance = NSAppearance(named: .aqua)
        window.setContentSize(size)
        try await Task.sleep(nanoseconds: 200_000_000)
        host.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        try png.write(to: URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(".build/triggers.png"))
    }
}
