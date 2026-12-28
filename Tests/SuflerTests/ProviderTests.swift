import XCTest

@testable import Sufler

final class ProviderTests: XCTestCase {
    func testCustomLoopbackUsesCompactConversationPrompt() {
        for address in ["http://127.0.0.1:49189/v1", "http://LOCALHOST:8080", "http://[::1]:8080/v1"] {
            XCTAssertTrue(ProviderProfile(.compatible, address: address).usesLocalPrompt, address)
        }
        XCTAssertTrue(ProviderProfile(.lmStudio).usesLocalPrompt)
        XCTAssertTrue(ProviderProfile(.ollama).usesLocalPrompt)
        XCTAssertFalse(ProviderProfile(.ollamaCloud).usesLocalPrompt)
        XCTAssertFalse(ProviderProfile(.compatible, address: "https://localhost.example.com/v1").usesLocalPrompt)
    }

    private let fixtureKey = "SYNTHETIC-only"
    private let jpeg = Data([0xff, 0xd8, 0x11, 0x22, 0xff, 0xd9])
    typealias Object = [String: Any]

    private func access(_ provider: Provider, images: Bool = false) throws -> ProviderAccess {
        var profile = ProviderProfile(provider, address: "https://example.invalid/path/v1/", images: images)
        if profile.model.isEmpty { profile.model = "demo/fixture" }
        return try ProviderAccess(profile, key: profile.keyed ? fixtureKey : "")
    }

    private func request(_ access: ProviderAccess) throws -> URLRequest {
        try access.answerRequest(instructions: "Задача", text: "Вопрос", images: [jpeg], maxTokens: 512, timeout: 22)
    }

    func testAddressesAndKeyScopes() throws {
        for address in [
            "", "ftp://api.test/", "http://example.test/v1", "http://127.0.0.1.evil.invalid",
            "http://localhost:9000@evil.invalid", "https://name:password@api.test/v1",
            "https://api.test/v1?key=secret", "http://localhost:80/#private",
            "https://a.test/../v1", "https://a.test/%2e%2e/v1", "https://a.test:65536/v1",
            "https://a.test/v1\nX-API-Key: secret", "http://localhost\\@evil.invalid/",
        ] {
            XCTAssertThrowsError(try ProviderProfile(.compatible, address: address).endpoint(), address)
        }
        let base = ProviderProfile(.compatible, address: "https://HaLL.invalid:443/proxy/v1/chat/completions/")
        XCTAssertEqual(try base.endpoint().absoluteString, "https://hall.invalid:443/proxy/v1")
        let canonical = ProviderProfile(.compatible, address: "https://hall.invalid:443/proxy/v1/")
        XCTAssertEqual(try base.keyAccount(), try canonical.keyAccount())
        for address in [
            "https://else.invalid:443/proxy/v1", "https://hall.invalid:443/other/v1",
            "https://hall.invalid:444/proxy/v1",
        ] {
            XCTAssertNotEqual(try base.keyAccount(), try ProviderProfile(.compatible, address: address).keyAccount())
        }
        XCTAssertEqual(try ProviderProfile(.compatible, address: "http://[::1]:8000/v1").endpoint().port, 8000)
        XCTAssertEqual(
            try ProviderProfile(.gemini, address: "https://unrelated.invalid").endpoint().absoluteString,
            Provider.gemini.base)
        XCTAssertThrowsError(try ProviderAccess(ProviderProfile(.claude), key: "secret\r\nInjected: 1"))
        XCTAssertThrowsError(try ProviderAccess(ProviderProfile(.deepSeek), key: ""))
        XCTAssertThrowsError(try ProviderAccess(ProviderProfile(.lmStudio), key: ""))
    }

    func testAllProviderRequestsAndImages() throws {
        for provider in Provider.apiCases {
            for images in [false, true] {
                let access = try access(provider, images: images)
                let request = try request(access)
                let base = try access.profile.endpoint().absoluteString
                let url = try XCTUnwrap(request.url?.absoluteString)
                XCTAssertEqual(url, base + (provider == .claude ? "/messages" : "/chat/completions"))
                let list = try access.modelsRequest()
                if provider == .gemini {
                    XCTAssertEqual(
                        list.url?.absoluteString,
                        "https://generativelanguage.googleapis.com/v1beta/models?pageSize=1000")
                    XCTAssertEqual(list.value(forHTTPHeaderField: "x-goog-api-key"), fixtureKey)
                    XCTAssertNil(list.value(forHTTPHeaderField: "Authorization"))
                } else {
                    XCTAssertEqual(list.url?.absoluteString, base + "/models")
                }
                XCTAssertFalse(String(describing: access).contains(fixtureKey))
                XCTAssertEqual(request.httpMethod, "POST")
                let data = try XCTUnwrap(request.httpBody)
                let body = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? Object)
                XCTAssertEqual(body["model"] as? String, access.profile.model)
                XCTAssertEqual(body["stream"] as? Bool, true)
                XCTAssertEqual(body[provider == .openAI ? "max_completion_tokens" : "max_tokens"] as? Int, 512)
                XCTAssertEqual(body["temperature"] as? Double, provider.local ? 0.1 : nil)
                if provider == .claude {
                    XCTAssertEqual((body["output_config"] as? Object)?["effort"] as? String, "low")
                }
                XCTAssertNil(body["tools"])
                XCTAssertNil(data.range(of: Data(fixtureKey.utf8)))
                XCTAssertFalse(url.contains(fixtureKey))
                let messages = try XCTUnwrap(body["messages"] as? [Object])
                let content = try XCTUnwrap(messages.last?["content"])
                if provider == .claude {
                    XCTAssertEqual(request.value(forHTTPHeaderField: "x-api-key"), fixtureKey)
                    XCTAssertNotNil(request.value(forHTTPHeaderField: "anthropic-version"))
                    XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
                    XCTAssertTrue((body["system"] as? String)?.contains("Задача") == true)
                    XCTAssertEqual(messages.count, 1)
                } else {
                    XCTAssertEqual(
                        request.value(forHTTPHeaderField: "Authorization"),
                        provider.keyRequired ? "Bearer " + fixtureKey : nil)
                    XCTAssertEqual(messages.first?["role"] as? String, "system")
                }
                if images {
                    let parts = try XCTUnwrap(content as? [Object])
                    XCTAssertEqual(parts.count, 2)
                    XCTAssertEqual(parts[0]["text"] as? String, "Вопрос")
                    if provider == .claude {
                        XCTAssertEqual((parts[1]["source"] as? Object)?["data"] as? String, jpeg.base64EncodedString())
                    } else {
                        XCTAssertEqual(
                            (parts[1]["image_url"] as? Object)?["url"] as? String,
                            "data:image/jpeg;base64," + jpeg.base64EncodedString())
                    }
                } else {
                    XCTAssertEqual(content as? String, "Вопрос")
                    XCTAssertFalse(String(decoding: data, as: UTF8.self).contains(jpeg.base64EncodedString()))
                }
            }
        }
    }

    func testCatalogFormatsAndFiltering() throws {
        let gemini = Data(
            #"{"models":[{"name":"models/gemini-test","supportedGenerationMethods":["generateContent"]},{"name":"models/embedding","supportedGenerationMethods":["embedContent"]}]}"#
                .utf8)
        XCTAssertEqual(try ProviderHTTP.modelIDs(gemini, provider: .gemini), ["gemini-test"])
        let catalog = Data(
            #"{"data":[{"id":"demo/text"},{"id":"demo/text"},{"id":"demo/text:batch"},{"id":"demo/audio","architecture":{"output_modalities":["audio"]}}]}"#
                .utf8)
        XCTAssertEqual(try ProviderHTTP.modelIDs(catalog, provider: .openRouter), ["demo/text"])
        XCTAssertThrowsError(try ProviderHTTP.modelIDs(Data("{}".utf8), provider: .ollama))
    }

    func testRehearsalCannotCiteAConversationOrScreen() {
        let prompt = Prompt(
            question: "В чём разница между аргументом и примером?", context: [], passages: [], prefs: Preferences(),
            rehearsal: true)
        XCTAssertEqual(prompt.parse("[К] Ответ")?.1, ["Источник не подтверждён"])
        XCTAssertEqual(prompt.parse("[+Э] Ответ", final: true)?.1, ["Источник не подтверждён"])
        XCTAssertEqual(prompt.parse("[0] Ответ")?.1, ["Общие знания"])
        XCTAssertTrue(prompt.localConversationInstructions.contains("без разговора"))
        XCTAssertTrue(prompt.sourceReminder.contains("без разговора"))
    }

    func testPromptOmitsCropsAndSwitchesModels() throws {
        var prefs = Preferences()
        prefs.fast = true
        let question = "Сколько будет 6 × 3?"
        let evidence = ScreenEvidence(text: question, images: [jpeg], textDetail: jpeg)
        let choices = [ModelChoice(id: "gpt-6.3-astra", name: "vision")]
        let regular = Prompt(question: question, context: [], passages: [], prefs: prefs, screen: evidence)
        XCTAssertEqual(regular.images, [jpeg])
        prefs.external = try access(.deepSeek).profile
        XCTAssertFalse(prefs.useFast)
        let textOnly = Prompt(question: question, context: [], passages: [], prefs: prefs, screen: evidence)
        XCTAssertTrue(textOnly.images.isEmpty)
        XCTAssertTrue(textOnly.sourceReminder.contains("[0]"))
        XCTAssertTrue(try Prompt(wikiRequest: ["mode": "read"]).sourceReminder.isEmpty)
        XCTAssertTrue(textOnly.text.contains(question))
        XCTAssertFalse(textOnly.text.contains("Увеличенные строки"))
        let task = ScreenTask(number: 1, text: question, context: "")
        let batch = ScreenBatch(
            [task], evidence: evidence, prefs: prefs, models: [], index: MaterialIndex(), dialogue: [])
        XCTAssertTrue(batch.prompt.images.isEmpty)
        XCTAssertEqual(batch.model, prefs.answerModel)
        XCTAssertFalse(batch.fast)
        prefs.external = nil
        XCTAssertTrue(prefs.useFast)
        XCTAssertEqual(
            ScreenBatch(
                [task], evidence: evidence, prefs: prefs, models: choices, index: MaterialIndex(),
                dialogue: []
            ).model, "gpt-6.3-astra")
    }

    func testOldPreferencesKeepSubscription() throws {
        var old = Preferences()
        old.model = "chosen-before-upgrade"
        old.fast = true
        let data = try JSONEncoder().encode(old)
        let dict = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? Object)
        XCTAssertNil(dict["external"])
        XCTAssertNil(dict["savedProfiles"])
        let decoded = try JSONDecoder().decode(Preferences.self, from: data)
        XCTAssertEqual(decoded.answerModel, old.model)
        XCTAssertTrue(decoded.useFast)
        XCTAssertTrue(decoded.sendImages)
    }

    func testChatStreamHidesThoughtsAndRefusesInterruptedAnswers() throws {
        var stream = ProviderStream()
        try stream.receive(": ping")
        try stream.receive(#"data: {"choices":[{"delta":{"reasoning_content":"private"}}]}"#)
        for part in ["<thi", "nk>private</thi", "nk>"] {
            try stream.receive(#"data: {"choices":[{"delta":{"content":"\#(part)"}}]}"#)
            XCTAssertTrue(stream.text.isEmpty)
        }
        try stream.receive(#"data: {"choices":[{"delta":{"content":"[0] Р"}}]}"#)
        XCTAssertEqual(stream.text, "[0] Р")
        try stream.receive(#"data: {"choices":[{"delta":{"content":"им"}}]}"#)
        XCTAssertThrowsError(try stream.result())
        try stream.receive("data: [DONE]")
        XCTAssertEqual(try stream.result(), "[0] Рим")
        var empty = ProviderStream()
        try empty.receive("data: [DONE]")
        XCTAssertThrowsError(try empty.result())
        var cut = ProviderStream()
        XCTAssertThrowsError(
            try cut.receive(#"data: {"choices":[{"delta":{"content":"short"},"finish_reason":"length"}]}"#))
    }

    func testClaudeStreamAndNonStreamingFallback() throws {
        var messages = ProviderStream()
        try messages.receive("event: message_start")
        try messages.receive(
            #"data: {"type":"content_block_delta","delta":{"type":"thinking_delta","thinking":"private"}}"#)
        try messages.receive(#"data: {"type":"content_block_start","content_block":{"type":"text","text":"[0] "}}"#)
        try messages.receive(#"data: {"type":"content_block_delta","delta":{"type":"text_delta","text":"Париж"}}"#)
        try messages.receive(#"data: {"type":"message_delta","delta":{"stop_reason":"end_turn"}}"#)
        try messages.receive(#"data: {"type":"message_stop"}"#)
        XCTAssertEqual(try messages.result(), "[0] Париж")
        var plain = ProviderStream()
        try plain.receive(#"{"choices":["#)
        try plain.receive(#"{"message":{"content":"Текст"}}]}"#)
        XCTAssertEqual(try plain.result(), "Текст")
        var anthropic = ProviderStream()
        try anthropic.receive(#"{"content":[{"type":"thinking","thinking":"secret"},{"type":"text","text":"Текст"}]}"#)
        XCTAssertEqual(try anthropic.result(), "Текст")
        var bad = ProviderStream()
        XCTAssertThrowsError(
            try bad.receive(#"data: {"type":"error","error":{"type":"rate_limit_error","message":"secret"}}"#)
        ) {
            XCTAssertFalse($0.localizedDescription.contains("secret"))
            XCTAssertTrue($0.localizedDescription.contains("лимит"))
        }
    }

    func testHTTPFailuresAreSafeForHistory() throws {
        let url = try XCTUnwrap(URL(string: "https://example.invalid/sensitive-path"))
        for code in [301, 307, 400, 401, 402, 403, 404, 405, 413, 422, 429, 500, 503] {
            let response = try XCTUnwrap(
                HTTPURLResponse(
                    url: url, statusCode: code, httpVersion: nil,
                    headerFields: ["X-Error": fixtureKey]))
            XCTAssertThrowsError(try ProviderHTTP.validate(response)) { error in
                XCTAssertFalse(error.localizedDescription.contains(self.fixtureKey))
                XCTAssertFalse(error.localizedDescription.contains(url.path))
            }
        }
    }

    @MainActor func testSwitchPreservesFastSettingAndRejectsLateChanges() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = SessionStore(vault: Vault(root: root), present: false)
        defer {
            store.finishQuit()
            try? FileManager.default.removeItem(at: root)
        }
        store.prefs.fast = true
        let model = store.prefs.model
        let server = try access(.lmStudio)
        await store.selectProvider(server)
        XCTAssertTrue(store.connected)
        XCTAssertEqual(store.prefs.model, model)
        XCTAssertTrue(store.prefs.fast)
        XCTAssertFalse(store.prefs.useFast)
        XCTAssertEqual(store.prefs.answerModel, server.profile.model)
        store.beginMeeting()
        await store.selectProvider(try access(.claude))
        XCTAssertEqual(store.prefs.external?.provider, .lmStudio)
        store.vault.drain()
        let next = SessionStore(vault: Vault(root: root), present: false)
        defer { next.finishQuit() }
        guard case .unavailable = next.client.destination else {
            return XCTFail("Must resolve the selected service first")
        }
        await next.connect()
        XCTAssertTrue(next.connected)
        XCTAssertEqual(next.prefs.external, server.profile)
        let chat = next.client
        do {
            _ = try await chat.respond(
                Prompt(question: "test", context: [], passages: [], prefs: next.prefs),
                model: "different", fast: false
            ) { _ in XCTFail("No fallback") }
            XCTFail("Unexpected generation")
        } catch { XCTAssertTrue(error is Issue) }
    }

    @MainActor func testWikiEnvelopesStillRequireValidCardData() async throws {
        let card =
            #"{"id":1,"title":"Заказ","topic":"Оплата","summary":"Срок 17 дней","terms":["срок"],"queries":["Сколько дней?"],"anchor":1}"#
        let library = MaterialLibrary([Material(name: "Сроки", text: "Срок оплаты составляет 17 дней.")])
        for response in [card, "[" + card + "]", "{\"rows\":[" + card + "]}"] {
            let compiler = WikiCompiler { _ in response }
            let book = try await compiler.run(library: library, book: WikiBook())
            XCTAssertEqual(book.notes.values.first?.summary, "Срок 17 дней")
            XCTAssertEqual(compiler.requests, 1)
        }
        let compiler = WikiCompiler { _ in "[" + card + "," + card + "]" }
        do {
            _ = try await compiler.run(library: library, book: WikiBook())
            XCTFail("Ambiguous duplicate IDs must be rejected")
        } catch { XCTAssertTrue(error is Issue) }
    }
}
