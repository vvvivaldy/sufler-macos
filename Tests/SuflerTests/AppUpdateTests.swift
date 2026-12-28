import XCTest

@testable import Sufler

final class AppUpdateTests: XCTestCase {
    @MainActor func testUpdateInterlock() {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = SessionStore(vault: Vault(root: root), present: false)
        defer { store.finishQuit(); try? FileManager.default.removeItem(at: root) }
        let refuse: (@escaping () -> Void) throws -> Void = { _ in XCTFail("Should not start a check") }
        for phase in [Phase.preparing, .listening, .checking, .finishing] {
            store.phase = phase
            store.runUpdateCheck(refuse)
        }
        store.phase = .idle
        store.importing = true
        store.runUpdateCheck(refuse)
        store.importing = false
        store.previewing = true
        store.runUpdateCheck(refuse)
        store.previewing = false
        store.busyConnecting = true
        store.runUpdateCheck(refuse)
        store.busyConnecting = false

        var complete: (() -> Void)?
        XCTAssertTrue(store.canCheckForUpdates)
        store.runUpdateCheck { complete = $0 }
        XCTAssertTrue(store.locked)
        store.start(test: true)
        XCTAssertFalse(store.active)
        store.runUpdateCheck(refuse)
        complete?()
        XCTAssertTrue(store.canCheckForUpdates)
        store.runUpdateCheck { _ in throw Issue("Test error") }
        XCTAssertEqual(store.notice, "Test error")
        XCTAssertTrue(store.canCheckForUpdates)
    }

    @MainActor func testUpdateConfiguration() throws {
        let callback = NSSelectorFromString("updater:didFinishUpdateCycleForUpdateCheck:error:")
        XCTAssertTrue(AppUpdates().responds(to: callback))
        let file = URL(fileURLWithPath: "Resources/Info.plist")
        let config = try XCTUnwrap(try PropertyListSerialization.propertyList(
            from: Data(contentsOf: file), format: nil) as? [String: Any])
        XCTAssertEqual(config["CFBundleShortVersionString"] as? String, SuflerVersion.current)
        XCTAssertEqual(config["SUFeedURL"] as? String,
                       "https://github.com/vvvivaldy/sufler-macos/releases/latest/download/appcast.xml")
        XCTAssertEqual(Data(base64Encoded: config["SUPublicEDKey"] as? String ?? "")?.count, 32)
        for key in ["SURequireSignedFeed", "SURequireFeedBundleIdentifier", "SUVerifyUpdateBeforeExtraction"] {
            XCTAssertEqual(config[key] as? Bool, true, key)
        }
        XCTAssertEqual(config["SUSignedFeedFailureExpirationInterval"] as? Int, 0)
        for key in ["SUEnableAutomaticChecks", "SUAllowsAutomaticUpdates", "SUAutomaticallyUpdate",
                    "SUEnableSystemProfiling", "SUAllowsPackageUpdates", "SUAllowsKeyRotationBeforeExtraction"] {
            XCTAssertEqual(config[key] as? Bool, false, key)
        }
    }
}
