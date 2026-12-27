import Foundation

enum QuestionOrigin: String, Codable {
    case remote, reading, screen, rewind

    var title: String {
        switch self {
        case .remote: ""
        case .reading: "Мой вопрос"
        case .screen: "С экрана"
        case .rewind: "Из паузы"
        }
    }
}

/// Only the local channel may arm a cue. Ignore punctuation inserted by the
/// recognizer and tolerate a pause both inside the cue and after it.
struct ReadingCue {
    private var prefixAt: Date?
    private(set) var deadline: Date?
    mutating func extend() { deadline = Date().addingTimeInterval(10) }
    private static let lead = try! NSRegularExpression(
        pattern: #"(?i)^[\s\p{P}]*+(?:ну[\s\p{P}]+)?(?:так[\s\p{P}]+(?:вот[\s\p{P}]+)?(?:вопрос|следующий[\s\p{P}]+вопрос)|следующий[\s\p{P}]+вопрос)(?!\p{L})[\s\p{P}]*"#)
    static func remainder(_ text: String) -> String? {
        guard let match = lead.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range, in: text) else { return nil }
        return String(text[range.upperBound...]).clean
    }

    mutating func receive(_ line: Utterance, list: Bool) -> String? {
        guard line.speaker == .me else { return nil }
        let words = QuestionGate.words(line.text)
        if words == ["так"] || words == ["ну", "так"] {
            prefixAt = line.at
            return nil
        }
        let separate = prefixAt.map { (0...2.5).contains(line.at.timeIntervalSince($0)) } == true
        prefixAt = nil
        let text = separate && words.first == "вопрос" ? "Так " + line.text : line.text
        if let rest = Self.remainder(text) {
            deadline = nil
            if !rest.isEmpty { return rest }
            if list && words.contains("следующий") { return "Следующий вопрос" }
            deadline = line.at.addingTimeInterval(10)
            return nil
        }
        if let until = deadline {
            deadline = nil
            if until >= line.at { return line.text }
        }
        if list && ScreenPage.isListCommand(line.text) { return line.text }
        return nil
    }
}

struct CallInput {
    var line: Utterance
    var origin: QuestionOrigin = .remote
    var screen: ScreenEvidence?
    var explicit: Bool { origin != .remote || line.text.contains("?") || screen?.selection != nil }
    // ASR may end a complete spoken question with a period or exclamation
    // mark. Bypass only the wait, never the model's decision to answer.
    var canStartImmediately: Bool {
        explicit || (line.text.last.map { ".!".contains($0) } == true && QuestionGate.detect(line.text))
    }
    // Keep the user's fast model for text and simple charts. Use Astra for
    // comparing visuals or reading mathematical notation when available.
    func model(preferred: String, choices: [ModelChoice]) -> String {
        guard let screen, !screen.images.isEmpty else { return preferred }
        let math = screen.text.contains(where: { "=∫√÷×^≤≥±→".contains($0) })
        let detailed = ["сравни", "чертеж", "формул", "уравнен", "обосну", "докаж", "вычисли", "почему"]
            .contains(where: line.text.normalized.contains)
        if (screen.images.count > 1 || math || detailed) && choices.contains(where: { $0.id == "gpt-6.3-astra" }) {
            return "gpt-6.3-astra"
        }
        return preferred
    }
    var searchText: String {
        if let selection = screen?.selection { return selection }
        if let screen, origin == .screen || screen.isReferenced { return String(screen.text.prefix(1400)) }
        return line.text
    }
}

struct ScreenEvidence {
    var text: String
    var selection: String?
    var previous: String?
    var images: [Data] = []
    var isReferenced = false
    var tasks: [ScreenTask] = []
    var textDetail: Data?
}

struct ScreenPage {
    var text: String
    var image: Data?
    var textDetail: Data?
    var captured = Date()

    // Drop only whole lines of common conferencing chrome. Times, signs and
    // decimal points *inside* the actual exercise must remain significant.
    private static let chrome = try! NSRegularExpression(
        pattern: #"(?i)^(?:(?:запись|rec|встреча|длительность|время звонка)?\s*[•⏺●]?\s*\d{1,2}:\d\d(?::\d\d)?(?:\s*[ap]m)?|(?:участники|participants|чат|chat)\s*[(]?\d*[)]?|включить звук|выключить звук|демонстрация экрана|показывает экран|остановить показ|поднять руку|покинуть встречу|завершить вызов|вы говорите с выключенным микрофоном)$"#)

    // Word style previews are often read as "AaBb...?", even with
    // high confidence. Match the specimen or a *pair* of toolbar labels.
    private static let tools = try! NSRegularExpression(
        pattern: #"(?i)(?:[аa]{2}[бb]{2}[вb]?|aabbcc|(?:обычн\w*|без инте\w*|заголов\w*|вставка|разметка|рецензирование|главная|макет|конструктор|показать|участники|чат|поднять руку|отключить звук)\b.{0,28}\b(?:без инте\w*|заголов\w*|разметка|макет|рецензирование|вставка|главная|участники|чат|поднять руку|отключить звук)\b)"#)

    static func content(_ text: String) -> String {
        text.components(separatedBy: .newlines).map { raw in
            let line = raw.clean
            if line.hasSuffix("|"), !line.dropLast().contains("|") { return String(line.dropLast()).clean }
            return line
        }.filter { row in
            !row.isEmpty && !matches(chrome, row) && (!matches(tools, row) || startsTask(row))
        }.joined(separator: "\n")
    }

    static func key(_ text: String) -> String {
        let value = content(text).normalized.replacingOccurrences(of: #"(?<=\d)[.,](?=\d)"#,
                                                                  with: "·", options: .regularExpression)
        return value.filter { $0.isLetter || $0.isNumber || "+−-=/<>≈≤≥×÷%^∫√·".contains($0) }
    }
    var key: String { Self.key(text) }
    var lines: [String] {
        Self.content(text).replacingOccurrences(of: #"(?m)^(\d{1,2}[).])\n"#, with: "$1 ",
                                              options: .regularExpression).components(separatedBy: .newlines)
    }

    private static let enumeration = try! NSRegularExpression(
        pattern: #"(?i)^\s*(?:(?:вопрос|задание|пункт)\s*№?\s*)?(\d{1,2})\s*[.):]\s*(?!\d)(.+)$"#)
    private static let command = try! NSRegularExpression(
        pattern: #"(?i)^(?:(?:так|ну|и|а|итак|окей|ок|хорошо|ладно|теперь|ответьте|ответь|перейдем|на|к|давай|давайте|тогда|пожалуйста|возьмем|по|вопрос|номер|пункт)\s+)*(?:\d{1,2}|один|два|три|четыре|пять|шесть|семь|восемь|девять|десять|перв\w*|втор\w*|трет\w*|четверт\w*|пят\w*|шест\w*|седьм\w*|восьм\w*|девят\w*|десят\w*|следующ\w*|предыдущ\w*|последн\w*|по порядку)(?:\s+(?:вопрос|пункт|задание|пожалуйста|на экране|со слайда))*$"#)
    static func isListCommand(_ phrase: String) -> Bool {
        let cleaned = QuestionGate.words(phrase).joined(separator: " ")
        return command.firstMatch(in: cleaned, range: NSRange(cleaned.startIndex..., in: cleaned)) != nil
    }

    // Vision returns physical rows. Build the same logical questions for
    // display, search, deduplication and selection by number. Do this before
    // dropping short rows: even a one-digit line can change the answer.
    private static let option = try! NSRegularExpression(
        pattern: #"^(?:[А-Яа-яЁёA-Za-z][.)]\s+|[•▪◦]\s*|[-–—]\s+)"#)
    private static let label = try! NSRegularExpression(
        pattern: #"(?i)^(?:вопрос|задача|задание|упражнение|тест)(?:\s*№?\s*\d+)?[.:]?$"#)

    private static func matches(_ pattern: NSRegularExpression, _ line: String) -> Bool {
        pattern.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) != nil
    }

    private static func startsTask(_ row: String) -> Bool {
        let start = String(row.prefix(100)).normalized
        return matches(task, start) || start.hasPrefix("что ") || ["кто", "что", "как", "где", "когда", "чем", "зачем"].contains(start)
            || QuestionGate.detect(start.replacingOccurrences(of: "?", with: ""))
    }

    private static func actionable(_ row: String) -> Bool {
        guard row.count >= 4, !matches(option, row), !matches(label, row),
              row.contains(where: { $0.isLetter || $0.isNumber }) else { return false }
        if row.hasSuffix("="), row.contains(where: \.isNumber) { return true }
        if startsTask(row) { return QuestionGate.words(row).count >= 2 || row.contains("?") }
        // A stray '?' between OCR fragments (toolbar icons, window
        // controls) does not by itself make the whole row a question.
        return row.hasSuffix("?") || row.hasSuffix("?!") || row.hasSuffix("?»")
    }

    private var paragraphs: [String] {
        var result: [String] = []
        for line in lines where !line.isEmpty {
            guard let prior = result.last, let end = prior.last,
                  !".!?;:…".contains(end), !Self.matches(Self.label, prior),
                  !Self.matches(Self.enumeration, line), !Self.matches(Self.option, line),
                  !Self.matches(Self.label, line) else {
                result.append(line)
                continue
            }
            let continuation = line.first?.isLowercase == true || line.first?.isNumber == true
            let openTask = Self.startsTask(prior) || Self.matches(Self.enumeration, prior)
            let newTask = (!openTask || line.first?.isUppercase == true) && Self.startsTask(line)
            if !newTask && (openTask || continuation) {
                result[result.count - 1] += " " + line
            } else {
                result.append(line)
            }
        }
        return result
    }

    struct Item: Equatable { let number: Int; var text: String }
    var list: [Item] {
        Self.items(in: paragraphs)
    }

    private static func items(in rows: [String]) -> [Item] {
        var items: [Item] = []
        for (index, line) in rows.enumerated() {
            if let match = Self.enumeration.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
               let num = Range(match.range(at: 1), in: line), let title = Range(match.range(at: 2), in: line),
               let id = Int(line[num]) {
                // A question followed by numbered answer options is one task.
                if items.isEmpty, rows[..<index].contains(where: {
                    $0.contains("?") || $0.normalized.hasPrefix("выберите")
                }) {
                    return []
                }
                items.append(Item(number: id, text: String(line[title])))
            } else if !items.isEmpty, !Self.matches(Self.option, line), items.last?.text.hasSuffix("?") == false {
                items[items.count - 1].text += " " + line
            }
        }
        if items.count > 1 { return items }
        let questions = rows.filter(actionable)
        if questions.count > 1 {
            return questions.enumerated().map { Item(number: $0.offset + 1, text: $0.element) }
        }
        return []
    }

    private static let task = try! NSRegularExpression(
        pattern: #"(?i)^(?:(?:вопрос|задание|задача|упражнение|тест)\b|(?:\d+[.):]\s*)?(?:определ\w+|найд\w+|найти|объясн\w+|вычисл\w+|рассчита\w+|реши\w*|постро\w+|сопостав\w+|выбер\w+|обосну\w+|докаж\w+|заполн\w+|укаж\w+|раскро\w+|дайте|сравни\w*|перечисл\w+|назови\w*|опиш\w+|сформулиру\w+|поясн\w+|проанализиру\w+|приведи\w*|каков\w*|что такое|в чем|почему|како\w+|сколько)\b)"#)
    var question: String? {
        guard text.count >= 4 else { return nil }
        let parts = paragraphs
        guard Self.items(in: parts).isEmpty else { return nil }
        let rows = parts.filter { $0.count >= 4 && $0.contains(where: { $0.isLetter || $0.isNumber }) }
        let named = rows.first { Self.matches(Self.label, $0) }
        let ask = rows.first { $0.contains("?") && Self.actionable($0) }
        let request = rows.first { Self.actionable($0) || Self.matches(Self.label, $0) }
        guard let target = ask ?? request else {
            if let exercise = rows.first(where: { $0.hasSuffix("=") && $0.contains(where: \.isNumber) }) {
                return exercise
            }
            return nil
        }
        if let named, target == named, let index = rows.firstIndex(of: named) {
            return rows.dropFirst(index + 1).first.map { String($0.prefix(1100)) }
        }
        return String(target.prefix(1100))
    }

    /// One task per numbered item or logical paragraph. A single
    /// question with multiple choices retains all its possible answers.
    var tasks: [ScreenTask] {
        let rows = paragraphs
        let items = Self.items(in: rows)
        let candidates: [Item]
        if items.isEmpty {
            guard let question else { return [] }
            candidates = [Item(number: 0, text: question)]
        } else {
            candidates = items.filter { Self.actionable($0.text) }
        }
        let other = rows.filter { row in
            !Self.matches(Self.label, row) && !items.contains { row.hasSuffix($0.text) }
                && !candidates.contains { $0.text == row }
        }
        // Remember shared conditions and answer choices, not other
        // questions. Appending a fourth item must not replay the first three.
        let context = Self.key(other.joined(separator: "\n"))
        var seen = Set<String>()
        return candidates.compactMap { item in
            let entry = ScreenTask(number: item.number == 0 ? nil : item.number,
                                   text: String(item.text.prefix(1100)), context: context)
            return seen.insert(entry.key).inserted ? entry : nil
        }
    }

    static func visual(_ t: String) -> Bool {
        let lower = t.normalized
        return ["график", "диаграм", "рисунк", "рисунок", "схем", "таблиц", "формул", "уравнен", "изображен",
                "показан", "изображ", "иллюстр", "картин", "фигур", "чертеж", "фотограф", "нарисов", "видите",
                "докажите", "вычисли", "тенденц", "геометр", "кривой", "столбц", "логотип", "маршрут", "динамик"]
            .contains(where: lower.contains) || lower.contains(where: { "=∫√÷×^≤≥±→".contains($0) })
    }

    // Ignore a playback of an already visible question, but not a changed
    // quantity or negation, and never collapse two later spoken repetitions.
    static func sameQuestion(_ a: String, _ b: String) -> Bool {
        let filler: Set<String> = ["так", "вопрос", "итак", "скажите", "пожалуйста", "теперь", "а", "ну"]
        let x = QuestionGate.words(a).filter { !filler.contains($0) }
        let y = QuestionGate.words(b).filter { !filler.contains($0) }
        guard !x.isEmpty, !y.isEmpty else { return false }
        if x == y { return true }
        let important: (String) -> Bool = { $0 == "не" || $0 == "без" || $0.contains(where: \.isNumber) }
        guard min(x.count, y.count) >= 5, x.filter(important) == y.filter(important) else { return false }
        return Double(Set(x).intersection(y).count) / Double(max(Set(x).count, Set(y).count)) >= 0.88
    }
}

struct ScreenTask: Equatable {
    let number: Int?
    let text: String
    let key: String

    init(number: Int?, text: String, context: String) {
        self.number = number
        self.text = text
        let stripped = text.replacingOccurrences(of: #"^\d{1,2}[.):]\s+"#, with: "", options: .regularExpression)
        key = context + "\n" + ScreenPage.key(stripped)
    }
}
