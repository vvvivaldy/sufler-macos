import XCTest

@testable import Sufler

final class BrowserLoginTests: XCTestCase {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }

    func testPinnedDownloads() async throws {
        guard ProcessInfo.processInfo.environment["SUFLER_FETCH_TEST"] == "1" else {
            throw XCTSkip("Opt-in network install")
        }
        for tool in SubscriptionClient.allCases {
            do {
                let file = try await tool.download(in: root)
                XCTAssertEqual(file, tool.path(in: root))
                XCTAssertTrue(FileManager.default.isExecutableFile(atPath: file.path))
            } catch {
                XCTFail("\(tool.name): \(error.localizedDescription)")
            }
        }
    }

    func testSignedReleases() async throws {
        guard let directory = ProcessInfo.processInfo.environment["SUFLER_INSTALL_FIXTURES"] else {
            throw XCTSkip("Opt-in official arm64 packages")
        }
        let source = URL(fileURLWithPath: directory)
        for tool in SubscriptionClient.allCases {
            let archive = source.appendingPathComponent((tool == .copilot ? "copilot-cli" : tool.rawValue) + ".tar.gz")
            let executable = try tool.install(archive: archive, in: root)
            XCTAssertTrue(FileManager.default.isExecutableFile(atPath: executable.path))
            let other: SubscriptionClient = tool == .codex ? .ollama : .codex
            XCTAssertThrowsError(try other.verify(executable))
        }
        try await checkCodex()
        try await checkOllama()
    }

    @MainActor private func checkCodex() async throws {
        let home = root.appendingPathComponent("codex-home")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: false)
        let client = CodexClient(binary: SubscriptionClient.codex.path(in: root), profile: home)
        defer { client.close() }
        var receivedURL = false
        do {
            try await client.browserLogin(
                open: { url in
                    receivedURL = BrowserSignIn.trusted(url, for: .codex)
                    return false
                }, timeout: 6)
            XCTFail("No browser was opened")
        } catch { XCTAssertTrue(receivedURL, error.localizedDescription) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: home.appendingPathComponent("auth.json").path))
    }

    @MainActor private func checkOllama() async throws {
        let home = root.appendingPathComponent("ollama-home")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: false)
        let service = OllamaSession(port: UInt16.random(in: 50000...64000), home: home)
        defer { service.stop() }
        try await service.ensureRunning(binary: SubscriptionClient.ollama.path(in: root))
        guard service.ownsServer else { return XCTFail("Port occupied") }
        var receivedURL = false
        do {
            try await service.signIn(
                open: { url in
                    receivedURL = BrowserSignIn.trusted(url, for: .ollama)
                    return false
                }, timeout: 15)
            XCTFail("No browser was opened")
        } catch { XCTAssertTrue(receivedURL, error.localizedDescription) }
    }
}

extension BrowserLoginTests {
    func testURLBoundariesAndUnsupportedProviders() throws {
        for tool in SubscriptionClient.allCases {
            XCTAssertTrue(tool.allowsDownload(tool.release.url))
            XCTAssertFalse(tool.allowsDownload(URL(string: "https://example.net/fake.tgz")!))
            XCTAssertFalse(tool.allowsDownload(URL(string: "https://a@release-assets.githubusercontent.com/malware")!))
            XCTAssertFalse(tool.allowsDownload(URL(string: "http://release-assets.githubusercontent.com/test")!))
            XCTAssertEqual(
                tool.allowsDownload(URL(string: "https://release-assets.githubusercontent.com/example")!),
                tool.release.url.host == "github.com")
        }
        for item in Provider.apiCases { XCTAssertNil(SubscriptionClient(item)) }
        for item in Provider.plans { XCTAssertNotNil(SubscriptionClient(item)) }
        let github = URL(string: "https://github.com/login")!
        XCTAssertFalse(BrowserSignIn.trusted(github, for: .copilot))
        XCTAssertTrue(BrowserSignIn.trusted(URL(string: "https://auth.openai.com/oauth/authorize")!, for: .codex))
        XCTAssertTrue(BrowserSignIn.trusted(URL(string: "https://ollama.com/connect?key=dummy")!, for: .ollama))
        for url in [
            "http://auth.openai.com/", "https://auth.openai.com.evil.test/", "https://auth.openai.com@evil.test/",
            "https://ollama.com/connect-more", "https://ollama.com:333/connect", "file:///tmp/test",
            "https://x@ollama.com/connect",
        ] {
            for client in SubscriptionClient.allCases {
                XCTAssertFalse(BrowserSignIn.trusted(URL(string: url)!, for: client))
            }
        }
    }

    func testInvalidPackageCannotReplaceExistingClient() throws {
        let tool = SubscriptionClient.codex
        let target = tool.path(in: root)
        try FileManager.default.createDirectory(
            at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data([1]).write(to: target)
        let archive = root.appendingPathComponent("bad.tar.gz")
        try Data([2]).write(to: archive)
        XCTAssertThrowsError(try tool.install(archive: archive, in: root))
        XCTAssertEqual(try Data(contentsOf: target), Data([1]))
        let link = root.appendingPathComponent("fake")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        XCTAssertThrowsError(try tool.verify(link))
    }

    @MainActor func testInitialSetupAllowsLoginAndCancellationWithNoProfileChange() async throws {
        let store = SessionStore(vault: Vault(root: root), present: false)
        defer { store.finishQuit() }
        store.showingPermissions = true
        XCTAssertFalse(store.canChangeProvider)
        XCTAssertTrue(store.canSignInChatGPT)
        store.prefs.fast = true
        do {
            try await store.signInChatGPT {
                XCTAssertFalse(store.canSignInChatGPT)
                throw CancellationError()
            }
            XCTFail("Cancelled sign-in must not switch services")
        } catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertFalse(store.busyConnecting)
        XCTAssertTrue(store.canSignInChatGPT)
        XCTAssertNil(store.prefs.external)
        XCTAssertTrue(store.prefs.fast)
    }

    @MainActor func testFailedActivationRestoresWorkingConnection() async throws {
        let store = SessionStore(vault: Vault(root: root), present: false)
        defer { store.finishQuit() }
        let previous = try ProviderAccess(ProviderProfile(.ollama, model: "test:1b"), key: "")
        store.prefs.fast = true
        try await store.activateVerified(previous)
        let unavailable = try ProviderAccess(ProviderProfile(.claudeCode), key: "") { _ in throw Issue("offline") }
        do {
            try await store.activateVerified(unavailable)
            XCTFail("Missing client should fail")
        } catch { XCTAssertEqual(error.localizedDescription, "offline") }
        XCTAssertTrue(store.connected)
        XCTAssertTrue(store.prefs.fast)
        XCTAssertEqual(store.prefs.external, previous.profile)
        XCTAssertEqual(store.prefs.savedProfiles, [previous.profile])
        XCTAssertFalse(store.canSignInChatGPT)
        guard case .provider(let access) = store.client.destination else { return XCTFail("Unexpected fallback") }
        XCTAssertEqual(access.profile, previous.profile)
        store.vault.drain()
        let restored = SessionStore(vault: Vault(root: root), present: false)
        defer { restored.finishQuit() }
        XCTAssertEqual(restored.prefs.external, previous.profile)
    }

    private func executable(_ source: String) throws -> URL {
        let url = root.appendingPathComponent(UUID().uuidString)
        let header = "#!/usr/bin/python3 -I\nimport json,sys,os,time\ndef out(o): print(json.dumps(o),flush=True)\n"
        try (header + source).write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
        return url
    }

    private func simulatedCodex(mode: String) throws -> URL {
        try executable(
            """
            mode='\(mode)'
            signed=mode=='active'
            for line in sys.stdin:
                r=json.loads(line)
                if 'id' not in r: continue
                method=r['method']
                result={}
                if method=='account/read': result=dict(account=dict(type='chatgpt') if signed else None)
                if method=='account/login/start':
                    assert not signed and r['params']==dict(type='chatgpt')
                    url='https://auth.openai.com/authorize' if mode!='unsafe' else 'https://auth.openai.com.invalid'
                    result=dict(authUrl=url,loginId='correct')
                if method=='model/list': result=dict(data=[dict(model='gpt-test')])
                out(dict(id=r['id'],result=result))
                if method=='account/login/start':
                    out(dict(method='account/login/completed',params=dict(loginId='other',success=False)))
                    if mode in ['success','denied','missing']:
                        signed=mode=='success'
                        out(dict(method='account/login/completed',params=dict(loginId='correct',success=mode!='denied')))
            """)
    }

    @MainActor func testCodexCallbackMustMatchAndAccountMustBeVerified() async throws {
        for mode in ["success", "active", "denied", "missing", "unsafe", "timeout"] {
            let client = CodexClient(binary: try simulatedCodex(mode: mode), profile: root)
            defer { client.close() }
            var count = 0
            do {
                try await client.browserLogin(
                    open: { _ in
                        count += 1
                        return true
                    }, timeout: 0.6)
                XCTAssertTrue(["success", "active"].contains(mode), mode)
                let models = try await client.connect()
                XCTAssertEqual(models.first?.id, "gpt-test")
            } catch {
                XCTAssertFalse(["success", "active"].contains(mode), "\(mode) \(error)")
                if mode == "timeout" { XCTAssertEqual(error as? Issue, BrowserSignIn.expired) }
            }
            XCTAssertEqual(count, ["unsafe", "active"].contains(mode) ? 0 : 1, mode)
        }
    }
}

extension BrowserLoginTests {
    @MainActor func testOfficialLoginCommandsAndExistingAccountReuse() async throws {
        for provider in [Provider.copilot, .antigravity, .claudeCode] {
            let home = root.appendingPathComponent(provider.rawValue)
            try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
            let script = try executable(
                #"""
                assert 'GITHUB_TOKEN' not in os.environ and 'ANTHROPIC_API_KEY' not in os.environ
                args=sys.argv[1:]
                path=os.path.join(os.environ['HOME'],'account')
                ready=os.path.exists(path)
                if 'login' in args and '--status' not in args:
                    assert not ready and args in [['--no-auto-update','login','--web-flow'],['--no-server','login'],['auth','login','--claudeai']]
                    open(path,'x').close()
                elif '--stdio' in args:
                    for method in ['connect','auth.getStatus','account.getQuota']:
                        size=int(sys.stdin.buffer.readline().split(b':')[1])
                        assert not sys.stdin.buffer.readline().strip()
                        row=json.loads(sys.stdin.buffer.read(size))
                        assert row['method']==method
                        if method=='connect': result=dict(protocolVersion=4)
                        if method=='auth.getStatus': result=dict(isAuthenticated=ready,authType='user')
                        if method=='account.getQuota': result=dict(quotaSnapshots=dict(premium_interactions=dict(remainingPercentage=88)))
                        data=json.dumps(dict(id=row['id'],result=result)).encode()
                        sys.stdout.buffer.write(('Content-Length: %d\r\n\r\n'%len(data)).encode()+data)
                        sys.stdout.buffer.flush()
                        if method=='auth.getStatus' and not ready: break
                elif not ready: sys.exit(1)
                elif 'usage' in args: out(dict(response="Gemini\tweekly\t75%"))
                else: out(dict(loggedIn=True,authMethod='claude.ai'))
                """#)
            let client = PlanClient(ProviderProfile(provider)) { _ in .init(home: home, binary: script) }
            var count = 0
            try await client.authorize { count += 1 }
            try await client.authorize { count += 1 }
            XCTAssertEqual(count, 1)
        }
    }

    @MainActor func testExitZeroWithoutAccountDoesNotConnect() async throws {
        let script = try executable("sys.exit(0 if 'login' in sys.argv else 1)")
        let client = PlanClient(ProviderProfile(.claudeCode)) { _ in .init(home: self.root, binary: script) }
        var called = false
        do {
            try await client.authorize { called = true }
            XCTFail("Client reported no active account")
        } catch { XCTAssertEqual(error as? Issue, PlanClient.signInRequired(.claudeCode)) }
        XCTAssertTrue(called)
    }
}
