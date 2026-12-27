import Foundation

/// A microphone cue is a sequence of whole words near the beginning of a turn.
/// Never drop a configured word or skip arbitrary speech between words. In
/// particular "не" must not turn a denial into a request.
struct ReadingCue {
    static let defaults = ["Так, вопрос", "Зачитываю вопрос", "Следующий вопрос"]

    static func unique(_ phrases: [String]) -> [String] {
        var seen = Set<[String]>()
        return phrases.compactMap { phrase in
            let words = QuestionGate.words(phrase)
            guard !words.isEmpty, seen.insert(words).inserted else { return nil }
            return phrase.compactSpaces
        }
    }

    private static let lead: Set<String> = [
        "а", "и", "ну", "так", "итак", "чтож", "вот", "теперь", "сейчас", "я",
        "давайте", "давай", "ладно", "хорошо", "окей", "ок", "значит", "тогда", "да", "э", "эм"
    ]
    private static let insertions: Set<String> = [
        "вот", "же", "ну", "сейчас", "теперь", "я", "вам", "еще", "раз", "пожалуйста",
        "наш", "нашу", "наше", "наши", "ваш", "вашу", "ваше", "ваши", "мой", "мою", "мое", "мои",
        "этот", "эту", "это", "эти", "такой", "такую", "такое", "следующий", "следующую", "следующее",
        "первый", "первое", "первую", "второй", "второе", "вторую", "третий", "третье", "третью", "э", "эм"
    ]

    private let patterns: [[String]]
    private var prefix: (text: String, at: Date)?
    private(set) var deadline: Date?

    init(phrases: [String] = defaults) {
        patterns = Self.unique(phrases).map(QuestionGate.words).sorted { $0.count > $1.count }
    }

    mutating func extend() { deadline = Date().addingTimeInterval(10) }

    private enum Match {
        case none, partial, complete(String)
    }

    private func match(_ text: String) -> Match {
        guard !patterns.isEmpty else { return .none }
        // Keep indices into the original transcript. Numbers, formula signs,
        // case and punctuation in the question must survive cue removal.
        let tokens = text.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        let words = tokens.map { String($0).normalized }
        var starts: [Int] = []
        var pos = 0
        while pos < words.count && pos <= 5 {
            starts.append(pos)
            if words[pos] == "что", pos + 1 < words.count, ["ж", "же"].contains(words[pos + 1]) {
                pos += 2
            } else if Self.lead.contains(words[pos]) {
                pos += 1
            } else { break }
        }
        var partial = false
        for pattern in patterns {
            for start in starts where words[start] == pattern[0] {
                var i = start + 1
                var target = 1
                var extras = 0
                while target < pattern.count && i < words.count {
                    if words[i] == pattern[target] {
                        target += 1
                    } else if extras < 2 && Self.insertions.contains(words[i]) {
                        extras += 1
                    } else { break }
                    i += 1
                }
                if target == pattern.count {
                    let remainder = text[tokens[i - 1].endIndex...].drop {
                        $0.isWhitespace || ".,:;!?…—–".contains($0)
                    }
                    return .complete(String(remainder).clean)
                }
                if i == words.count { partial = true }
            }
        }
        return partial ? .partial : .none
    }

    /// The editor and interim microphone transcripts preview the same rules.
    func remainder(_ text: String) -> String? {
        if case .complete(let rest) = match(text) { return rest }
        return nil
    }

    private func combined(_ text: String, at: Date) -> String {
        guard let prefix, (0...2.5).contains(at.timeIntervalSince(prefix.at)) else { return text }
        return prefix.text + " " + text
    }

    func recognizes(_ text: String) -> Bool {
        remainder(combined(text, at: Date())) != nil || (prefix != nil && remainder(text) != nil)
    }

    mutating func receive(_ line: Utterance, list: Bool) -> String? {
        guard line.speaker == .me else { return nil }
        let text = combined(line.text, at: line.at)
        prefix = nil
        // Navigation remains available even when reading cues are disabled.
        if list && ScreenPage.isListCommand(line.text) {
            deadline = nil
            return line.text
        }
        var result = match(text)
        if case .none = result, text != line.text { result = match(line.text) }
        if case .complete(let rest) = result {
            deadline = rest.isEmpty ? line.at.addingTimeInterval(10) : nil
            return rest.isEmpty ? nil : rest
        }
        if let until = deadline {
            deadline = nil
            if until >= line.at { return line.text }
        }
        if case .partial = result { prefix = (text, line.at) }
        return nil
    }
}
