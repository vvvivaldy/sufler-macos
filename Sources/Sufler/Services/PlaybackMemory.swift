import Foundation

/// 8 s of 16 kHz mono playback only. Use both a sample limit and a clock:
/// a stopped audio device may deliver no callbacks for a long time.
struct PlaybackMemory {
    static let seconds = 8
    private static let capacity = 16_000 * seconds
    private var ring = [Float](repeating: 0, count: capacity)
    private var cursor = 0
    private var count = 0
    private var last: TimeInterval?

    mutating func append(_ samples: [Float], at now: TimeInterval) {
        guard !samples.isEmpty else { return }
        if let last {
            let gap = max(0, now - last - Double(samples.count) / 16_000)
            if gap >= Double(Self.seconds) { clear() }
            else if gap > 0.1 { insert([Float](repeating: 0, count: Int(gap * 16_000))) }
        }
        insert(samples)
        last = now
    }

    private mutating func insert(_ samples: [Float]) {
        let n = min(Self.capacity, samples.count)
        let tail = min(n, Self.capacity - cursor)
        ring.replaceSubrange(cursor..<(cursor + tail), with: samples.suffix(n).prefix(tail))
        if n > tail { ring.replaceSubrange(0..<(n - tail), with: samples.suffix(n - tail)) }
        cursor = (cursor + n) % Self.capacity
        count = min(count + n, Self.capacity)
    }

    mutating func expire(at now: TimeInterval) {
        if let last, now - last >= Double(Self.seconds) { clear() }
    }

    mutating func take(at now: TimeInterval) -> [Float] {
        defer { clear() }
        guard let last, now - last < Double(Self.seconds) else { return [] }
        let n = min(count, Self.capacity - Int(max(0, now - last) * 16_000))
        guard n > 0 else { return [] }
        if n <= cursor { return Array(ring[(cursor - n)..<cursor]) }
        return Array(ring.suffix(n - cursor) + ring.prefix(cursor))
    }

    mutating func clear() {
        count = 0
        cursor = 0
        last = nil
        ring.withUnsafeMutableBufferPointer { $0.update(repeating: 0) }
    }
}
