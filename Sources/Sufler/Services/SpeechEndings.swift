import Foundation

/// A final decode can turn an unstressed ending back into the dictionary
/// form. Change only a terminal noun with a clear case governor. Do not
/// rewrite a speaker's wording, typed text, slide text or stored meetings.
enum SpeechEndings {
    private static let countries: Set<String> = {
        let locale = Locale(identifier: "ru_RU")
        return Set(Locale.Region.isoRegions.compactMap { locale.localizedString(forRegionCode: $0.identifier) })
    }()

    private static let genitive: Set<String> = [
        "без", "для", "до", "из", "после", "вместо", "от", "у", "около", "ради", "против", "кроме",
        "стоимость", "срок", "сроки", "сроков", "цена", "цель", "этапы", "условия", "роль",
        "основы", "принципы", "методы", "метод", "история", "причины", "виды", "пример", "примеры",
        "столица", "столицу", "столицей", "валюта", "валюту", "президент", "население", "флаг",
        "площадь", "территория", "территории", "экономика", "границы", "правительство", "сборная"
    ]
    private static let dative: Set<String> = ["по", "к", "ко", "согласно", "благодаря"]
    private static let prepositional: Set<String> = ["о", "об", "при"]
    private static let terminal = try! NSRegularExpression(
        pattern: #"(?<![\p{L}\p{N}-])([А-Яа-яЁё]+)\s+([А-Яа-яЁё][а-яё]{2,}и[яе])(?:[.!?])?$"#)

    static func repair(_ text: String, hypotheses: [String]) -> String {
        guard let match = terminal.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let head = Range(match.range(at: 1), in: text),
              let noun = Range(match.range(at: 2), in: text) else { return text }
        let governor = text[head].lowercased()
        let word = String(text[noun])
        let ending: String
        if genitive.contains(governor) {
            ending = word.hasSuffix("ие") ? "я" : "и"
        } else if dative.contains(governor) {
            ending = word.hasSuffix("ие") ? "ю" : "и"
        } else if prepositional.contains(governor) {
            ending = "и"
        } else {
            return text
        }
        let candidate = String(word.dropLast()) + ending
        if word.first?.isUppercase == true {
            // Do not decline brands, quoted labels, people's names or unknown proper nouns.
            guard word.hasSuffix("ия"), countries.contains(word) else { return text }
        } else {
            // For general vocabulary require acoustic evidence from this very
            // phrase. A spelling rule alone is insufficient ("другие", etc.).
            let expected = [governor, candidate]
            guard hypotheses.contains(where: {
                QuestionGate.words($0).suffix(2).elementsEqual(expected)
            }) else { return text }
        }
        return text.replacingCharacters(in: noun, with: candidate)
    }
}
