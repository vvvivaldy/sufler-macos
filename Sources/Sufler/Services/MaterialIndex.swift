import Foundation

struct Passage: Equatable {
    let source: String
    let text: String
    let relevant: Bool

    /// A sparse semantic hit is a candidate, not enough to show an answer.
    /// Require visible overlap in a short, unmodified original excerpt.
    func excerpt(for question: String) -> Passage? {
        guard relevant else { return nil }
        let terms = MaterialIndex.topicTerms(question)
        guard !terms.isEmpty else { return nil }
        let best = text.components(separatedBy: .newlines).map { line -> (String, Int) in
            let part = line.compactSpaces
            let short = String(part.prefix(200))
            let overlap = Set(MaterialIndex.tokens(short)).intersection(terms).count
            return (short + (part.count > 200 ? "…" : ""), overlap)
        }.max { $0.1 < $1.1 }
        guard let best, best.1 >= min(2, terms.count), best.1 * 3 >= terms.count * 2 else { return nil }
        return Passage(source: source, text: best.0, relevant: true)
    }
}

struct MaterialIndex {
    private struct Chunk {
        let name: String
        let text: String
    }

    private struct Hit {
        let index: Int
        let weight: Double
    }

    private var chunks: [Chunk] = []
    private var original: [String: [Hit]] = [:]
    private var semantic: [String: [Hit]] = [:]
    private var related: [Int: [Int]] = [:]
    private var conflicting: [Int: [Int]] = [:]

    init(_ files: [Material] = [], wiki: WikiBook = WikiBook()) {
        self.init(library: MaterialLibrary(files), wiki: wiki)
    }

    init(library: MaterialLibrary, wiki: WikiBook = WikiBook()) {
        // BM25 length normalisation and IDF only depend on the collection.
        // Store their product once. A query visits only matching postings.
        var lengths: [Double] = []
        var anchors: [String: Int] = [:]
        for part in library.parts {
            if Task.isCancelled { return }
            let title = Self.tokens(part.name)
            let start = chunks.count
            for section in part.sections {
                let index = chunks.count
                chunks.append(Chunk(name: part.name, text: section))
                let tokens = Self.tokens(section) + title
                lengths.append(Double(tokens.count))
                let counts = tokens.reduce(into: [String: Int]()) { $0[$1, default: 0] += 1 }
                for (term, tf) in counts {
                    original[term, default: []].append(Hit(index: index, weight: Double(tf)))
                }
            }
            guard let page = wiki.notes[part.id], page.id == part.id, page.revision == part.revision,
                  part.sections.indices.contains(page.anchor) else { continue }
            let anchor = start + page.anchor
            anchors[part.id] = anchor
            // The LLM supplies alternative phrasings and concepts, never
            // the answer itself. A match always points at original text.
            let words = Set(Self.tokens(page.words))
            for term in Self.features(words) {
                semantic[term, default: []].append(Hit(index: anchor, weight: 1))
            }
        }
        // A topic can connect facts that have no common wording with
        // the question. Use the synthesis for routing, original text for proof.
        for group in wiki.syntheses.values {
            let ids = group.members.compactMap { anchors[$0] }
            guard ids.count == group.members.count, !ids.isEmpty else { continue }
            for i in ids {
                if ids.count <= 8 { related[i] = ids }
                if !group.conflict.isEmpty { conflicting[i] = ids }
            }
            for term in Self.features(Set(Self.tokens(group.summary + " " + group.conflict))) {
                for id in ids { semantic[term, default: []].append(Hit(index: id, weight: 0.26)) }
            }
        }
        let mean = max(1, lengths.reduce(0, +) / Double(max(1, lengths.count)))
        let total = chunks.count
        func idf(_ n: Int, of count: Int) -> Double {
            log(1 + (Double(count - n) + 0.5) / (Double(n) + 0.5))
        }
        for term in original.keys {
            let hits = original[term]!
            let scale = idf(hits.count, of: total) * (term.hasPrefix("=") ? 0.6 : 1)
            original[term] = hits.map { hit in
                let norm = 1.2 * (0.25 + 0.75 * lengths[hit.index] / mean)
                return Hit(index: hit.index, weight: scale * hit.weight * 2.2 / (hit.weight + norm))
            }
        }
        for term in semantic.keys {
            let hits = semantic[term]!
            var unique: [Int: Double] = [:]
            for hit in hits { unique[hit.index] = max(unique[hit.index] ?? 0, hit.weight) }
            let scale = idf(unique.count, of: anchors.count) * (term.hasPrefix("~") ? 0.48 : 0.86)
            semantic[term] = unique.map { Hit(index: $0.key, weight: scale * $0.value) }
        }
    }

    // Prefix features add light inflection tolerance to the model's aliases.
    // Quantities, codes and prices must be present in the primary source.
    private static func features(_ words: Set<String>) -> Set<String> {
        var result = Set<String>()
        for term in words where term.count > 2 && term.allSatisfy(\.isLetter) {
            result.insert(term)
            if term.count >= 5 { result.insert("~" + term.prefix(5)) }
        }
        return result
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

    /// Lexical evidence for immediate UI decisions. Keep synonyms and
    /// weak terms available to the full retrieval and generation pipeline.
    private static let instructions = Set(tokens("""
        ответьте назовите перечислите опишите сформулируйте укажите приведите объясните смотрите давайте
        следующий предыдущий последний вопрос задание пункт номер теперь первый второй третий четвертый
        пятый шестой седьмой восьмой девятый десятый основные понятие принципы примеры такое представляет
        заключается значит подразумевается прямо скажите пожалуйста итак
        """))

    static func topicTerms(_ text: String) -> Set<String> {
        Set(tokens(text).filter { $0.count >= 4 && $0.allSatisfy(\.isLetter) && !instructions.contains($0) })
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

    func search(_ question: String, context: String = "", limit: Int = 4) -> [Passage] {
        guard !chunks.isEmpty, limit > 0 else { return [] }
        let query = Set(Self.tokens(question))
        let secondary = Set(Self.tokens(String(context.suffix(360)))).subtracting(query)
        var scores = [Double](repeating: 0, count: chunks.count)
        var matches: [Int] = []
        func add(_ id: Int, _ amount: Double) {
            if scores[id] == 0 { matches.append(id) }
            scores[id] += amount
        }
        func collect(_ terms: Set<String>, weight: Double) {
            for term in terms {
                for hit in original[term] ?? [] { add(hit.index, hit.weight * weight) }
            }
            if !semantic.isEmpty {
                for term in Self.features(terms) {
                    for hit in semantic[term] ?? [] { add(hit.index, hit.weight * weight) }
                }
            }
        }
        collect(query, weight: 1)
        // Expand only from the strongest direct hit, before considering
        // dialogue context. Do not cascade through unrelated topics.
        if !related.isEmpty, let first = matches.max(by: {
            scores[$0] == scores[$1] ? $0 > $1 : scores[$0] < scores[$1]
        }), let neighbors = related[first] {
            for id in neighbors where id != first { add(id, scores[first] * 0.18) }
        }
        collect(secondary, weight: 0.22)
        if chunks.count <= limit {
            for i in chunks.indices where scores[i] == 0 { matches.append(i) }
        }
        // Keep only the best few instead of sorting every document.
        var best: [Int] = []
        for i in matches {
            if best.count == limit, let last = best.last,
               scores[last] > scores[i] || (scores[last] == scores[i] && last < i) { continue }
            let rank = best.firstIndex { scores[$0] < scores[i] || (scores[$0] == scores[i] && i < $0) }
            best.insert(i, at: rank ?? best.count)
            if best.count > limit { best.removeLast() }
        }
        if limit > 1, let first = best.first, scores[first] > 0, let group = conflicting[first],
           let alternate = group.filter({ $0 != first }).max(by: { scores[$0] < scores[$1] }),
           !best.contains(alternate) {
            if best.count == limit { best.removeLast() }
            best.append(alternate)
        }
        return best.map { i in
            Passage(source: chunks[i].name, text: chunks[i].text, relevant: scores[i] > 0)
        }
    }
}
