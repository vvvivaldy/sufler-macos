import XCTest
@testable import Sufler

final class PermissionTests: XCTestCase {
    func testFirstLaunchAndUpdate() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertTrue(AccessSetup.requiresCheck(microphone: false, defaults: defaults))
        defaults.set(AccessSetup.build, forKey: AccessSetup.key)
        XCTAssertFalse(AccessSetup.requiresCheck(microphone: false, defaults: defaults))
        defaults.set("older", forKey: AccessSetup.key)
        XCTAssertTrue(AccessSetup.requiresCheck(microphone: false, defaults: defaults))
    }

    @MainActor func testSetupBlocksSessionAndDoesNotTouchHistory() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let vault = Vault(root: dir)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = SessionStore(vault: vault, present: false)
        defer { store.finishQuit() }
        store.checkPermissions()
        store.start()
        XCTAssertTrue(store.showingPermissions && store.locked)
        XCTAssertFalse(store.active)
        XCTAssertNil(store.meeting)
        let history = dir.appendingPathComponent("Meetings")
        let fixture = history.appendingPathComponent("existing.json")
        let content = Data("backup".utf8)
        try content.write(to: fixture)
        try vault.checkStorage()
        XCTAssertEqual(try Data(contentsOf: fixture), content)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: history.path), ["existing.json"])
        XCTAssertThrowsError(try Vault(root: fixture).checkStorage())
    }

    @MainActor func testCodexFileRestrictions() throws {
        guard ProcessInfo.processInfo.environment["SUFLER_SANDBOX_TEST"] == "1" else {
            throw XCTSkip("Runs sandbox-exec in a temporary test home")
        }
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        for folder in ["Documents", "Desktop", "Downloads", "allowed"] {
            let directory = home.appendingPathComponent(folder)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let file = directory.appendingPathComponent("fixture")
            try Data("local".utf8).write(to: file)
            let process = Process()
            process.currentDirectoryURL = home
            process.executableURL = CodexClient.launcher
            process.arguments = try CodexClient.restrictedArguments(URL(fileURLWithPath: "/bin/cat"), home: home) + [file.path]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
            process.waitUntilExit()
            XCTAssertEqual(process.terminationStatus == 0, folder == "allowed", folder)
        }
    }
}
