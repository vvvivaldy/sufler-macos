import Foundation

struct Passage: Equatable {
    let source: String
    let text: String
    let relevant: Bool
}

struct MaterialIndex {
    private struct Chunk {
        let name: String
        let text: String
        let counts: [String: Int]
        let length: Double
    }
    private var chunks: [Chunk] = []
    private var occurrences: [String: Int] = [:]
    private var avgLength = 1.0

    init(_ files: [Material] = []) {
        var length = 0.0
        for file in files {
            let name = String(file.name.prefix(120))
            let title = Self.tokens(name)
            for section in Self.sections(file.text) {
                let words = Self.tokens(section) + title
                let counts = words.reduce(into: [String: Int]()) { $0[$1, default: 0] += 1 }
                for key in counts.keys { occurrences[key, default: 0] += 1 }
                chunks.append(Chunk(name: name, text: section, counts: counts, length: Double(words.count)))
                length += Double(words.count)
            }
        }
        avgLength = max(1, length / Double(max(1, chunks.count)))
    }

    private static let stop: Set<String> = Set(
        """
        при для без это этой этот этом того чтобы или если так как что почему какой какие какая каких каком
        когда кто где вас ваш наша наши нашего меня еще вот могу можем можно нужно можете могли нас чем его
        уже будет есть про все мне тебя вам она они тут кто мне пожалуйста подскажите скажите расскажите
        объясните значит чего такой тоже сколько вообще например давайте хотим добрый день давайте
        """.split(whereSeparator: \.isWhitespace).map(String.init))
    private static let endings = [
        "иями", "ение", "ения", "ению", "ений", "ениями", "ами", "ями", "ого", "его", "ому", "ему", "ыми", "ими", "ую",
        "ая", "ый", "ого", "ые", "ой", "ий", "ом", "ам", "ах", "ях", "ов", "ев", "ся", "ие", "ии", "ей", "ем", "ет",
        "им", "ия", "ию", "ям", "ий", "ая", "ое", "ый", "ую", "ют", "ешь", "ить", "ать", "ять", "у", "ы", "а", "я", "о",
        "и", "е", "ь",
    ]
    private static let families: [[String]] = [
        ["цен", "стоим", "стоит", "прайс", "тариф", "бюджет", "оплат", "обойдет", "заплат"],
        ["срок", "времен", "длит", "продолжительн", "займ", "заним", "дней", "недел", "месяц", "время"],
        ["внедр", "запуск", "подключ", "интеграц", "настройк"],
        ["команд", "пользовател", "сотрудник", "человек", "людей", "коллег"],
        ["скидк", "дисконт"], ["поддержк", "сервис", "сопровожд"], ["обуч", "тренинг", "инструктаж"],
        ["расторг", "отказ", "возврат", "отмен"], ["безопасн", "защит", "шифров"],
    ]

    static func tokens(_ text: String) -> [String] {
        var out: [String] = []
        for part in text.normalized.split(whereSeparator: { !$0.isLetter && !$0.isNumber }) {
            var word = String(part)
            if stop.contains(word) || (word.count < 3 && !word.contains(where: \.isNumber)) { continue }
            if let family = families.firstIndex(where: { $0.contains(where: { word.hasPrefix($0) }) }) {
                out.append("=\(family)")
            }
            if word.count > 4, let tail = endings.first(where: { word.hasSuffix($0) && word.count - $0.count >= 3 }) {
                word.removeLast(tail.count)
            }
            out.append(word)
        }
        return out
    }

    static func sections(_ text: String) -> [String] {
        var result: [String] = []
        var buffer = ""
        for line in text.split(whereSeparator: \.isNewline) {
            var rest = line[...]
            while !rest.isEmpty {
                let part = rest.prefix(750)
                let end =
                    part.endIndex == rest.endIndex
                    ? part.endIndex : (part.suffix(180).lastIndex(where: \.isWhitespace) ?? part.endIndex)
                let piece = String(rest[..<end]).clean
                if buffer.count + piece.count > 900 || (buffer.count > 450 && piece.hasPrefix("#")) {
                    result.append(buffer)
                    buffer = ""
                }
                if !piece.isEmpty { buffer += (buffer.isEmpty ? "" : "\n") + piece }
                rest = rest[end...]
                if rest.first?.isWhitespace == true { rest = rest.dropFirst() }
            }
        }
        if !buffer.isEmpty { result.append(buffer) }
        return result
    }

    /// BM25 with less weight for context and expanded terms.
    func search(_ question: String, context: String = "", limit: Int = 4) -> [Passage] {
        guard !chunks.isEmpty else { return [] }
        let query = Set(Self.tokens(question))
        let secondary = Set(Self.tokens(String(context.suffix(360)))).subtracting(query)
        let terms = query.union(secondary)
        var scored: [(Int, Double)] = []
        for (i, c) in chunks.enumerated() {
            var score = 0.0
            for term in terms {
                guard let count = c.counts[term], let n = occurrences[term] else { continue }
                let idf = log(1 + (Double(chunks.count - n) + 0.5) / (Double(n) + 0.5))
                let tf = Double(count)
                let weight = (term.hasPrefix("=") ? 0.6 : 1.0) * (query.contains(term) ? 1.0 : 0.22)
                score += weight * idf * tf * 2.2 / (tf + 1.2 * (0.25 + 0.75 * c.length / avgLength))
            }
            if score > 0 || chunks.count <= limit { scored.append((i, score)) }
        }
        return scored.sorted { $0.1 == $1.1 ? $0.0 < $1.0 : $0.1 > $1.1 }.prefix(limit).map { i, score in
            let c = chunks[i]
            return Passage(source: c.name, text: c.text, relevant: score > 0)
        }
    }
}
