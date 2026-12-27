import Foundation

/// Only this meeting is eligible. Keep the root of a follow-up chain even
/// when the initial question has fallen out of the sliding transcript.
struct ReplyContext {
    let dialogue: [Utterance]
    let previous: Hint?
    let repeated: Bool
    var topic: String? { previous.map { $0.topic ?? $0.question } }

    init(line: Utterance, meeting: Meeting?) {
        let transcript = meeting?.transcript ?? []
        let end = transcript.lastIndex(where: { $0.id == line.id }) ?? transcript.endIndex
        dialogue = Array(transcript[..<end].suffix(14))
        previous = meeting?.hints.last(where: { $0.problem == nil && !$0.body.isEmpty })
        repeated = previous.map { QuestionGate.words($0.question) == QuestionGate.words(line.text) } ?? false
    }

    /// Keep candidates for both interpretations until the model decides
    /// whether the speaker changed topics. Never replace a direct match.
    func passages(for question: String, in index: MaterialIndex) -> [Passage] {
        let recent = dialogue.suffix(3).map(\.text).joined(separator: " ")
        let direct = index.search(question, context: recent)
        guard let topic, !topic.isEmpty else { return direct }
        let related = index.search(topic, context: recent, limit: 2)
        var result: [Passage] = []
        for passage in Array(direct.prefix(2)) + related + Array(direct.dropFirst(2)) {
            if !result.contains(passage) { result.append(passage) }
            if result.count == 4 { break }
        }
        return result
    }

    var description: [String: String] {
        guard let previous else { return [:] }
        var fields = [
            "Предыдущий вопрос": String(previous.question.prefix(450)),
            "Предыдущая подсказка ИИ": String(previous.body.prefix(650)),
        ]
        if let root = previous.topic, root != previous.question {
            fields["Исходный вопрос"] = String(root.prefix(450))
        }
        if repeated { fields["Повтор"] = "Да" }
        return fields
    }
}
