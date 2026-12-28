import AVFoundation
import Combine
import XCTest

@testable import Sufler

/// Opt-in benchmark. Feed synthetic playback at wall-clock speed. Measure
/// through the normal gate, queue and model up to the first non-preview text.
final class VoiceLatencyTests: XCTestCase {
    @MainActor func testAnswerLatency() async throws {
        guard let directory = ProcessInfo.processInfo.environment["SUFLER_VOICE_BENCHMARK"] else {
            throw XCTSkip("script/benchmark-voice.sh uses ChatGPT subscription quota")
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = SessionStore(vault: Vault(root: root))
        defer {
            store.finishQuit()
            try? FileManager.default.removeItem(at: root)
        }
        store.prefs.fast = true
        await store.connect()
        try await store.client.preflight(model: store.prefs.answerModel)
        store.beginMeeting()
        let uptime = { ProcessInfo.processInfo.systemUptime }
        let engine = try SpeechEngine(
            resources: URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(".vendor"),
            microphone: true
        ) { event in DispatchQueue.main.async { store.receive(event) } }
        defer { engine.finish() }
        var times: [Double] = []
        for (i, expected) in ["рим", "меркур", "пушкин", "байкал", "фотосинтез", "париж", "кислород", "тих", "медь"]
            .enumerated()
        {
            let url = URL(fileURLWithPath: directory).appendingPathComponent("\(i).aiff")
            let file = try AVAudioFile(forReading: url)
            let buffer = try XCTUnwrap(
                AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
            try file.read(into: buffer)
            let samples = Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
            var resampler = MonoResampler()
            var pcm = resampler.process(samples, at: file.processingFormat.sampleRate)
            let last = try XCTUnwrap(pcm.lastIndex { abs($0) > 0.01 })
            pcm += Array(repeating: 0, count: 24000)
            var first: Double?
            let observation = store.$current.dropFirst().sink { hint in
                if let hint, !hint.body.isEmpty, !hint.sourceLabel.hasPrefix("Фрагмент"), first == nil {
                    first = uptime()
                }
            }
            defer { observation.cancel() }
            let start = uptime()
            for j in stride(from: 0, to: pcm.count, by: 640) {
                let end = min(j + 640, pcm.count)
                let wait = start + Double(end) / 16000 - uptime()
                if wait > 0 { try await Task.sleep(nanoseconds: UInt64(wait * 1e9)) }
                engine.feed(Array(pcm[j..<end]), hz: 16000, from: .other)
                engine.feed(Array(repeating: 0, count: end - j), hz: 16000, from: .me)
            }
            let limit = uptime() + 15
            while store.sessionHints.count <= i || store.generating {
                guard uptime() < limit else { throw Issue("No response to voice sample \(i + 1)") }
                try await Task.sleep(nanoseconds: 20_000_000)
            }
            let hint = try XCTUnwrap(store.sessionHints.last)
            let latency = try XCTUnwrap(first) - start - Double(last + 1) / 16000
            print("VOICE", i, latency, hint.question, hint.body.prefix(80), "generation", store.firstWords ?? -1)
            XCTAssertNil(hint.problem)
            XCTAssertTrue(hint.body.normalized.contains(expected))
            XCTAssertGreaterThan(latency, 0)
            times.append(latency)
        }
        XCTAssertEqual(store.sessionHints.count, times.count)
        print("Voice median (seconds)", times.sorted()[times.count / 2])
    }
}
