import Foundation

/// A display cursor only. Generation and saving always use the complete hints.
struct ReadingFeed {
    private(set) var items: [Hint] = []
    private(set) var index = 0
    private(set) var prefix = ""
    var active: Hint? {
        guard items.indices.contains(index) else { return nil }
        var hint = items[index]
        hint.body = prefix
        return hint
    }
    var hasNext: Bool { index + 1 < items.count }
    var hasWords: Bool { items.indices.contains(index) && prefix != items[index].body }
    var pending: Bool { hasWords || hasNext }

    mutating func update(_ hints: [Hint], instant: Bool) {
        let oldID = active?.id
        items = hints
        guard !items.isEmpty else {
            index = 0
            prefix = ""
            return
        }
        if instant {
            finish()
        } else if !items.indices.contains(index) || items[index].id != oldID {
            // A skipped turn may remove the current (last) draft.
            if index >= items.count { finish() }
            else {
                prefix = ""
                step()
            }
        } else if !items[index].body.hasPrefix(prefix) {
            // A locally retrieved excerpt has been replaced by the model.
            prefix = ""
            step()
        } else if prefix.isEmpty && hasWords {
            step()
        }
    }

    mutating func step() {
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
    }

    mutating func finish() {
        index = max(0, items.count - 1)
        prefix = items.last?.body ?? ""
    }

    func delay(at speed: Double) -> TimeInterval {
        guard hasWords else { return 1.1 }
        return 60 / min(480, max(90, speed))
    }
}
