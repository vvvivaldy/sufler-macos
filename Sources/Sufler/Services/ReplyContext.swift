import Foundation

/// Only this meeting is eligible. Keep the root of a follow-up chain even
/// when the initial question has fallen out of the sliding transcript.
struct ReplyContext {
    let dialogue: [Utterance]
    let previous: Hint?
    let repeated: Bool
    var topic: String? { previous.map { $0.topic ?? $0.question } }

    init(line: Utterance, meeting: Meeting?, screenFocus: UUID? = nil, refersToScreen: Bool = false) {
        let transcript = meeting?.transcript ?? []
        let end = transcript.lastIndex(where: { $0.id == line.id }) ?? transcript.endIndex
        dialogue = Array(transcript[..<end].suffix(14))
        // An automatic list can finish in the middle of an unrelated
        // spoken exchange. Preserve that exchange for short follow-ups.
        let answers = (meeting?.hints ?? []).lazy.filter { $0.problem == nil && !$0.body.isEmpty }
        let speech = answers.last { $0.origin != .screen }
        let focused = screenFocus.flatMap { id in answers.last { $0.id == id } }
        previous = (refersToScreen ? focused : speech) ?? focused ?? answers.last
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

    /// Sometimes the model correctly reformats an earlier answer but omits
    /// the + marker. Reuse the root question only when the new reply repeats
    /// several distinctive terms. Shared numbers and generic boilerplate
    /// alone are weak evidence. Never revive an old topic for a new slide.
    func topicForAnswer(_ body: String, input: CallInput, marked: Bool) -> String? {
        guard let previous, input.origin != .screen, input.screen?.selection == nil else { return nil }
        if repeated || marked { return topic }
        func terms(_ text: String) -> Set<String> {
            Set(MaterialIndex.tokens(text).filter { word in
                word.count >= 4 && word.allSatisfy(\.isLetter) &&
                    !["можн", "нужн", "следу", "важн", "например", "такж", "этот", "если", "тольк"].contains(word)
            })
        }
        let earlier = terms(previous.body)
        let proposed = terms(body)
        let shared = earlier.intersection(proposed)
        guard shared.count >= 3, shared.count * 2 >= min(earlier.count, proposed.count) else { return nil }
        // A fully specified new question can reuse background vocabulary.
        // Give that question its own root if it introduces several new terms.
        let novel = terms(input.line.text).subtracting(earlier).subtracting(terms(previous.question))
        return novel.count <= 3 ? topic : nil
    }
}
