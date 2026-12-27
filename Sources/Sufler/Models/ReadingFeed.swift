import Foundation

/// A display cursor only. Generation and saving always use the complete hints.
struct ReadingFeed {
    private(set) var items: [Hint] = []
    private(set) var index = 0
    private(set) var prefix = ""
    private var lastWordAt: TimeInterval?
    var active: Hint? {
        guard items.indices.contains(index) else { return nil }
        var hint = items[index]
        hint.body = prefix
        return hint
    }
    var hasNext: Bool { index + 1 < items.count }
    var hasWords: Bool { items.indices.contains(index) && prefix != items[index].body }
    var pending: Bool { hasWords || hasNext }

    mutating func update(_ hints: [Hint], instant: Bool, now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        let oldID = active?.id
        items = hints
        guard !items.isEmpty else {
            index = 0
            lastWordAt = nil
            prefix = ""
            return
        }
        if instant {
            finish(now: now)
        } else if !items.indices.contains(index) || items[index].id != oldID {
            // A skipped turn may remove the current (last) draft.
            if index >= items.count { finish(now: now) }
            else {
                prefix = ""
                step(now: now)
            }
        } else if !items[index].body.hasPrefix(prefix) {
            // A locally retrieved excerpt has been replaced by the model.
            prefix = ""
            step(now: now)
        } else if prefix.isEmpty && hasWords {
            step(now: now)
        } else if hasWords {
            // Streaming deltas can split a single Russian word. Complete the
            // visible word immediately without advancing to the next one.
            let continuation = items[index].body.dropFirst(prefix.count).prefix { !$0.isWhitespace }
            if !continuation.isEmpty {
                prefix += continuation
                lastWordAt = now
            }
        }
    }

    mutating func step(now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard pending else { return }
        if !hasWords {
            index += 1
            prefix = ""
        }
        let text = items[index].body
        var tail = text.dropFirst(prefix.count)
        // Keep a bullet marker with the word that follows it.
        while let first = tail.first, first.isWhitespace || first == "•" {
            prefix.append(tail.removeFirst())
        }
        prefix += tail.prefix(while: { !$0.isWhitespace })
        lastWordAt = prefix.isEmpty ? nil : now
    }

    mutating func reveal(_ position: Int) {
        guard items.indices.contains(position) else { return }
        index = position
        prefix = items[position].body
        lastWordAt = ProcessInfo.processInfo.systemUptime
    }

    mutating func finish(now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        index = max(0, items.count - 1)
        prefix = items.last?.body ?? ""
        lastWordAt = prefix.isEmpty ? nil : now
    }

    func delay(at speed: Double, now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> TimeInterval {
        // Time already spent reading between turns counts toward the gap.
        guard hasWords else { return max(0, 1.1 - (now - (lastWordAt ?? now))) }
        return 60 / min(480, max(90, speed))
    }
}
