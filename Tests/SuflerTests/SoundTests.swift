import AVFoundation
import Combine
import XCTest

@testable import Sufler

final class SoundTests: XCTestCase {
    func testResampling() {
        for rate in [8000, 16000, 22050, 44100, 48000, 96000] {
            var resampler = MonoResampler()
            var output = [Float]()
            var left = rate
            while left > 0 {
                let length = min(left, 511)
                output += resampler.process(Array(repeating: 0.25, count: length), at: Double(rate))
                left -= length
            }
            XCTAssertEqual(output.count, 16000, "\(rate)")
            XCTAssertTrue(output.allSatisfy { abs($0 - 0.25) < 1e-5 })
        }
    }

    func testOverlayPlacement() {
        let screen = CGRect(x: -1920, y: 140, width: 1900, height: 1030)
        let size = CGSize(width: 540, height: 210)
        for anchor in [0.0, 0.12, 0.5, 0.8, 1.0] {
            let frame = PanelGeometry.place(size, in: screen, x: anchor, y: anchor)
            XCTAssertTrue(screen.contains(frame))
            let p = PanelGeometry.position(frame, in: screen)
            XCTAssertEqual(p.0, anchor, accuracy: 0.001)
            XCTAssertEqual(p.1, anchor, accuracy: 0.001)
        }
    }

    private func audio(_ file: URL) throws -> ([Float], Double) {
        let reader = try AVAudioFile(forReading: file)
        let buf = try XCTUnwrap(
            AVAudioPCMBuffer(pcmFormat: reader.processingFormat, frameCapacity: AVAudioFrameCount(reader.length)))
        try reader.read(into: buf)
        let floats = try XCTUnwrap(buf.floatChannelData?[0])
        return (Array(UnsafeBufferPointer(start: floats, count: Int(buf.frameLength))), buf.format.sampleRate)
    }

    @MainActor func testSimulatedCall() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let path = env["SUFLER_SAMPLE_DIR"] else {
            throw XCTSkip("Set SUFLER_SAMPLE_DIR for the two-channel voice test")
        }
        let local = env["SUFLER_LOCAL_API"] != nil ? try ProviderLiveTests.local() : nil
        let live = local != nil || env["SUFLER_LIVE_TEST"] == "1"
        let realtime = env["SUFLER_REALTIME"] == "1"
        let inputs = URL(fileURLWithPath: path)
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = SessionStore(vault: Vault(root: temp), present: false)
        defer {
            store.finishQuit()
            try? FileManager.default.removeItem(at: temp)
        }
        let box = CollectionBox(
            title: "Тест",
            materials: [
                Material(
                    name: "План запуска",
                    text:
                        "Внедрение системы займёт 7 рабочих дней. В стоимость входят перенос данных и обучение команды."
                )
            ])
        store.boxes = [box]
        store.prefs.setID = box.id
        if live {
            if let local { await store.selectProvider(local) } else { await store.connect() }
            XCTAssertTrue(store.connected)
        }
        await store.prepareIndex()
        store.beginMeeting()
        let testStart = Date()
        let engine = try SpeechEngine(
            resources: URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(".vendor"),
            microphone: true
        ) { event in
            DispatchQueue.main.async {
                if realtime, case .phrase(let phrase) = event {
                    print("Phrase at", Date().timeIntervalSince(testStart), phrase.text)
                }
                if live {
                    store.receive(event)
                } else if case .phrase(let phrase) = event {
                    store.meeting?.transcript.append(phrase)
                }
            }
        }
        let start = Date()
        var spokenEnd: Date?
        var shown: Date?
        let observation = store.$current.sink { hint in
            if let hint, !hint.body.isEmpty, !hint.sourceLabel.hasPrefix("Фрагмент"), shown == nil { shown = Date() }
        }
        defer { observation.cancel() }
        for (file, side) in [("user", Speaker.me), ("sample", .other)] {
            let (samples, rate) = try audio(inputs.appendingPathComponent(file + ".aiff"))
            XCTAssertGreaterThan(samples.count, 10000)
            engine.feed(Array(repeating: 0, count: 6000), hz: 16000, from: side)
            for i in stride(from: 0, to: samples.count, by: 2048) {
                let chunk = Array(samples[i..<min(samples.count, i + 2048)])
                if realtime { try await Task.sleep(nanoseconds: UInt64(1e9 * Double(chunk.count) / rate)) }
                engine.feed(chunk, hz: rate, from: side)
                engine.feed(Array(repeating: 0, count: chunk.count), hz: rate, from: side == .me ? .other : .me)
            }
            if side == .other {
                spokenEnd = Date()
                print("Speech ends at", Date().timeIntervalSince(testStart))
            }
            for _ in 0..<(realtime ? 70 : 25) {
                if realtime { try await Task.sleep(nanoseconds: 50_000_000) }
                engine.feed(Array(repeating: 0, count: 800), hz: 16000, from: side)
            }
        }
        if realtime {
            XCTAssertTrue(
                store.meeting?.transcript.last?.text.contains("стоимость") == true,
                "Question should be committed before shutdown")
        }
        await Task.detached { engine.finish() }.value
        try await Task.sleep(nanoseconds: 80_000_000)
        let lines = try XCTUnwrap(store.meeting?.transcript)
        print(
            "ASR seconds, realtime", realtime, Date().timeIntervalSince(start),
            lines.map { $0.speaker.title + " " + $0.text })
        XCTAssertTrue(lines.contains { $0.speaker == .me && $0.text.normalized.contains("понедельник") })
        XCTAssertTrue(lines.contains { $0.speaker == .other && $0.text.normalized.contains("стоимость") })
        if live {
            for _ in 0..<350 {
                if store.meeting?.hints.isEmpty == false { break }
                try await Task.sleep(nanoseconds: 100_000_000)
            }
            let hint = try XCTUnwrap(store.meeting?.hints.first)
            print("Hint", hint.body, hint.sources, hint.problem ?? "", "First words", store.firstWords ?? -1)
            if realtime, let end = spokenEnd, let first = shown {
                print("Seconds from file end to first generated text", first.timeIntervalSince(end))
            }
            XCTAssertNil(hint.problem)
            XCTAssertTrue(hint.body.contains("7") || hint.body.normalized.contains("сем"))
            XCTAssertTrue(hint.sources.contains("План запуска"))
            XCTAssertEqual(store.meeting?.hints.count, 1)
        }
        store.stop()
        for _ in 0..<100 where store.active { try await Task.sleep(nanoseconds: 20_000_000) }
        store.vault.drain()
        let history = try store.vault.readMany(Meeting.self, folder: "Meetings")
        XCTAssertEqual(history.count, 1)
        XCTAssertEqual(history.first?.transcript, lines)
        XCTAssertEqual(history.first?.hints.count, live ? 1 : 0)
    }
}
