import Foundation

/// Both Messages and Chat Completions deliver one JSON object per data line.
/// Accumulate only user-visible text, never reasoning, tool calls or metadata.
struct ProviderStream {
    typealias Object = [String: Any]
    static let invalid = Issue("Сервис не вернул текст ответа. Проверьте модель и формат API.")
    static let truncated = Issue("Ответ прерван. Проверьте связь или выберите модель с короткими ответами.")
    private var json = Data()
    private var streamed = false
    private var hidden = false
    private var pending = ""
    private var size = 0
    private(set) var finished = false
    private(set) var text = ""

    mutating func receive(_ line: String) throws {
        if line.isEmpty || finished { return }
        size += line.utf8.count
        guard size <= 4_000_000 else { throw Self.invalid }
        if line.hasPrefix("data:") {
            streamed = true
            let part = String(line.dropFirst(5)).clean
            if part == "[DONE]" {
                finished = true
                return
            }
            if !part.isEmpty { try consume(Data(part.utf8), single: false) }
        } else if !streamed && ![":", "event:", "retry:", "id:"].contains(where: line.hasPrefix) {
            // Some local servers ignore stream=true and return plain JSON.
            json.append(contentsOf: line.utf8)
        }
    }

    mutating func result() throws -> String {
        if !streamed && !json.isEmpty { try consume(json, single: true) }
        guard finished else { throw Self.truncated }
        guard !hidden else { throw Self.invalid }
        text += pending
        pending = ""
        guard !text.clean.isEmpty else { throw Self.invalid }
        return text
    }

    private mutating func consume(_ data: Data, single: Bool) throws {
        guard let value = try? JSONSerialization.jsonObject(with: data) as? Object else { throw Self.invalid }
        if let error = value["error"] as? Object {
            throw ProviderHTTP.serviceError(error["type"] as? String)
        }
        let type = value["type"] as? String
        if let choices = value["choices"] as? [Object] {
            guard let choice = choices.first else { return }
            if let message = (choice["delta"] ?? choice["message"]) as? Object {
                if let content = message["content"] as? String { append(content) }
                if let blocks = message["content"] as? [Object] { appendBlocks(blocks) }
            }
            if let reason = choice["finish_reason"] as? String, !reason.isEmpty {
                guard reason == "stop" || reason == "end_turn" else { throw Self.truncated }
                finished = true
            }
        } else if type == "content_block_delta", let delta = value["delta"] as? Object,
            delta["type"] as? String == "text_delta", let content = delta["text"] as? String
        {
            append(content)
        } else if type == "content_block_start", let block = value["content_block"] as? Object {
            appendBlocks([block])
        } else if type == "message_stop" {
            finished = true
        } else if single, let blocks = value["content"] as? [Object] {
            appendBlocks(blocks)
        }
        let reason = (value["delta"] as? Object)?["stop_reason"] ?? value["stop_reason"]
        if let reason = reason as? String, !["end_turn", "stop_sequence"].contains(reason) {
            throw Self.truncated
        }
        if single { finished = true }
    }

    private mutating func appendBlocks(_ blocks: [Object]) {
        for block in blocks where block["type"] as? String == "text" {
            if let part = block["text"] as? String { append(part) }
        }
    }

    // Some local models include <think> in content, split across arbitrary chunks.
    private mutating func append(_ part: String) {
        pending += part
        while !pending.isEmpty {
            let tag = hidden ? "</think>" : "<think>"
            if let range = pending.range(of: tag) {
                if !hidden { text += pending[..<range.lowerBound] }
                pending.removeSubrange(..<range.upperBound)
                hidden.toggle()
            } else {
                let cut =
                    pending.lastIndex(of: "<").flatMap { tag.hasPrefix(pending[$0...]) ? $0 : nil } ?? pending.endIndex
                if !hidden { text += pending[..<cut] }
                pending = String(pending[cut...])
                return
            }
        }
    }
}
