import AppKit
import AVFoundation
import ScreenCaptureKit
import XCTest

@testable import Sufler

/// The only video sources used here are empty windows owned by XCTest.
/// No live microphone, other apps, or saved meeting history are needed.
final class LiveBoardTests: XCTestCase {
    @MainActor private func wait(_ message: String, seconds: Double = 5, until ok: () -> Bool) async throws {
        for _ in 0..<Int(seconds * 40) {
            if ok() { return }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        throw Issue(message)
    }

    @MainActor private func open(_ input: ScreenInput, window: NSWindow) async throws -> [NSTextField] {
        window.title = "Суфлёр · демонстрация"
        window.backgroundColor = .white
        window.isReleasedWhenClosed = false
        let view = try XCTUnwrap(window.contentView)
        var labels: [NSTextField] = []
        for i in 0...3 {
            let field = NSTextField(labelWithString: "")
            field.textColor = .black
            field.font = NSFont.systemFont(ofSize: 23)
            field.frame = CGRect(x: 35, y: 337 - i * 58, width: 750, height: 45)
            view.addSubview(field)
            labels.append(field)
        }
        window.orderFrontRegardless()
        window.display()
        try await Task.sleep(nanoseconds: 240_000_000)
        let available = try await SCShareableContent.currentProcess
        let source = try XCTUnwrap(available.windows.first { $0.windowID == CGWindowID(window.windowNumber) })
        await input.open(SCContentFilter(desktopIndependentWindow: source))
        try await wait("Нет предпросмотра") { input.preview != nil }
        input.use(VideoRegion.whole)
        return labels
    }

    @MainActor func testBlankTypingMovingVideoEditsAndRemoval() async throws {
        guard ProcessInfo.processInfo.environment["SUFLER_STREAM_TEST"] == "1" else {
            throw XCTSkip("Opt-in ScreenCaptureKit changes during the call")
        }
        _ = NSApplication.shared
        let window = NSWindow(contentRect: CGRect(x: 28, y: 100, width: 820, height: 430),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        let input = ScreenInput()
        defer { input.close(); window.close() }
        var memory = ScreenMemory()
        var scheduled: [[ScreenTask]] = []
        input.onPage = {
            if let batch = memory.update($0)?.screen?.tasks {
                print("Board changes", batch.map(\.text))
                scheduled.append(batch)
            }
        }
        let labels = try await open(input, window: window)
        input.listen()
        try await wait("Пустое окно не прочитано") { memory.current != nil }
        XCTAssertTrue(scheduled.isEmpty)
        let question = "Какая планета ближе всего к Солнцу?"
        for n in stride(from: 2, to: question.count, by: 2) {
            labels[0].stringValue = String(question.prefix(n))
            window.display()
            try await Task.sleep(nanoseconds: 120_000_000)
        }
        labels[0].stringValue = question
        window.display()
        try await wait("Набранный вопрос пропущен") { scheduled.last?.first?.text.contains("Солнцу") == true }
        XCTAssertEqual(scheduled.count, 1)
        XCTAssertEqual(scheduled.first?.first?.text, question)

        // A fresh frame is needed even if a still slide hasn't changed on pause.
        // Resampling it at a different width can change text at the edges.
        let still = try XCTUnwrap(memory.current?.image)
        for _ in 0..<2 {
            input.pause()
            memory.pause()
            input.listen()
            try await wait("Нет свежего кадра после паузы") { memory.current?.image != nil }
            let resumed = try XCTUnwrap(memory.current?.image)
            XCTAssertTrue(resumed == still, "Захват неизменного слайда поменял пиксели после паузы")
            XCTAssertEqual(scheduled.count, 1)
        }

        let tile = NSView(frame: CGRect(x: 640, y: 5, width: 155, height: 70))
        tile.wantsLayer = true
        window.contentView?.addSubview(tile)
        labels[1].stringValue = "Какова сумма 140 и 27?"
        labels[2].stringValue = "В каком году закончился двадцатый век?"
        for i in 0..<20 {
            tile.layer?.backgroundColor = (i.isMultiple(of: 2) ? NSColor.brown : .blue).cgColor
            window.display()
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        XCTAssertEqual(scheduled.count, 2, "Движение около текста не должно блокировать распознавание")
        XCTAssertEqual(scheduled.last?.map(\.number), [2, 3])
        let caption = NSTextField(labelWithString: "Другой участник")
        caption.font = NSFont.systemFont(ofSize: 13)
        caption.textColor = .white
        caption.frame = CGRect(x: 12, y: 9, width: 140, height: 24)
        tile.addSubview(caption)
        window.display()
        try await Task.sleep(nanoseconds: 950_000_000)
        XCTAssertEqual(scheduled.count, 2, "Имя участника рядом со слайдом не должно повторно отправить список")
        caption.stringValue = "Новый участник"
        window.display()
        try await Task.sleep(nanoseconds: 950_000_000)
        XCTAssertEqual(scheduled.count, 2, "Смена участника не меняет вопрос")
        labels[1].stringValue = "Какова сумма 140 и 28?"
        window.display()
        try await wait("Пропущено исправление одной цифры") { scheduled.last?.first?.text.contains("28") == true }
        XCTAssertEqual(scheduled.last?.count, 1)
        XCTAssertEqual(scheduled.last?.first?.number, 2)
        for label in labels { label.stringValue = "" }
        window.display()
        try await wait("Исчезнувшие вопросы остаются активными") { memory.visible.isEmpty }
        let count = scheduled.count
        labels[0].stringValue = question
        window.display()
        try await wait("Не замечено повторное появление") { scheduled.count > count }
        XCTAssertEqual(scheduled.count, 4)
        XCTAssertEqual(scheduled.last?.first?.text, question)
        labels[0].stringValue = "Назовите самую длинную реку в Европе"
        window.display()
        try await wait("Пропущена просьба без знака вопроса") {
            scheduled.last?.first?.text.contains("реку") == true
        }
        XCTAssertEqual(scheduled.count, 5)
        XCTAssertFalse(scheduled.last?.first?.text.contains("участник") == true)
    }

    /// The optional speech fixture contains only a synthetic question.
    private func spokenLine() throws -> Utterance {
        guard let path = ProcessInfo.processInfo.environment["SUFLER_SPEECH_FIXTURE"] else {
            return Utterance(speaker: .other, text: "Как называется столица Италии?")
        }
        let source = try AVAudioFile(forReading: URL(fileURLWithPath: path))
        let buf = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: source.processingFormat,
                                                 frameCapacity: AVAudioFrameCount(source.length)))
        try source.read(into: buf)
        let channel = try XCTUnwrap(buf.floatChannelData?[0])
        var resampler = MonoResampler()
        let speech = resampler.process(Array(UnsafeBufferPointer(start: channel, count: Int(buf.frameLength))),
                                       at: source.processingFormat.sampleRate)
        let model = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(".vendor")
        var lines: [Utterance] = []
        let engine = try SpeechEngine(resources: model, microphone: false) {
            if case .phrase(let line) = $0 { lines.append(line) }
        }
        let pcm = Array(repeating: Float(0), count: 6400) + speech + Array(repeating: 0, count: 32_000)
        for i in stride(from: 0, to: pcm.count, by: 320) {
            engine.feed(Array(pcm[i..<min(pcm.count, i + 320)]), hz: 16000, from: .other)
        }
        engine.finish()
        return try XCTUnwrap(lines.first)
    }

    @MainActor func testConcurrentSpeechAndSlide() async throws {
        guard ProcessInfo.processInfo.environment["SUFLER_LIVE_STREAM"] == "1" else {
            throw XCTSkip("Opt-in test of two simultaneous answers, uses ChatGPT quota")
        }
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = SessionStore(vault: Vault(root: root))
        let window = NSWindow(contentRect: CGRect(x: 60, y: 110, width: 820, height: 430),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        defer { window.close(); store.finishQuit(); try? FileManager.default.removeItem(at: root) }
        let labels = try await open(store.display, window: window)
        store.prefs.fast = true
        await store.connect()
        try await store.client.preflight(model: store.prefs.model)
        let set = CollectionBox(title: "Выставка", materials: [
            Material(name: "Афиша", text: "Утверждённое открытие выставки «Лазурь» состоится 18 ноября.")
        ])
        store.boxes = [set]
        store.prefs.setID = set.id
        await store.prepareIndex()
        let input = store.display.onPage
        var pages = 0
        store.display.onPage = { pages += 1; input?($0) }
        store.beginMeeting()
        try await wait("Нет начального кадра") { pages > 0 }
        XCTAssertTrue(store.sessionHints.isEmpty)
        let start = Date()
        labels[0].stringValue = "Сколько будет 29 плюс 13?"
        labels[1].stringValue = "Когда откроется выставка «Лазурь»?"
        labels[2].stringValue = "Какая планета ближе всего к Солнцу?"
        window.display()
        try await wait("Список не распознан") { store.screen.drafts.count == 3 }
        let ocr = -start.timeIntervalSinceNow
        let line = try await Task.detached { try self.spokenLine() }.value
        store.receive(.phrase(line))
        try await wait("Голосовой запрос ждёт экрана") { store.generating && store.screen.generating }
        try await wait("Нет первого ответа с экрана", seconds: 25) {
            store.sessionHints.contains { $0.origin == .screen && $0.body.contains("42") }
        }
        let first = -start.timeIntervalSinceNow
        try await wait("Нет подсказок в истории", seconds: 30) { store.meeting?.hints.count == 4 }
        let all = store.sessionHints
        print("Parallel board OCR seconds", ocr, "to first answer", first, "voice model", store.firstWords ?? -1)
        for hint in all { print("Parallel result", hint.question, hint.body, hint.sourceLabel) }
        let audio = try XCTUnwrap(all.first { $0.origin == .remote })
        XCTAssertTrue(audio.body.normalized.contains("рим"))
        let panel = all.filter { $0.origin == .screen }
        XCTAssertEqual(panel.count, 3)
        let date = try XCTUnwrap(panel.first { $0.screenNumber == 2 })
        XCTAssertTrue(date.body.normalized.contains("18 ноября"))
        XCTAssertTrue(date.sources.contains("Афиша"))
        XCTAssertTrue(panel.last?.body.normalized.contains("меркур") == true)
        XCTAssertFalse(all.contains { $0.problem != nil })
        let latest = store.screen.selection.focus
        store.receive(.phrase(Utterance(speaker: .me, text: "Так, третий вопрос.")))
        XCTAssertNotEqual(store.screen.selection.focus, latest)
        XCTAssertEqual(store.screen.selection.focus, panel.last?.id)
        store.togglePause()
        for label in labels { label.stringValue = "" }
        window.display()
        try await Task.sleep(nanoseconds: 350_000_000)
        XCTAssertTrue(store.paused)
        XCTAssertFalse(store.screen.generating)
        store.togglePause()
        let last = pages
        try await wait("Кадр после паузы не поступил") { pages > last }
        labels[0].stringValue = "Сколько будет 29 плюс 13?"
        window.display()
        try await wait("Нет перехода к сохранённому ответу") { store.screen.selection.focus == panel.first?.id }
        XCTAssertFalse(store.screen.generating)
        XCTAssertEqual(store.sessionHints.count, 4)
        store.stop()
        try await wait("Сеанс не завершился") { !store.active }
        XCTAssertEqual(store.history.first?.hints.count, 4)
    }
}
