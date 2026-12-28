import Foundation

enum SuflerVersion {
    static let current: String = {
        guard Bundle.main.bundleURL.pathExtension == "app",
              let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        else { return "2.6.0" }
        return version
    }()
}

struct Issue: LocalizedError, Equatable {
    let message: String
    var errorDescription: String? { message }
    init(_ text: String) { message = text }
}

extension String {
    var clean: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    var compactSpaces: String { split(whereSeparator: \.isWhitespace).joined(separator: " ") }
    var normalized: String { lowercased().replacingOccurrences(of: "ё", with: "е") }
}

enum Scenario: String, Codable, Identifiable, CaseIterable {
    case universal, sales, interview, study, meeting, custom
    var id: String { rawValue }
    var title: String {
        switch self {
        case .universal: "Любой разговор"
        case .sales: "Продажи и переговоры"
        case .interview: "Собеседование"
        case .study: "Учёба и дискуссии"
        case .meeting: "Рабочая встреча"
        case .custom: "Свой сценарий"
        }
    }
    var symbol: String {
        switch self {
        case .universal: "bubble.left.and.bubble.right"
        case .sales: "chart.line.uptrend.xyaxis"
        case .interview: "person.crop.rectangle"
        case .study: "graduationcap"
        case .meeting: "person.2"
        case .custom: "pencil.line"
        }
    }
    var instruction: String {
        switch self {
        case .universal: "Учитывай контекст. Дай прямой, конкретный ответ."
        case .sales:
            "Выясни потребность, ответь на возражение. Если полезно, закончи встречным вопросом. Не обещай условий без подтверждения."
        case .interview:
            "Кратко объясни подход и приведи пример. Не приписывай мне вымышленный опыт. Если нет данных обо мне, предложи гипотетический пример или план ответа."
        case .study: "Сформулируй позицию, затем объяснение, пример или контраргумент. Не выдумывай цитаты."
        case .meeting:
            "Приоритет у фактов, договорённостей и следующего шага. Не придумывай сроки, метрики, обязательства."
        case .custom: "Учти заданный пользователем контекст разговора."
        }
    }
}

enum Sensitivity: String, Codable, CaseIterable, Identifiable {
    case strict, normal, broad
    var id: String { rawValue }
    var title: String {
        switch self {
        case .strict: "Только явные вопросы"
        case .normal: "По смыслу разговора"
        case .broad: "Также возражения"
        }
    }
}

struct Preferences: Codable, Equatable {
    var scenario = Scenario.universal
    var brief = ""
    var setID: UUID?
    var microphone = true
    var model = "gpt-6.1-terra"
    var fast = false
    // Absent in older installations. Keep the subscription's model and Fast
    // setting intact while another service is selected.
    var external: ProviderProfile?
    var savedProfiles: [ProviderProfile]?
    var answerModel: String { external?.model ?? model }
    var providerName: String { external?.name ?? "ChatGPT" }
    var useFast: Bool { external == nil && fast }
    var sendImages: Bool { external?.images ?? true }
    var sensitivity = Sensitivity.normal
    // Absent in older versions. An explicit empty list turns off reading cues.
    private var readingPhrases: [String]?
    var triggers: [String] {
        get { readingPhrases ?? ReadingCue.defaults }
        set { readingPhrases = ReadingCue.unique(newValue) }
    }
    var overlay = OverlaySettings()
    // Older preferences have only the speech panel. Derive a separate
    // initial position once, without changing the existing panel.
    private var screenStyle: OverlaySettings?
    var screenOverlay: OverlaySettings {
        get { screenStyle ?? .forScreen(opposite: overlay) }
        set { screenStyle = newValue }
    }
}

struct OverlaySettings: Codable, Equatable {
    static func forScreen(opposite primary: OverlaySettings) -> Self {
        var result = primary
        result.y = primary.y < 0.5 ? 0.98 : 0.02
        result.x = primary.x < 0.5 ? 0.98 : 0.02
        result.instant = true
        return result
    }

    var screenID: UInt32?
    var x: Double = 0.5
    var y: Double = 0.04
    var size: Double = 21
    var width: Double = 640
    var opacity: Double = 0.93
    var showQuestion = true
    // Optional on disk to retain settings saved by 1.0 and 1.1.
    private var readingSpeed: Double?
    private var panelHeight: Double?
    private var immediate: Bool?
    var instant: Bool {
        get { immediate ?? false }
        set { immediate = newValue }
    }
    var wordsPerMinute: Double {
        get { readingSpeed ?? 240 }
        set { readingSpeed = newValue }
    }
    var height: Double {
        get { panelHeight ?? 300 }
        set { panelHeight = newValue }
    }
}

struct Material: Identifiable, Codable, Hashable {
    var id = UUID()
    var name: String
    var text: String
}

struct CollectionBox: Codable, Identifiable, Hashable {
    var id = UUID()
    var title: String
    var materials: [Material] = []
}

enum Speaker: String, Codable {
    case me, other
    var title: String { self == .me ? "Я" : "Собеседник" }
}

struct Utterance: Identifiable, Codable, Equatable {
    var id = UUID()
    var at = Date()
    var speaker: Speaker
    var text: String
    var originalText: String?
}

struct Hint: Identifiable, Codable, Equatable {
    var id = UUID()
    var at = Date()
    var question: String
    var body = ""
    var sources: [String] = []
    var problem: String?
    var topic: String?
    var origin: QuestionOrigin?
    var screenNumber: Int?
    var sourceLabel: String {
        let label = screenNumber.map { "С экрана · №\($0)" } ?? origin?.title ?? ""
        let details = sources.filter { origin != .screen || $0 != "Данные экрана" }
        return ([label] + details).filter { !$0.isEmpty }.joined(separator: " · ")
    }
    static let screenExample = Hint(
        question: "Чем отличается выручка от прибыли?",
        body: "Выручка — все поступления от продаж. Прибыль — то, что остаётся после вычета расходов.",
        sources: ["Общие знания"], origin: .screen, screenNumber: 1
    )
    static let followUp = Hint(
        question: "Как понять, что пилот прошёл успешно?",
        body: "Сравним время на одну заявку до и после запуска.\n• Заранее договоримся о целевом показателе.\n• В пятницу обсудим результаты с командой.",
        sources: ["Общие знания"]
    )
    static let example = Hint(
        question: "Сколько времени займёт внедрение?",
        body:
            "Мы запустим пилот за пять рабочих дней.\n• В первый день подключим команду.\n• В пятницу вместе оценим результат.",
        sources: ["План пилота.pdf"]
    )
}

struct Meeting: Codable, Identifiable {
    var id = UUID()
    var started = Date()
    var ended: Date?
    var scenario: Scenario
    var materials: String?
    var transcript: [Utterance] = []
    var hints: [Hint] = []
    var title: String { hints.first?.question ?? transcript.first?.text ?? scenario.title }
    var empty: Bool { transcript.isEmpty && hints.isEmpty }
    var exported: String {
        var lines = ["# " + scenario.title, started.formatted(date: .numeric, time: .standard)]
        if let materials { lines.append("Материалы — " + materials) }
        let speech = transcript.map { ($0.at, "**\($0.speaker.title)**  \($0.text)") }
        let answers = hints.map { h in
            (h.at, "### \(h.question)\n\n\(h.body)\n\n\(h.sourceLabel)" + (h.problem.map { "\n\n\($0)" } ?? ""))
        }
        for (at, text) in (speech + answers).sorted(by: { $0.0 < $1.0 }) {
            lines.append("\(at.formatted(date: .omitted, time: .standard))  \(text)")
        }
        return lines.joined(separator: "\n\n")
    }
}

struct ModelChoice: Identifiable, Hashable {
    var id: String
    var name: String
    var fastTier: String?
}
