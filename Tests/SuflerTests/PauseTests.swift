import AVFoundation
import XCTest

@testable import Sufler

final class PauseTests: XCTestCase {
    func testMemoryBoundsAndExpiry() {
        var memory = PlaybackMemory()
        for i in 1...12 {
            memory.append([Float](repeating: Float(i), count: 16_000), at: Double(i))
        }
        let last = memory.take(at: 12)
        XCTAssertEqual(last.count, 128_000)
        XCTAssertEqual(last.first, 5)
        XCTAssertEqual(last.last, 12)
        XCTAssertTrue(memory.take(at: 12.1).isEmpty)
        memory.append([Float](repeating: 1, count: 400_000), at: 20)
        XCTAssertEqual(memory.take(at: 23).count, 80_000)
        memory.append([1, 2, 3], at: 24)
        memory.expire(at: 32)
        XCTAssertTrue(memory.take(at: 32).isEmpty)
        memory.append([3, 4], at: 33)
        memory.append([5, 6], at: 42)
        XCTAssertEqual(memory.take(at: 42), [5, 6])
    }

    @MainActor func testPauseRejectsQueuedAndLateInputs() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = SessionStore(vault: Vault(root: root), present: false)
        defer { store.finishQuit(); try? FileManager.default.removeItem(at: root) }
        store.beginMeeting()
        let call = store.meeting?.id
        store.meeting?.hints.append(.example)
        store.receive(.phrase(Utterance(speaker: .other, text: "Сколько стоит внедрение?")))
        store.togglePause()
        XCTAssertTrue(store.paused)
        store.receive(.partial(.me, "Так, вопрос"))
        store.receive(.phrase(Utterance(speaker: .other, text: "Лишняя реплика?")))
        store.receive(.recovered([Utterance(speaker: .other, text: "Лишний буфер")]))
        store.receivePage(ScreenPage(text: "А это лишний вопрос?"))
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertFalse(store.awaitingQuestion)
        XCTAssertFalse(store.generating)
        XCTAssertEqual(store.meeting?.transcript.count, 1)
        XCTAssertEqual(store.sessionHints, [.example])
        store.togglePause()
        XCTAssertEqual(store.meeting?.id, call)
        XCTAssertEqual(store.meeting?.hints.first, .example)
        XCTAssertFalse(store.paused)
        store.receive(.phrase(Utterance(speaker: .me, text: "Так, вопрос.")))
        XCTAssertTrue(store.awaitingQuestion)
        for _ in 0..<7 { store.togglePause() }
        XCTAssertFalse(store.awaitingQuestion)
        store.stop()
        for _ in 0..<100 where store.active { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertFalse(store.active)
        XCTAssertFalse(store.paused)
        store.vault.drain()
        let calls = try store.vault.readMany(Meeting.self, folder: "Meetings")
        XCTAssertEqual(calls.count, 1)
        XCTAssertEqual(calls.first?.transcript.map(\.text), ["Сколько стоит внедрение?", "Так, вопрос."])
        XCTAssertTrue(calls.first?.exported.contains("Лишн") == false)
    }

    func testRecordedCuesAndReplay() throws {
        guard let dir = ProcessInfo.processInfo.environment["SUFLER_CUE_DIR"] else {
            throw XCTSkip("Set SUFLER_CUE_DIR to AIFF fixtures")
        }
        let resources = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(".vendor")
        func pcm(_ name: String) throws -> [Float] {
            let item = URL(fileURLWithPath: dir).appendingPathComponent(name + ".aiff")
            let file = try AVAudioFile(forReading: item)
            let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
            try file.read(into: buffer)
            let channel = try XCTUnwrap(buffer.floatChannelData?[0])
            let samples = Array(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
            var resampler = MonoResampler()
            return resampler.process(samples, at: buffer.format.sampleRate)
        }
        let silence = [Float](repeating: 0, count: 28_000)
        let read = try pcm("read")
        let recover = try pcm("recover")
        let paused = try pcm("paused")
        var decoded = [Utterance]()
        var restored = [Utterance]()
        var suppressed = [Utterance]()
        func receive(_ event: SpeechEvent) {
            if case .phrase(let line) = event { decoded.append(line) }
            if case .recovered(let lines) = event { restored += lines }
        }
        let engine = try SpeechEngine(resources: resources, microphone: true, emit: receive)
        func feed(_ pcm: [Float], _ speaker: Speaker) {
            for i in stride(from: 0, to: pcm.count, by: 1600) {
                engine.feed(Array(pcm[i..<min(i + 1600, pcm.count)]), hz: 16000, from: speaker)
            }
        }
        feed(silence + read + silence, .me)
        engine.pause()
        feed(paused + silence, .other)
        engine.resume(rewind: false) { event in
            if case .phrase(let line) = event { suppressed.append(line) }
            if case .recovered(let lines) = event { suppressed += lines }
        }
        feed(silence, .other)
        engine.pause()
        feed(paused, .me)
        feed(recover + silence, .other)
        engine.resume(rewind: true, emit: receive)
        feed(silence, .other)
        engine.pause()
        let half = recover.count / 2
        feed(Array(recover.prefix(half)), .other)
        engine.resume(rewind: true, emit: receive)
        feed(Array(recover.dropFirst(half)) + silence, .other)
        engine.finish()
        print("Voice cue + split question:", decoded.map(\.text), "recovered:", restored.map(\.text))
        XCTAssertTrue(suppressed.isEmpty)
        var cue = ReadingCue()
        let spoken = decoded.compactMap { cue.receive($0, list: false) }
        XCTAssertTrue(spoken.joined().normalized.contains("кант"))
        let remote = (decoded + restored).filter { $0.speaker == .other }
        XCTAssertEqual(remote.count, 2)
        XCTAssertTrue(remote.allSatisfy { $0.text.normalized.contains("внедрен") })
        XCTAssertFalse((decoded + restored).contains { $0.text.normalized.contains("кофе") })
    }
}
