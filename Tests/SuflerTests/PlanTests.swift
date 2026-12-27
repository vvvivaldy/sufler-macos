import XCTest

@testable import Sufler

final class PlanTests: XCTestCase {
    func testProfilesNeverAcceptKeysOrAddresses() throws {
        for provider in Provider.plans {
            let profile = ProviderProfile(provider)
            let access = try ProviderAccess(profile, key: "")
            XCTAssertFalse(access.profile.keyed)
            XCTAssertThrowsError(try ProviderAccess(profile, key: "synthetic"))
            XCTAssertThrowsError(try ProviderProfile(provider, address: "https://example.invalid").normalized())
            let data = try JSONEncoder().encode(profile)
            XCTAssertEqual(try JSONDecoder().decode(ProviderProfile.self, from: data), profile)
            if provider.cli != nil {
                XCTAssertThrowsError(try profile.keyAccount())
                XCTAssertThrowsError(try access.modelsRequest())
                XCTAssertThrowsError(try ProviderProfile(provider, images: true).normalized())
                for invalid in ["--help", "my model", "--model=other", "abc;exit", "a\nb", "../file", "my:key"] {
                    XCTAssertThrowsError(try ProviderProfile(provider, model: invalid).normalized())
                }
            }
        }
        XCTAssertThrowsError(try ProviderProfile(.antigravity, model: "custom").normalized())
        XCTAssertFalse(ProviderProfile(.claudeCode).keyed)
        XCTAssertTrue(ProviderProfile(.claude).keyed)
        XCTAssertTrue(ProviderProfile(.gemini).keyed)
        XCTAssertEqual(Provider.apiCases.count, 8)
    }

    func testCloudAndLocalOllamaCatalogsStaySeparate() throws {
        let catalog = Data(#"{"data":[{"id":"local:8b"},{"id":"text:cloud"},{"id":"large:4b-cloud"}]}"#.utf8)
        XCTAssertEqual(try ProviderHTTP.modelIDs(catalog, provider: .ollamaCloud), ["large:4b-cloud", "text:cloud"])
        XCTAssertEqual(try ProviderHTTP.modelIDs(catalog, provider: .ollama), ["local:8b"])
        XCTAssertThrowsError(try ProviderProfile(.ollamaCloud, model: "local:8b").normalized())
        let access = try ProviderAccess(ProviderProfile(.ollamaCloud), key: "")
        let request = try access.answerRequest(
            instructions: "Задача", text: "Два плюс два?", images: [], maxTokens: 32, timeout: 8)
        XCTAssertEqual(request.url?.absoluteString, "http://127.0.0.1:11434/v1/chat/completions")
        XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
        XCTAssertTrue(String(decoding: try XCTUnwrap(request.httpBody), as: UTF8.self).contains(":cloud"))
    }

    func testActualUsageFormats() throws {
        let codex = PlanUsage.codex([
            "rateLimits": [
                "primary": ["usedPercent": 32.0, "windowDurationMins": 300, "resetsAt": 1820000000.0] as [String: Any],
                "secondary": ["usedPercent": 1.0, "windowDurationMins": 10080] as [String: Any],
            ]
        ])
        XCTAssertEqual(codex.windows.map(\.percent), [68, 99])
        XCTAssertEqual(codex.windows.first?.label, "5 ч")
        XCTAssertNotNil(codex.windows.first?.reset)
        let google = try PlanUsage.gemini([
            "command": [
                "data": [
                    "groups": [
                        [
                            "name": "Gemini Models",
                            "buckets": [
                                ["window": "weekly", "remaining_fraction": 0.75],
                                ["window": "5h", "remaining_fraction": 0.0],
                            ],
                        ],
                        ["name": "Other", "buckets": [["window": "weekly", "remaining_fraction": 0.11]]],
                    ]
                ]
            ]
        ])
        XCTAssertEqual(google.windows.map(\.percent), [75, 0])
        XCTAssertThrowsError(try google.check())
        XCTAssertThrowsError(try PlanUsage.gemini(["status": "ERROR"]))
        let gh = PlanUsage.copilot([
            "quotaSnapshots": [
                "completions": ["remainingPercentage": 0.0],
                "chat": ["isUnlimitedEntitlement": true, "remainingPercentage": 0.0] as [String: Any],
                "premium_interactions": ["remainingPercentage": 51.0],
            ]
        ])
        XCTAssertEqual(gh.windows.map(\.percent), [51])
        var claude = PlanUsage()
        claude.claude(["rateLimitType": "five_hour", "utilization": 0.9])
        XCTAssertEqual(try XCTUnwrap(claude.windows.first?.percent), 10, accuracy: 0.0001)
        claude.claude(["isUsingOverage": true])
        XCTAssertThrowsError(try claude.check())
        XCTAssertTrue(PlanUsage.codex([:]).windows.isEmpty)
    }

    private let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: home.path) { try FileManager.default.removeItem(at: home) }
    }

    // Exercise sandbox-exec, both wire formats and actual pipe lifetimes.
    private func fixture(_ provider: Provider, _ program: String) throws -> PlanClient {
        let install = try installation(program)
        return PlanClient(ProviderProfile(provider)) { _ in install }
    }

    private func installation(_ program: String) throws -> PlanProcess.Installation {
        let fm = FileManager.default
        try fm.createDirectory(at: home, withIntermediateDirectories: true)
        let script = home.appendingPathComponent(UUID().uuidString)
        let body = """
            #!/usr/bin/python3 -I
            import os, sys, json, time
            assert 'GITHUB_TOKEN' not in os.environ and 'ANTHROPIC_API_KEY' not in os.environ
            assert 'private' not in ' '.join(sys.argv[1:])
            def output(obj): print(json.dumps(obj),flush=True)
            """ + "\n" + program
        try body.write(to: script, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
        return PlanProcess.Installation(home: home, binary: script)
    }

    private static let auth = """
        if 'auth' in sys.argv:
            output(dict(loggedIn=True, authMethod='claude.ai',apiProvider='firstParty'))
            sys.exit(0)
        assert '--restricted' in sys.argv and '--no-session-persistence' in sys.argv
        assert sys.argv[sys.argv.index('--tools')+1]==''
        content=sys.stdin.read()
        """ + "\n"

    private func collect(_ client: PlanClient, timeout: Double = 5) async throws -> [String] {
        let answer = client.answer(system: "private instructions", text: "private question", timeout: timeout)
        var values = [String]()
        for try await value in answer.stream { values.append(value) }
        return values
    }

    @MainActor func testSharedSubscriptionRoutesAllLanesAndSurvivesScreenClose() async throws {
        let install = try installation(
            Self.auth + """
                if 'справочную вики' in content:
                    answer=json.dumps(dict(rows=[dict(id=1,title='Заказ',topic='Оплата',summary='Срок 17 дней',terms=['срок'],queries=['Сколько дней?'],anchor=1)]))
                elif 'Реши задания' in content:
                    assert 'SCREENFIXTURE' in content
                    answer='[Э] Видно.'
                else:
                    assert 'VOICEFIXTURE' in content
                    answer='[0] Ответ.'
                output(dict(type='result',is_error=False,subtype='success',result=answer))
                """)
        let access = try ProviderAccess(ProviderProfile(.claudeCode), key: "") { _ in install }
        let store = SessionStore(vault: Vault(root: home.appendingPathComponent("vault")), present: false)
        defer { store.finishQuit() }
        store.prefs.fast = true
        let original = store.prefs.model
        await store.selectProvider(access)
        XCTAssertTrue(store.connected)
        XCTAssertEqual(store.prefs.model, original)
        XCTAssertTrue(store.prefs.fast)
        XCTAssertFalse(store.prefs.useFast)
        let model = store.prefs.answerModel
        let voice = Prompt(question: "VOICEFIXTURE", context: [], passages: [], prefs: store.prefs)
        let first = try await store.client.respond(voice, model: model, fast: false) { _ in }
        XCTAssertEqual(first, "[0] Ответ.")
        let screen = AnswerClient(instructions: ScreenBatch.instructions)
        screen.use(store.client.destination)
        screen.close()
        let crop = ScreenEvidence(text: "SCREENFIXTURE", images: [Data([1, 2, 3])])
        let slide = Prompt(
            question: "SCREENFIXTURE", context: [], passages: [], prefs: store.prefs, origin: .screen, screen: crop)
        XCTAssertTrue(slide.images.isEmpty)
        let second = try await screen.respond(slide, model: model, fast: false) { _ in }
        XCTAssertEqual(second, "[Э] Видно.")
        let compiler = WikiCompiler(model: model, destination: store.client.destination)
        let book = try await compiler.run(
            library: MaterialLibrary([Material(name: "Договор", text: "Срок оплаты составляет 17 дней.")]),
            book: WikiBook())
        XCTAssertEqual(book.notes.values.first?.summary, "Срок 17 дней")
        store.vault.drain()
        let restored = try XCTUnwrap(store.vault.read(Preferences.self, file: "preferences.json"))
        XCTAssertEqual(restored.external, access.profile)
        XCTAssertEqual(restored.model, original)
        XCTAssertTrue(restored.fast)
    }

    func testClaudeStreamsOnlyVisibleAnswer() async throws {
        let cli = try fixture(
            .claudeCode,
            Self.auth + """
                assert 'private question' in content
                output(dict(type='rate_limit_event',rate_limit_info=dict(rateLimitType='five_hour',utilization=.25)))
                for kind, text in [('thinking_delta','hidden'),('text_delta','Четы'),('text_delta','ре')]:
                    output(dict(type='stream_event',event=dict(type='content_block_delta',delta=dict(type=kind,text=text))))
                    time.sleep(.025)
                output(dict(type='result',is_error=False,subtype='success',result='Четыре'))
                """)
        let answers = try await collect(cli)
        XCTAssertTrue(answers.contains("Четы"))
        XCTAssertEqual(answers.last, "Четыре")
        XCTAssertFalse(answers.joined().contains("hidden"))
        let quota = try await cli.usage()
        XCTAssertEqual(quota.windows.first?.percent, 75)
    }

    func testGoogleStreamAndProbe() async throws {
        let cli = try fixture(
            .antigravity,
            """
            assert json.loads(sys.argv[sys.argv.index('--settings')+1])['useG1Credits'] is False
            if 'usage' in sys.argv:
                output(dict(command=dict(data=dict(groups=[dict(name='Gemini Models',buckets=[dict(window='weekly',remaining_fraction=.8)])]))))
            elif 'models' in sys.argv:
                print("gemini-4-hydrogen-low  Gemini Hydrogen\\nother-model   Unavailable")
            else:
                assert '--disable-slash-commands' in sys.argv and '--mode' not in sys.argv
                assert 'command(*)' in json.loads(sys.argv[sys.argv.index('--settings')+1])['permissions']['deny']
                prompt=json.loads(sys.stdin.readline())
                assert prompt['event']=='user' and 'два' in prompt['message']['content']
                output(dict(event='step_update',step_update=dict(step_type='agent_response',text_delta='4')))
                output(dict(event='result',result=dict(status='SUCCESS',response='4')))
            """)
        let models = try await cli.models()
        XCTAssertEqual(models, ["gemini-4-hydrogen-low"])
        try await cli.probe()
    }

    func testCopilotSessionAndFragmentedFrames() async throws {
        let cli = try fixture(
            .copilot,
            """
            assert '--headless' in sys.argv and '--available-tools' in sys.argv
            def frame(obj):
                body=json.dumps(obj,ensure_ascii=False).encode()
                out=sys.stdout.buffer
                out.write(('Content-Length: %d\\r\\n\\r\\n'%len(body)).encode()+body[:7])
                out.flush()
                time.sleep(.005)
                out.write(body[7:])
                out.flush()
            def event(kind,data):
                frame(dict(method='session.event',params=dict(sessionId=session,event=dict(type=kind,data=data))))
            for method in ['connect','auth.getStatus','account.getQuota','models.list','session.create','session.send']:
                n=int(sys.stdin.buffer.readline().split(b':')[1])
                assert not sys.stdin.buffer.readline().strip()
                row=json.loads(sys.stdin.buffer.read(n))
                assert row['method']==method
                p=row['params']
                result={}
                if method=='connect': result=dict(protocolVersion=4)
                if method=='auth.getStatus': result=dict(isAuthenticated=True,authType='user')
                if method=='account.getQuota': result=dict(quotaSnapshots=dict(premium_interactions=dict(remainingPercentage=88)))
                if method=='models.list': result=dict(models=[dict(id='gpt-5.4-mini')])
                if method=='session.create':
                    session=p['sessionId']
                    assert not p['tools']['availableTools'] and not p['enableConfigDiscovery'] and not p['state']['enableCrossSessionStore']
                    assert os.path.samefile(p['configDirectory'],os.getcwd()) and p['events']['streaming']
                    assert p['model']=='gpt-5.4-mini'
                    result=dict(sessionId=session)
                if method=='session.send':
                    assert p['sessionId']==session and p['prompt']=='private question'
                    event('assistant.message_delta',dict(deltaContent='От'))
                frame(dict(id=row['id'],result=result))
            event('assistant.message',dict(content='Ответ'))
            event('session.idle',{})
            """)
        let values = try await collect(cli)
        XCTAssertTrue(values.contains("От"))
        XCTAssertEqual(values.last, "Ответ")
    }

    func testDeniedBeforeSendingAndNoRawDiagnostics() async throws {
        for (provider, script) in [
            (Provider.claudeCode, "output(dict(loggedIn=True,authMethod='api_key'))"),
            (.antigravity, "output(dict(response='Gemini Models\\tWeekly Limit Remaining\\t0%\\t'))"),
            (.claudeCode, Self.auth + "output(dict(type='result',is_error=True,result='synthetic-secret'))"),
        ] {
            let cli = try fixture(provider, script)
            do {
                _ = try await collect(cli)
                XCTFail("Must fail")
            } catch { XCTAssertFalse(error.localizedDescription.contains("synthetic-secret")) }
        }
    }

    func testTimeoutAndPauseStopClient() async throws {
        let cli = try fixture(
            .claudeCode,
            Self.auth + """
                output(dict(type='stream_event',event=dict(delta=dict(type='text_delta',text='Первое'))))
                time.sleep(10)
                output(dict(type='result',is_error=False,subtype='success',result='Поздно'))
                """)
        let start = Date()
        do {
            _ = try await collect(cli, timeout: 0.25)
            XCTFail("Must time out")
        } catch { XCTAssertTrue(error.localizedDescription.contains("вовремя")) }
        let pair = cli.answer(system: "test", text: "test", timeout: 15)
        var received = [String]()
        do {
            for try await word in pair.stream {
                received.append(word)
                pair.continuation.finish(throwing: CancellationError())
            }
            XCTFail("Expected cancellation")
        } catch is CancellationError {}
        XCTAssertEqual(received, ["Первое"])
        XCTAssertLessThan(-start.timeIntervalSinceNow, 5)
    }

    func testOfficialClientsWithoutAccount() async throws {
        guard let directory = ProcessInfo.processInfo.environment["SUFLER_UNSIGNED_CLI_DIR"] else {
            throw XCTSkip("Opt-in official client smoke tests in a temporary signed-out home")
        }
        let root = URL(fileURLWithPath: directory)
        for provider in Provider.plans where provider.cli != nil {
            let binary = root.appendingPathComponent(try XCTUnwrap(provider.cli))
            let install = PlanProcess.Installation(home: root.appendingPathComponent("home"), binary: binary)
            let cli = PlanClient(ProviderProfile(provider)) { _ in install }
            do {
                _ = try await cli.usage()
                XCTFail("Expected a signed-out client")
            } catch {
                XCTAssertTrue(
                    error.localizedDescription == PlanClient.signInRequired(provider).message,
                    "\(provider) · \(error.localizedDescription)")
            }
        }
    }
}
