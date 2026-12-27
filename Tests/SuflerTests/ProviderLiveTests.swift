import Network
import XCTest

@testable import Sufler

final class ProviderLiveTests: XCTestCase {
    static func local() throws -> ProviderAccess {
        let env = ProcessInfo.processInfo.environment
        guard let address = env["SUFLER_LOCAL_API"], let model = env["SUFLER_LOCAL_MODEL"] else {
            throw XCTSkip("Opt-in test with a local OpenAI-compatible chat model")
        }
        let preset = Provider.allCases.first { $0.local && $0.base == address } ?? .compatible
        let profile = ProviderProfile(preset, model: model, address: address)
        guard try profile.endpoint().host == "127.0.0.1" else { throw Issue("Use a local loopback server.") }
        return try ProviderAccess(profile, key: "")
    }

    /// Exercise both wire protocols end-to-end on a loopback llama.cpp
    /// server. These are not live vendor tests and use no real credentials.
    func testLocalProviderFormats() async throws {
        guard ProcessInfo.processInfo.environment["SUFLER_LLAMA_FORMATS"] == "1" else {
            throw XCTSkip("Opt-in llama.cpp test of Chat Completions and Messages payloads")
        }
        let local = try Self.local()
        let server = try local.profile.endpoint()
        let connection = ProviderHTTP()
        for provider in Provider.apiCases {
            let profile = ProviderProfile(provider, model: local.profile.model, address: server.absoluteString)
            let access = try ProviderAccess(profile, key: profile.keyed ? "synthetic" : "")
            var request = try access.answerRequest(
                instructions: "Отвечай одним словом.",
                text: "Сколько будет два плюс два? Только цифра.", images: [], maxTokens: 64, timeout: 15)
            request.url = server.appending(path: provider == .claude ? "messages" : "chat/completions")
            var final = ""
            for try await part in connection.answer(request).stream { final = part }
            print("Local compatibility test", provider.rawValue, final.prefix(45))
            XCTAssertTrue(final.contains("4"), provider.rawValue)
        }
    }

    @MainActor func testLocalInterruption() async throws {
        let local = try Self.local()
        let client = AnswerClient()
        client.use(.provider(local))
        defer { client.close() }
        var prefs = Preferences()
        prefs.external = local.profile
        let question = Prompt(
            question: "Объясни подробно, что такое климат и погода?", context: [], passages: [], prefs: prefs)
        var cancelled = false
        do {
            _ = try await client.respond(question, model: prefs.answerModel, fast: false) { _ in
                XCTAssertFalse(cancelled, "No late text after pausing")
                cancelled = true
                client.cancel()
            }
            XCTFail("Expected cancellation")
        } catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertTrue(cancelled)
        let next = Prompt(question: "Как называется столица Италии?", context: [], passages: [], prefs: prefs)
        let answer = try await client.respond(next, model: prefs.answerModel, fast: false) { _ in }
        try assertRome(answer, prompt: next)
    }

    // Reject a correct name embedded in a contradictory answer or a restated question.
    private func assertRome(_ answer: String, prompt: Prompt) throws {
        let reply = try XCTUnwrap(prompt.parse(answer, final: true)?.0)
        let words = reply.normalized.split(whereSeparator: { !$0.isLetter }).joined(separator: " ")
        XCTAssertTrue(
            ["рим", "рим столица италии", "столица италии рим", "столица италии называется рим"].contains(words),
            reply)
    }

    @MainActor func testLocalFollowUp() async throws {
        let access = try Self.local()
        let client = AnswerClient()
        client.use(.provider(access))
        defer { client.close() }
        var prefs = Preferences()
        prefs.external = access.profile
        let dialogue = [
            Utterance(speaker: .other, text: "Назовите эпохи европейской философии."),
            Utterance(speaker: .me, text: "Новое время, Античность, Средневековье, Возрождение."),
        ]
        let prompt = Prompt(
            question: "Назовите их в хронологическом порядке.", context: dialogue, passages: [], prefs: prefs)
        let answer = try await client.respond(prompt, model: prefs.answerModel, fast: false) { _ in }
        let reply = try XCTUnwrap(prompt.parse(answer, final: true)?.0.normalized)
        print("Local follow-up", reply.prefix(180))
        var rest = reply[...]
        for word in ["антич", "средневек", "возрожден", "новое время"] {
            let found = try XCTUnwrap(rest.range(of: word), reply)
            rest = rest[found.upperBound...]
        }
    }

    func testBlockRedirects() async throws {
        guard ProcessInfo.processInfo.environment["SUFLER_REDIRECT_TEST"] == "1" else {
            throw XCTSkip("Opt-in loopback HTTP redirect test")
        }
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let server = try NWListener(using: parameters)
        defer { server.cancel() }
        let ready = expectation(description: "loopback server ready")
        let queue = DispatchQueue(label: "sufler.test.redirect")
        server.stateUpdateHandler = { state in if case .ready = state { ready.fulfill() } }
        server.newConnectionHandler = { peer in
            peer.start(queue: queue)
            peer.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { data, _, _, _ in
                let request = String(decoding: data ?? Data(), as: UTF8.self)
                if request.contains("/unexpected") { XCTFail("No redirected request may reach a second path") }
                let response =
                    "HTTP/1.1 307 Temporary Redirect\r\nLocation: /unexpected\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                peer.send(content: Data(response.utf8), completion: .contentProcessed { _ in peer.cancel() })
            }
        }
        server.start(queue: queue)
        await fulfillment(of: [ready], timeout: 5)
        let port = try XCTUnwrap(server.port)
        let profile = ProviderProfile(.compatible, model: "test", address: "http://127.0.0.1:\(port)/v1", keyed: true)
        let access = try ProviderAccess(profile, key: "synthetic-only")
        let http = ProviderHTTP(timeout: 5)
        for catalog in [true, false] {
            do {
                if catalog { _ = try await http.models(access) } else { _ = try await http.probe(access) }
                XCTFail("Unexpected redirect")
            } catch {
                XCTAssertTrue(error.localizedDescription.contains("перенаправляет"), error.localizedDescription)
                XCTAssertFalse(error.localizedDescription.contains(access.key))
            }
        }
    }

    func testPublicCatalog() async throws {
        guard ProcessInfo.processInfo.environment["SUFLER_CATALOG_TEST"] == "1" else {
            throw XCTSkip("Opt-in public model list, no key or inference")
        }
        let names = try await ProviderHTTP().publicOpenRouterModels()
        print("Public OpenRouter text models", names.count)
        XCTAssertFalse(names.isEmpty)
        XCTAssertFalse(names.contains { $0.hasSuffix(":batch") })
    }

    @MainActor func testLocalModel() async throws {
        let access = try Self.local()
        let http = ProviderHTTP()
        let names = try await http.models(access)
        XCTAssertTrue(names.contains(access.profile.model))
        let probe = try await http.probe(access)
        print("Setup probe", probe.prefix(50))
        XCTAssertTrue(probe.contains("4") || probe.normalized.contains("четыре"))

        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = SessionStore(vault: Vault(root: root), present: false)
        defer {
            store.finishQuit()
            try? FileManager.default.removeItem(at: root)
        }
        store.prefs.fast = true
        await store.selectProvider(access)
        XCTAssertTrue(store.connected)
        XCTAssertFalse(store.prefs.useFast)
        let question = "Как называется столица Италии?"
        let prompt = Prompt(question: question, context: [], passages: [], prefs: store.prefs)
        var chunks = 0
        let start = Date()
        let answer = try await store.client.respond(prompt, model: store.prefs.answerModel, fast: false) { part in
            if prompt.parse(part) != nil {
                if chunks == 0 { print("Local first readable text", -start.timeIntervalSinceNow) }
                chunks += 1
            }
        }
        print("Local answer", answer.prefix(200), "readable chunks", chunks)
        try assertRome(answer, prompt: prompt)
        XCTAssertGreaterThan(chunks, 0)
        store.beginMeeting()
        store.togglePause()
        store.receivePage(ScreenPage(text: "Сколько ног у паука?"))
        XCTAssertFalse(store.screen.generating)
        store.togglePause()
        store.receivePage(ScreenPage(text: "Как называется столица Франции?"))
        for _ in 0..<480 {
            if !store.screen.generating { break }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        let hint = try XCTUnwrap(store.meeting?.hints.last)
        print("Local screen", hint.body.prefix(200), "first words", store.screen.firstWords ?? -1)
        XCTAssertNil(hint.problem)
        XCTAssertEqual(hint.origin, .screen)
        XCTAssertTrue(hint.body.normalized.contains("париж"))
    }

    @MainActor func testLocalWiki() async throws {
        let access = try Self.local()
        let compiler = WikiCompiler(model: access.profile.model, destination: .provider(access))
        defer { compiler.close() }
        let files = [
            Material(name: "Возвраты", text: "Срок возврата синей лампы по программе Маяк составляет 17 дней.")
        ]
        let book = try await compiler.run(library: MaterialLibrary(files), book: WikiBook())
        let note = try XCTUnwrap(book.notes.values.first)
        print("Local wiki", note.summary)
        XCTAssertTrue(note.summary.contains("17"))
    }

    @MainActor func testSwitchBackToSubscription() async throws {
        guard ProcessInfo.processInfo.environment["SUFLER_LIVE_SWITCH"] == "1" else {
            throw XCTSkip("Opt-in one synthetic answer using the ChatGPT subscription")
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = SessionStore(vault: Vault(root: root), present: false)
        defer {
            store.finishQuit()
            try? FileManager.default.removeItem(at: root)
        }
        store.prefs.fast = true
        let prefs = store.prefs
        let local = ProviderProfile(.ollama, model: "fake-local-only")
        await store.selectProvider(try ProviderAccess(local, key: ""))
        XCTAssertEqual(store.prefs.answerModel, local.model)
        let login = BrowserSignIn(open: { _ in
            XCTFail("Expected to reuse an active ChatGPT session")
            return false
        })
        try await login.chatGPT()
        try await store.activateVerified(nil)
        XCTAssertTrue(store.connected, store.connectionError ?? "")
        guard store.connected else { return }
        if store.models.contains(where: { $0.id == prefs.model }) {
            XCTAssertEqual(store.prefs.answerModel, prefs.model)
        }
        XCTAssertNil(store.prefs.external)
        if store.selectedModel?.fastTier != nil { XCTAssertTrue(store.prefs.fast) }
        let usage = try await store.client.usage()
        XCTAssertFalse(usage.windows.isEmpty)
        XCTAssertTrue(usage.windows.allSatisfy { (0...100).contains($0.percent) })
        store.rehearse("Как называется столица Италии?")
        for _ in 0..<350 {
            if store.current != nil && !store.generating { break }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        let hint = try XCTUnwrap(store.current)
        print("Subscription after switching", store.prefs.answerModel, hint.body.prefix(95), store.firstWords ?? -1)
        XCTAssertNil(hint.problem)
        XCTAssertTrue(hint.body.normalized.contains("рим"))
        XCTAssertTrue(store.history.isEmpty)
    }

    @MainActor func testKeychainLifecycle() async throws {
        guard ProcessInfo.processInfo.environment["SUFLER_KEYCHAIN_TEST"] == "1" else {
            throw XCTSkip("Opt-in macOS Keychain test with a synthetic credential and isolated service")
        }
        let profile = ProviderProfile(.compatible, model: "test", address: "https://example.invalid/v1", keyed: true)
        let keys = ProviderKeys(service: "io.github.vvvivaldy.Sufler.test." + UUID().uuidString)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let vault = Vault(root: root)
        defer { try? FileManager.default.removeItem(at: root) }
        do {
            let first = try await keys.resolve(profile, entered: UUID().uuidString)
            try await keys.save(first)
            let loaded = try await keys.resolve(profile)
            XCTAssertTrue(loaded.key == first.key)
            let second = try await keys.resolve(profile, entered: UUID().uuidString)
            try await keys.save(second)
            let store = SessionStore(vault: vault, present: false, keys: keys)
            await store.selectProvider(second)
            store.finishQuit()
            let data = try Data(contentsOf: root.appendingPathComponent("preferences.json"))
            XCTAssertNil(data.range(of: Data(second.key.utf8)))
            let restored = SessionStore(vault: vault, present: false, keys: keys)
            defer { restored.finishQuit() }
            await restored.connect()
            XCTAssertTrue(restored.connected)
            guard case .provider(let value) = restored.client.destination else { throw Issue("Expected API") }
            XCTAssertTrue(value.key == second.key)
            try await restored.forgetKey(for: profile)
            XCTAssertFalse(restored.connected)
            await restored.connect(force: true)
            XCTAssertFalse(restored.connected)
            guard case .unavailable = restored.client.destination else { return XCTFail("No fallback") }
        } catch {
            try? await keys.remove(profile)
            throw error
        }
    }
}
