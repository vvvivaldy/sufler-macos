import Foundation

/// A meeting owns one selection. Images never enter Codable meeting objects.
struct ScreenMemory {
    private(set) var current: ScreenPage?
    private(set) var previous: ScreenPage?
    private var changedAt = Date.distantPast
    private var lastNumber: Int?
    private var listKey: String?
    private var submitted: String?
    private var lastSpeech: (text: String, date: Date)?
    private var lastAutomatic: (text: String, date: Date)?
    var hasList: Bool { current?.list.isEmpty == false }

    mutating func expire(at now: Date) {
        if now.timeIntervalSince(changedAt) > 25 { previous = nil }
    }

    mutating func pause() {
        // Retain de-duplication and the position in a list, never the pictures.
        current = nil
        previous = nil
        lastSpeech = nil
        lastAutomatic = nil
    }

    mutating func allowSpokenRetry() { lastAutomatic = nil }

    mutating func update(_ page: ScreenPage) -> CallInput? {
        let changed = current?.key != page.key
        if changed {
            if let current, !current.text.isEmpty || current.image != nil {
                previous = current
                changedAt = page.captured
            }
            let list = page.list
            let newList = list.isEmpty ? nil : ScreenPage.key(list.map { "\($0.number). \($0.text)" }.joined(separator: "\n"))
            if listKey != newList { lastNumber = nil }
            listKey = newList
        }
        current = page
        expire(at: page.captured)
        guard let question = page.question, submitted != page.key else { return nil }
        submitted = page.key
        if let prior = lastSpeech, abs(page.captured.timeIntervalSince(prior.date)) < 12,
           ScreenPage.sameQuestion(prior.text, question) { return nil }
        lastAutomatic = (question, page.captured)
        let line = Utterance(at: page.captured, speaker: .other, text: question)
        return CallInput(line: line, origin: .screen, screen: evidence(for: question, automatic: true))
    }

    mutating func spoken(_ line: Utterance, origin: QuestionOrigin) -> CallInput? {
        if let prior = lastAutomatic, abs(line.at.timeIntervalSince(prior.date)) < 14,
           ScreenPage.sameQuestion(prior.text, line.text) { return nil }
        lastSpeech = (line.text, line.at)
        expire(at: line.at)
        return CallInput(line: line, origin: origin, screen: evidence(for: line.text))
    }

    private mutating func select(_ phrase: String, in items: [ScreenPage.Item]) -> ScreenPage.Item? {
        guard !items.isEmpty else { return nil }
        let words = QuestionGate.words(phrase)
        let names = ["перв", "втор", "трет", "четверт", "пят", "шест", "седьм", "восьм", "девят", "десят"]
        let counts = ["один", "два", "три", "четыре", "пять", "шесть", "семь", "восемь", "девять", "десять"]
        guard ScreenPage.isListCommand(phrase) || words.contains(where: {
            $0.hasPrefix("вопрос") || $0.hasPrefix("пункт") || $0.hasPrefix("задан") ||
            $0.hasPrefix("ответьте") || $0.hasPrefix("номер")
        }) else { return nil }
        var number: Int?
        for word in words {
            if word.hasPrefix("последн") { number = items.last?.number; break }
            if word.hasPrefix("следующ") || word.hasPrefix("предыдущ") {
                if let index = items.firstIndex(where: { $0.number == lastNumber }) {
                    let target = index + (word.hasPrefix("следующ") ? 1 : -1)
                    if items.indices.contains(target) { number = items[target].number }
                }
                break
            }
            if let i = names.firstIndex(where: { word.hasPrefix($0) }) ?? counts.firstIndex(of: word) {
                number = i + 1
                break
            }
            if let i = Int(word) { number = i; break }
        }
        guard let item = items.first(where: { $0.number == number }) else { return nil }
        lastNumber = item.number
        return item
    }

    private mutating func evidence(for question: String, automatic: Bool = false) -> ScreenEvidence? {
        guard let page = current else { return nil }
        let phrase = question.normalized
        let comparing = ["предыдущ", "прошл", "до этого", "что изменил", "что поменял", "было раньше"]
            .contains(where: phrase.contains)
        let reference = automatic || comparing || ScreenPage.isListCommand(phrase) ||
            ["экран", "слайд", "показан", "здесь", "вот тут", "на нем", "это за", "демонстрац", "вот это"]
                .contains(where: phrase.contains)
        let item = automatic ? nil : select(question, in: page.list)
        let visual = ScreenPage.visual(question) || (reference && (ScreenPage.visual(page.text) ||
            page.text.count < 8 || comparing || phrase.contains("здесь") || phrase.contains("вот это")))
        var evidence = ScreenEvidence(text: String(page.text.prefix(2200)), selection: item?.text,
                                      previous: comparing ? previous.map { String($0.text.prefix(1400)) } : nil,
                                      isReferenced: reference || visual)
        if visual {
            if comparing, let image = previous?.image, page.image != nil { evidence.images.append(image) }
            if let image = page.image { evidence.images.append(image) }
        }
        return evidence
    }
}
