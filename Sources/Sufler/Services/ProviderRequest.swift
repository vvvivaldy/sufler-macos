import Foundation

extension ProviderAccess {
    private func request(path: String) throws -> URLRequest {
        let base = try profile.endpoint()
        var request = URLRequest(url: base.appending(path: path))
        request.timeoutInterval = 20
        if profile.provider == .claude {
            request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            request.setValue(key, forHTTPHeaderField: "x-api-key")
        } else if !key.isEmpty {
            request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        }
        return request
    }

    func modelsRequest() throws -> URLRequest {
        // Gemini's chat adapter does not expose a compatible model catalog.
        if profile.provider == .gemini {
            let url = try profile.endpoint().deletingLastPathComponent().appending(path: "models")
            var request = URLRequest(url: url.appending(queryItems: [URLQueryItem(name: "pageSize", value: "1000")]))
            request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
            request.timeoutInterval = 12
            return request
        }
        var request = try request(path: "models")
        request.timeoutInterval = 12
        return request
    }

    func answerRequest(
        instructions: String, text: String, images: [Data],
        maxTokens: Int, timeout: TimeInterval
    ) throws -> URLRequest {
        typealias Object = [String: Any]
        _ = try profile.normalized()
        let provider = profile.provider
        let anthropic = provider == .claude
        var request = try request(path: anthropic ? "messages" : "chat/completions")
        request.timeoutInterval = timeout
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("text/event-stream, application/json", forHTTPHeaderField: "Accept")
        var system = instructions
        var user: Object = ["role": "user", "content": text]
        if profile.images, !images.isEmpty {
            var parts: [Object] = [["type": "text", "text": text]]
            for image in images {
                let base64 = image.base64EncodedString()
                if anthropic {
                    parts.append([
                        "type": "image",
                        "source": [
                            "type": "base64", "media_type": "image/jpeg", "data": base64,
                        ],
                    ])
                } else {
                    parts.append(["type": "image_url", "image_url": ["url": "data:image/jpeg;base64," + base64]])
                }
            }
            user["content"] = parts
        } else if !images.isEmpty {
            system += "\nИзображения недоступны. Используй только распознанный текст. Не додумывай детали."
        }
        var body: Object = ["model": profile.model, "stream": true]
        if anthropic {
            body["system"] = system
            body["messages"] = [user]
        } else {
            body["messages"] = [["role": "system", "content": system], user]
        }
        body[provider == .openAI ? "max_completion_tokens" : "max_tokens"] = maxTokens
        if provider.local { body["temperature"] = 0.1 }
        if anthropic && profile.model == "claude-haiku-5-5" { body["output_config"] = ["effort": "low"] }
        if provider == .deepSeek { body["thinking"] = ["type": "disabled"] }
        if (provider == .gemini && profile.model.hasPrefix("gemini-3"))
            || (provider == .openAI && profile.model.hasPrefix("gpt-5"))
        {
            body["reasoning_effort"] = "low"
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body, options: [.withoutEscapingSlashes])
        return request
    }
}
