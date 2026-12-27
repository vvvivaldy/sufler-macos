import AVFoundation
import XCTest

@testable import Sufler

final class EchoTests: XCTestCase {
    // Simulated room. Independent talker plus a delayed direct path, early
    // reflections and a decaying tail. No microphone or cloud service is used.
    func room(_ far: [Float], delay: Int) -> [Float] {
        var mix = [Float](repeating: 0, count: far.count)
        for (lag, gain) in [(0, 0.42), (3, -0.10), (80, 0.11), (257, -0.07), (551, 0.035), (897, 0.02), (1632, -0.01)] {
            let at = delay + lag
            for i in at..<mix.count { mix[i] += Float(gain) * far[i - at] }
        }
        return mix
    }

    private func level(_ x: [Float]) -> Double {
        10 * log10(max(1e-14, x.reduce(0.0) { $0 + Double($1 * $1) } / Double(x.count)))
    }

    private func filter(_ far: [Float], _ mic: [Float]) throws -> [Float] {
        let aec = try EchoCanceller()
        var clean = [Float]()
        var next = 0
        for i in stride(from: 0, to: mic.count, by: 768) {
            let end = min(mic.count, i + 768)
            // Playback arrives in smaller packets, sometimes after mic samples.
            while next + 160 <= end {
                aec.playback(Array(far[next..<(next + 160)]), at: 100 + Double(next) / 16000)
                next += 160
            }
            clean += aec.capture(Array(mic[i..<end]), at: 100 + Double(i) / 16000)
        }
        clean += aec.flush()
        XCTAssertEqual(clean.count, mic.count)
        return clean
    }

    func testDelayTracking() throws {
        var seed: UInt64 = 20
        let reference: [Float] = (0..<80_017).map { _ in
            seed = seed &* 6_364_136_223_846_793_005 &+ 1
            return Float(seed >> 40) / 16_777_216 * 0.4 - 0.2
        }
        for delay in [80, 560, 1440] {
            let mic = room(reference, delay: delay)
            let result = try filter(reference, mic)
            let drop = level(Array(mic.suffix(48_000))) - level(Array(result.suffix(48_000)))
            print("Delay ms", delay / 16, "suppression dB (after convergence)", drop)
            XCTAssertGreaterThan(drop, 18)
        }
        let noOutput = try filter(Array(repeating: 0, count: reference.count), reference)
        XCTAssertLessThan(abs(level(noOutput) - level(reference)), 2)
    }

    private func voice(_ name: String) throws -> [Float] {
        guard let path = ProcessInfo.processInfo.environment["SUFLER_ECHO_DIR"] else {
            throw XCTSkip("Set SUFLER_ECHO_DIR to the speech fixtures folder")
        }
        let reader = try AVAudioFile(forReading: URL(fileURLWithPath: path).appendingPathComponent(name + ".aiff"))
        let buf = try XCTUnwrap(
            AVAudioPCMBuffer(pcmFormat: reader.processingFormat, frameCapacity: AVAudioFrameCount(reader.length)))
        try reader.read(into: buf)
        let floats = try XCTUnwrap(buf.floatChannelData?[0])
        var resampler = MonoResampler()
        return resampler.process(
            Array(UnsafeBufferPointer(start: floats, count: Int(buf.frameLength))),
            at: reader.processingFormat.sampleRate)
    }

    private func recognize(_ far: [Float], _ mic: [Float]?) throws -> [Speaker: String] {
        var output = [Speaker: String]()
        let resources = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(".vendor")
        let engine = try SpeechEngine(resources: resources, microphone: mic != nil) { event in
            if case .phrase(let phrase) = event { output[phrase.speaker, default: ""] += phrase.text + " " }
        }
        for i in stride(from: 0, to: far.count, by: 640) {
            let end = min(far.count, i + 640)
            let t = 5000 + Double(i) / 16000
            if let mic { engine.feed(Array(mic[i..<end]), hz: 16000, from: .me, at: t) }
            engine.feed(Array(far[i..<end]), hz: 16000, from: .other, at: t)
        }
        engine.finish()
        return output
    }

    func testLoudNonlinearEcho() throws {
        // Approximate speaker limiting and changing acoustic gain at a 39 ms delay.
        let reference = try [Float](repeating: 0, count: 4000) + voice("remote") + [Float](repeating: 0, count: 26000)
        let mic = room(reference, delay: 625).enumerated().map { i, sample in
            tanh(sample * Float((i / 3200).isMultiple(of: 2) ? 2.45 : 1.65))
        }
        let lines = try recognize(reference, mic)
        XCTAssertTrue(lines[.other]?.contains("команды") == true)
        XCTAssertTrue(lines[.me, default: ""].isEmpty)
    }

    func testRealisticCallbacks() throws {
        let reference = try [Float](repeating: 0, count: 4000) + voice("remote") + [Float](repeating: 0, count: 26000)
        let mic = room(reference, delay: 208)
        var lines = [Speaker: String]()
        let resources = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(".vendor")
        let engine = try SpeechEngine(resources: resources, microphone: true) { event in
            if case .phrase(let phrase) = event { lines[phrase.speaker, default: ""] += phrase.text }
        }
        // Independent callbacks, nominal 48 kHz speaker, 44.1 kHz microphone.
        // Simulate 12 ms late render timestamps with an independent packet size.
        var f = 0
        var m = 0
        while Double(f) / 48000 < Double(reference.count) / 16000 {
            let playback = Double(f + 512) / 48000 + 0.012 < Double(m + 4410) / 44100
            let rate = playback ? 48000 : 44100
            let first = playback ? f : m
            let n = playback ? 512 : 4410
            let source = playback ? reference : mic
            let samples: [Float] = (0..<n).map { j in
                let t = (first + j) * 16000 / rate
                return t < source.count ? source[t] : 0
            }
            engine.feed(
                samples, hz: Double(rate), from: playback ? .other : .me,
                at: 1_000 + Double(first) / Double(rate) + (playback ? 0.012 : 0))
            if playback { f += n } else { m += n }
        }
        engine.finish()
        print("Independent clocks", lines)
        XCTAssertTrue(lines[.other]?.contains("команды") == true)
        XCTAssertTrue(lines[.me, default: ""].isEmpty)
    }

    func testEchoAndDoubleTalk() throws {
        let reference = try [Float](repeating: 0, count: 4000) + voice("remote") + [Float](repeating: 0, count: 26000)
        let mic = room(reference, delay: 352)
        let baseline = try recognize(mic, nil)
        let test = try recognize(reference, mic)
        let clean = try filter(reference, mic)
        print(
            "Unfiltered mic", baseline[.other] ?? "-", "Filtered", test, "Full phrase attenuation (dB)",
            level(mic) - level(clean))
        XCTAssertTrue(baseline[.other]?.contains("команды") == true)
        XCTAssertTrue(test[.other]?.contains("команды") == true)
        XCTAssertTrue(test[.me, default: ""].isEmpty)
        let local = try voice("local")
        var voices = mic
        for i in local.indices where i + 26000 < voices.count { voices[i + 26000] += local[i] * 0.85 }
        let both = try recognize(reference, voices)
        print("Double talk", both)
        XCTAssertTrue(both[.other]?.contains("команды") == true)
        XCTAssertTrue(both[.me]?.normalized.contains("отправил договор в пятницу") == true)
        XCTAssertFalse(both[.me, default: ""].contains("команды"))
    }
}
