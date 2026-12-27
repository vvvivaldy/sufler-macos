import AVFoundation
import XCTest
@testable import Sufler

final class VoiceRegressionTests: XCTestCase {
    // Read a known synthetic fixture only, never the user's input devices.
    func testCaseEndingAfterAudioCompression() throws {
        guard let path = ProcessInfo.processInfo.environment["SUFLER_SPEECH_FIXTURE"] else {
            throw XCTSkip("Set SUFLER_SPEECH_FIXTURE to the recorded Russian question")
        }
        let source = try AVAudioFile(forReading: URL(fileURLWithPath: path))
        let buf = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: source.processingFormat,
                                                 frameCapacity: AVAudioFrameCount(source.length)))
        try source.read(into: buf)
        let channel = try XCTUnwrap(buf.floatChannelData?[0])
        var resampler = MonoResampler()
        let samples = resampler.process(Array(UnsafeBufferPointer(start: channel, count: Int(buf.frameLength))),
                                        at: source.processingFormat.sampleRate)
        let model = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(".vendor")
        for lead in [1600, 6400, 13950] {
            var lines: [Utterance] = []
            let engine = try SpeechEngine(resources: model, microphone: false) {
                if case .phrase(let line) = $0 { lines.append(line) }
            }
            let pcm = Array(repeating: Float(0), count: lead) + samples + Array(repeating: 0, count: 32_000)
            let start = Date()
            for i in stride(from: 0, to: pcm.count, by: 320) {
                engine.feed(Array(pcm[i..<min(pcm.count, i + 320)]), hz: 16000, from: .other)
            }
            engine.finish()
            print("Speech fixture", lead, "decode ms", Int(-start.timeIntervalSinceNow * 1000), lines.map(\.text))
            XCTAssertEqual(lines.map(\.text), ["Как называется столица Италии?"])
        }
    }
}

extension VoiceRegressionTests {
    func testCaseDependsOnContextAndAcousticEvidence() {
        func fix(_ text: String, _ alternatives: [String] = []) -> String {
            SpeechEndings.repair(text, hypotheses: alternatives)
        }
        XCTAssertEqual(fix("Как называется столица Италия?"), "Как называется столица Италии?")
        XCTAssertEqual(fix("Назовите население Япония."), "Назовите население Японии.")
        XCTAssertEqual(fix("Какая валюта у Испания?"), "Какая валюта у Испании?")
        XCTAssertEqual(fix("Назовите сроки внедрение.", ["Нам нужны сроки внедрения"]),
                       "Назовите сроки внедрения.")
        XCTAssertEqual(fix("Кто отвечает за стоимость интеграция?", ["стоимость интеграции?"]),
                       "Кто отвечает за стоимость интеграции?")
        XCTAssertEqual(fix("Как подготовиться к презентация?", ["к презентации"]),
                       "Как подготовиться к презентации?")
        XCTAssertEqual(fix("Перейдём к решение.", ["к решению"]), "Перейдём к решению.")
        XCTAssertEqual(fix("При подключение.", ["при подключении"]), "При подключении.")
        XCTAssertEqual(fix("Перейдём к решение.", ["к решении"]), "Перейдём к решение.")
        for original in ["Где находится Италия?", "Кто такая Мария?", "Столица Италии?",
                         "Какая у нас стратегия?", "Как называется столица «Италия»?",
                         "Ответ — Италия.", "Для другие.", "Вместо аудио — видео.",
                         "Назовите сроки внедрение.", "В чем роль Мария?", "Столица Италия или Испания?",
                         "Население: Италия", "Цена 3500", "Цель задания — решение уравнения."] {
            XCTAssertEqual(fix(original, ["без внедрения", "роль Марии", "Италии"]), original)
        }
    }

    func testVerbatimTranscriptionRemainsLocalAndOldHistoryDecodes() throws {
        let line = Utterance(speaker: .other, text: "Валюта Японии?", originalText: "Валюта Япония?")
        let saved = try JSONEncoder().encode(line)
        XCTAssertEqual(try JSONDecoder().decode(Utterance.self, from: saved), line)
        let old = Utterance(speaker: .me, text: "Всем привет.")
        let oldData = try JSONEncoder().encode(old)
        XCTAssertFalse(String(decoding: oldData, as: UTF8.self).contains("originalText"))
        XCTAssertNil(try JSONDecoder().decode(Utterance.self, from: oldData).originalText)
        let prompt = Prompt(question: "А курс?", context: [line], passages: [], prefs: Preferences())
        XCTAssertTrue(prompt.text.contains("Валюта Японии?"))
        XCTAssertFalse(prompt.text.contains("Валюта Япония?"))
    }
}
