import Accelerate
import CEcho
import Foundation

/// AEC3 works on paired 10 ms frames. Keep playback and capture on the same
/// Core Audio host clock, even when their callbacks deliver different sizes.
final class EchoCanceller {
    private static let rate = 16_000
    private static let frame = 160
    // Lead the microphone by 40 ms on the render timeline. An output tap can
    // be timestamped slightly after the corresponding microphone samples.
    private static let lead = 640
    // Measure residual echo once per 40 ms. Keep 60–100 ms of microphone
    // audio available, leaving time for late playback callbacks.
    private static let block = 640
    private static let window = 1280
    private static let hold = 960
    private static let early = 320
    private static let maxLag = 1760
    private static let search = maxLag + early + 1
    private static let mask = 32_767
    private var reference = [Float](repeating: 0, count: mask + 1)
    private var stamps = [Int](repeating: .min, count: mask + 1)
    private var render = [Float](repeating: 0, count: frame)
    private var processed = [Float](repeating: 0, count: frame)
    private var history = [Float](repeating: 0, count: window + search - 1)
    private var dots = [Float](repeating: 0, count: search)
    private var gain: Float = 1
    private var localHold = 0
    private var loudHold = 0
    private var echoTail = 0
    private var pending = [Float]()
    private var start = 0
    private var renderEnd: Int?
    private var captureEnd: Int?
    private var state: OpaquePointer

    init() throws {
        guard let state = sufler_echo_create() else { throw Issue("Не удалось запустить эхоподавление WebRTC.") }
        self.state = state
    }

    deinit { sufler_echo_free(state) }

    private func tick(_ time: Double?, expected: Int?) -> Int {
        guard let time, time.isFinite else { return expected ?? 0 }
        let tick = Int((time * Double(Self.rate)).rounded())
        // Fractional frames from resampling must not introduce tiny gaps.
        if let expected, abs(tick - expected) <= 2 { return expected }
        return tick
    }

    func playback(_ samples: [Float], at time: Double?) {
        let first = tick(time, expected: renderEnd)
        for i in samples.indices {
            let at = first + i
            reference[at & Self.mask] = samples[i]
            stamps[at & Self.mask] = at
        }
        renderEnd = first + samples.count
    }

    func capture(_ samples: [Float], at time: Double?) -> [Float] {
        let first = tick(time, expected: captureEnd)
        var output = [Float]()
        if let end = captureEnd, first != end {
            if abs(first - end) >= Self.frame {
                output = flush()
                gain = 1
                localHold = 0
                loudHold = 0
                echoTail = 0
                if let newState = sufler_echo_create() {
                    sufler_echo_free(state)
                    state = newState
                }
            } else {
                // Correct slow drift without buffering more and more audio.
                start += first - end
            }
        }
        if pending.isEmpty { start = first }
        pending += samples
        captureEnd = first + samples.count
        output += drain(keeping: Self.hold)
        return output
    }

    func flush() -> [Float] {
        guard !pending.isEmpty else { return [] }
        let count = pending.count
        let lookahead = Self.window - Self.block
        let pad = (Self.block - count % Self.block) % Self.block + lookahead
        pending += repeatElement(0, count: pad)
        let result = drain(keeping: lookahead)
        pending.removeAll(keepingCapacity: true)
        return Array(result.prefix(count))
    }

    private func drain(keeping hold: Int) -> [Float] {
        precondition(hold >= Self.window - Self.block)
        let count = max(0, pending.count - hold) / Self.block * Self.block
        guard count > 0 else { return [] }
        var result = [Float]()
        result.reserveCapacity(count)
        pending.withUnsafeBufferPointer { mic in
            for offset in stride(from: 0, to: count, by: Self.frame) {
                for j in 0..<Self.frame {
                    let at = start + offset + Self.lead + j
                    let i = at & Self.mask
                    render[j] = stamps[i] == at ? reference[i] : 0
                }
                sufler_echo_process(state, render, mic.baseAddress!.advanced(by: offset), &processed)
                result += processed
                if result.count % Self.block == 0 {
                    let base = result.count - Self.block
                    reduceResidual(mic.baseAddress!.advanced(by: base), at: start + base, output: &result, base: base)
                }
            }
        }
        pending.removeFirst(count)
        start += count
        return result
    }

    // At high speaker levels, the Mac's playback processing can leave an
    // audible copy even after AEC3. Compare the raw mic with time-shifted
    // playback, independent of polarity and volume. A simultaneous second
    // voice reduces correlation, so leave uncorrelated speech alone.
    private func reduceResidual(_ mic: UnsafePointer<Float>, at time: Int, output: inout [Float], base: Int) {
        var target: Float = 1
        let n = Self.window
        var energy: Float = 0
        vDSP_svesq(mic, 1, &energy, vDSP_Length(n))
        if energy > Float(n) * 1e-7 {
            let (similarity, coupling) = correlation(mic, energy: energy, at: time)
            let residual = vDSP.sumOfSquares(output[base...])
            // Keep the postfilter armed for 800 ms after a strong echo.
            if similarity > 0.65 && coupling > 0.49 { loudHold = 20 }
            // At high volume brief consonants and reflections can break a
            // match even though there is no second talker. Bridge up to
            // 120 ms of weak residual, releasing on independent speech.
            if similarity > 0.62 && loudHold > 0 { echoTail = 4 }
            let independent = similarity < (localHold > 0 ? 0.74 : 0.56)
            let audible = residual > max(energy * 0.009, Float(Self.block) * 0.00006)
            if independent && audible { localHold = 12 }
            if similarity > 0.72 { localHold = max(0, localHold - 3) }
            if loudHold > 0 {
                let threshold: Float = localHold > 0 && audible ? 0.72 : 0.31
                let amount = min(1, max(0, (similarity - threshold) / 0.18))
                let tail = echoTail > 0 && localHold == 0 && !audible
                target = tail ? 0.001 : 1 - amount * 0.999
            }
        }
        echoTail = max(0, echoTail - 1)
        loudHold = max(0, loudHold - 1)
        localHold = max(0, localHold - 1)
        guard target != 1 || gain != 1 else { return }
        let step = (target - gain) / 80
        for i in 0..<Self.block {
            if i < 80 { gain += step }
            output[base + i] *= gain
        }
        gain = target
    }

    private func correlation(_ mic: UnsafePointer<Float>, energy: Float, at time: Int) -> (Float, Float) {
        let n = Self.window
        var active = false
        for j in history.indices {
            let t = time - Self.maxLag + j
            let i = t & Self.mask
            let x = stamps[i] == t ? reference[i] : 0
            history[j] = x
            if abs(x) > 0.001 { active = true }
        }
        guard active else { return (0, 0) }
        // Positive filter stride computes correlation for every lag from
        // +110 to -20 ms. Update the render energy as the window moves.
        vDSP_conv(history, 1, mic, 1, &dots, 1, vDSP_Length(Self.search), vDSP_Length(n))
        var power = history.prefix(n).reduce(0.0) { $0 + Double($1 * $1) }
        var best: Double = 0, coupling: Double = 0
        for j in dots.indices {
            if j > 0 {
                let add = history[j + n - 1], remove = history[j - 1]
                power += Double(add * add) - Double(remove * remove)
            }
            if power > Double(n) * 1e-7 {
                let score = Double(dots[j] * dots[j]) / power
                if score > best {
                    best = score
                    coupling = abs(Double(dots[j])) / power
                }
            }
        }
        return (sqrt(Float(best) / energy), Float(coupling))
    }
}
