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
    private static let hold = 1_280
    private static let mask = 32_767
    private var reference = [Float](repeating: 0, count: mask + 1)
    private var stamps = [Int](repeating: .min, count: mask + 1)
    private var render = [Float](repeating: 0, count: frame)
    private var processed = [Float](repeating: 0, count: frame)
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
        let pad = (Self.frame - count % Self.frame) % Self.frame
        pending += repeatElement(0, count: pad)
        return Array(drain(keeping: 0).prefix(count))
    }

    private func drain(keeping hold: Int) -> [Float] {
        let count = max(0, pending.count - hold) / Self.frame * Self.frame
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
            }
        }
        pending.removeFirst(count)
        start += count
        return result
    }
}
