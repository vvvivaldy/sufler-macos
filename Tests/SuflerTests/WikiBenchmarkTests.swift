import XCTest

@testable import Sufler

/// Opt-in to avoid turning the default unit suite into a hardware-dependent
/// performance test. Use a Release build. Only WikiLiveTests uses the network.
final class WikiBenchmarkTests: XCTestCase {
    private static func metric(_ samples: [Double], _ p: Double) -> String {
        String(format: "%.4f", samples.sorted()[max(0, Int(ceil(Double(samples.count) * p)) - 1)])
    }

    private func compare(_ files: [Material], _ book: WikiBook) {
        let start = DispatchTime.now()
        let old = LegacyIndex(files)
        let second = DispatchTime.now()
        let inverted = MaterialIndex(files)
        let third = DispatchTime.now()
        let wiki = MaterialIndex(files, wiki: book)
        let end = DispatchTime.now()
        func ms(_ a: DispatchTime, _ b: DispatchTime) -> Double {
            Double(b.uptimeNanoseconds - a.uptimeNanoseconds) / 1e6
        }
        let sizes = [ms(start, second), ms(second, third), ms(third, end)]
        print("WIKI-BUILD-MS", files.count, sizes, "notes", book.notes.count)
        let names = ["previous", "inverted", "wiki"]
        let modes: [(String) -> [Passage]] = [
            { old.search($0) }, { inverted.search($0) }, { wiki.search($0) },
        ]
        let all = WikiFixture.cases
        let questions = [
            ("literal", all.map(\.literal)), ("mixed", WikiFixture.mixed),
            ("paraphrase", all.map(\.question)),
        ]
        let queries = questions.flatMap(\.1)
        XCTAssertEqual(WikiFixture.mixed.count, all.count)
        var times = [[Double]](repeating: [], count: 3)
        var checksum = 0
        // Rotate which implementation goes first. One unmeasured warm-up pass.
        for r in 0...8 {
            for i in queries.indices {
                for j in 0...2 {
                    let method = (r + i + j) % 3
                    let a = DispatchTime.now()
                    let hits = modes[method](queries[i])
                    let b = DispatchTime.now()
                    if r > 0 { times[method].append(ms(a, b)) }
                    checksum += hits.reduce(0) { $0 + $1.text.utf8.count }
                }
            }
        }
        // A separate high-overlap stress case, including ongoing dialogue.
        // This forces thousands of posting hits even in the sparse index.
        if files.count == 5000 {
            let recent =
                "Расскажите о работе сотрудников. У нас координатор смены следит за учётом. Планируются поставка, контроль, обновление и закрытие."
            let broad = "Кто ответственный за документы и какая операция отмечена в журнале?"
            let crowded: [() -> [Passage]] = [
                { old.search(broad, context: recent) }, { inverted.search(broad, context: recent) },
                { wiki.search(broad, context: recent) },
            ]
            var stress = [[Double]](repeating: [], count: 3)
            for r in 0...45 {
                for j in 0...2 {
                    let method = (r + j) % 3
                    let a = DispatchTime.now()
                    let hits = crowded[method]()
                    let b = DispatchTime.now()
                    if r > 0 { stress[method].append(ms(a, b)) }
                    checksum += hits.reduce(0) { $0 + $1.text.utf8.count }
                }
            }
            for m in names.indices {
                print(
                    "WIKI-COMMON-MS", names[m], "p50", Self.metric(stress[m], 0.5), "p95", Self.metric(stress[m], 0.95))
            }
        }
        XCTAssertGreaterThan(checksum, 0)
        for (m, search) in modes.enumerated() {
            print(
                "WIKI-SEARCH-MS", files.count, names[m], times[m].count,
                "p50", Self.metric(times[m], 0.50), "p95", Self.metric(times[m], 0.95))
            for (label, set) in questions {
                var one = 0
                var four = 0
                var misses: [Int] = []
                for (i, sample) in all.enumerated() {
                    let results = search(set[i])
                    if let pos = results.firstIndex(where: { $0.text == sample.text && $0.text.contains(sample.fact) })
                    {
                        four += 1
                        if pos == 0 { one += 1 }
                    } else {
                        misses.append(i)
                    }
                }
                print(
                    "WIKI-RECALL", files.count, names[m], label,
                    "top1", one, "top4", four, "of", all.count, "missing", misses)
            }
        }
    }

    func testRetrievalBenchmark() throws {
        guard ProcessInfo.processInfo.environment["SUFLER_WIKI_BENCH"] == "1" else {
            throw XCTSkip("Opt-in timing with locally persisted synthetic wiki")
        }
        let book = try JSONDecoder().decode(WikiBook.self, from: Data(contentsOf: WikiLiveTests.sampleURL))
        XCTAssertEqual(book.notes.count, WikiFixture.files.count)
        compare(WikiFixture.files, book)
        // Scale only. Additional rows use deterministic aliases so that
        // benchmarking thousands of pages doesn't burn a subscription.
        var large = WikiFixture.files
        var expanded = book
        let subjects = ["питомник", "планетарий", "кафе", "оранжерея", "цех", "склад", "рынок", "музей"]
        let actions = [
            "инвентаризация", "поставка", "замена", "утилизация", "контроль", "закрытие", "сдача", "обновление",
        ]
        for n in large.count..<5000 {
            let topic = subjects[n % subjects.count]
            let action = actions[(n / subjects.count) % actions.count]
            let text =
                "Объект номер \(n) — \(topic). В журнале отмечена операция «\(action)». В работе участвуют \(1+n%14) сотрудников. Ответственный за документы — координатор смены."
            let item = WikiFixture.material(n, text)
            large.append(item)
            let note = WikiBook.Note(
                document: item.id, revision: MaterialLibrary.revision(item), start: 0, anchor: 0,
                name: item.name, title: "\(action) объекта \(n)", topic: topic,
                summary: "Запись о мероприятии и количестве работников на участке.",
                terms: ["расписание", "учёт", "ответственный", "регламент"],
                queries: ["Кто ведёт журнал?", "Какая операция проведена?", "Сколько людей на смене?"])
            expanded.notes[note.id] = note
            if large.count == 1000 || large.count == 5000 { compare(large, expanded) }
        }
    }
}

// Frozen full-scan BM25 control from 2.0.1. Same section and token logic.
private struct LegacyIndex {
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
            let title = MaterialIndex.tokens(name)
            for section in MaterialIndex.sections(file.text) {
                let words = MaterialIndex.tokens(section) + title
                let counts = words.reduce(into: [String: Int]()) { $0[$1, default: 0] += 1 }
                for key in counts.keys { occurrences[key, default: 0] += 1 }
                chunks.append(Chunk(name: name, text: section, counts: counts, length: Double(words.count)))
                length += Double(words.count)
            }
        }
        avgLength = max(1, length / Double(max(1, chunks.count)))
    }

    /// BM25 with less weight for context and expanded terms.
    func search(_ question: String, context: String = "", limit: Int = 4) -> [Passage] {
        guard !chunks.isEmpty else { return [] }
        let query = Set(MaterialIndex.tokens(question))
        let secondary = Set(MaterialIndex.tokens(String(context.suffix(360)))).subtracting(query)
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
