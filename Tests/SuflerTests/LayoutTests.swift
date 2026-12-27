import SwiftUI
import XCTest

@testable import Sufler

final class LayoutTests: XCTestCase {
    @MainActor func testScreens() async throws {
        guard ProcessInfo.processInfo.environment["SUFLER_SNAPSHOTS"] == "1" else {
            throw XCTSkip("Opt-in AppKit layout test")
        }
        let app = NSApplication.shared
        let dir = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = SessionStore(vault: Vault(root: root), present: false)
        defer {
            store.finishQuit()
            try? FileManager.default.removeItem(at: root)
        }
        app.applicationIconImage = NSImage(contentsOf: dir.appendingPathComponent("Resources/Sufler.icns"))
        let frame = CGRect(x: 0, y: 0, width: 1000, height: 696)
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let hosted = NSHostingView(rootView: ContentView(store: store))
        hosted.frame = frame
        window.contentView = hosted
        window.setContentSize(frame.size)
        store.models = [ModelChoice(id: store.prefs.model, name: "GPT-6 Luna", fastTier: "priority")]
        for (i, section) in (SectionID.allCases + [.start]).enumerated() {
            if i == SectionID.allCases.count {
                store.phase = .checking
                store.receive(.level(.me, 0.008))
                store.receive(
                    .phrase(Utterance(speaker: .other, text: "Тест звука. Сколько времени займёт подключение команды?"))
                )
                XCTAssertTrue(store.echoActive)
                XCTAssertNil(store.testLines[.me])
            }
            store.section = section
            window.appearance = NSAppearance(named: i == 2 ? .darkAqua : .aqua)
            try await Task.sleep(nanoseconds: 240_000_000)
            window.displayIfNeeded()
            hosted.layoutSubtreeIfNeeded()
            let image = try XCTUnwrap(hosted.bitmapImageRepForCachingDisplay(in: hosted.bounds))
            hosted.cacheDisplay(in: hosted.bounds, to: image)
            let data = try XCTUnwrap(image.representation(using: .png, properties: [:]))
            try data.write(to: dir.appendingPathComponent(".build/view-\(i).png"))
            XCTAssertGreaterThan(data.count, 10000)
        }
        let overlay = OverlayController()
        defer { overlay.hide() }
        overlay.show(settings: OverlaySettings(), hint: .example, progress: false, preview: true, fallback: nil)
        let actual = try XCTUnwrap(overlay.panel)
        print("Preview panel:", actual.frame)
        XCTAssertGreaterThan(actual.frame.height, 140)
        XCTAssertLessThan(actual.frame.height, 420)
        XCTAssertFalse(actual.ignoresMouseEvents)
        try await Task.sleep(nanoseconds: 150_000_000)
        let content = try XCTUnwrap(actual.contentView)
        let png = try XCTUnwrap(content.bitmapImageRepForCachingDisplay(in: content.bounds))
        content.cacheDisplay(in: content.bounds, to: png)
        try png.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent(".build/panel.png"))
        overlay.show(settings: OverlaySettings(), hint: nil, progress: false, preview: false, fallback: nil)
        XCTAssertTrue(actual.ignoresMouseEvents)
        XCTAssertLessThan(actual.frame.height, 100)
        var settings = OverlaySettings()
        settings.width = 400
        settings.size = 34
        settings.y = 1
        overlay.show(settings: settings, hint: .example, progress: false, preview: false, fallback: nil)
        print("Narrow panel:", actual.frame)
        XCTAssertGreaterThan(actual.frame.height, 240)
        XCTAssertEqual(actual.frame.width, 400)
        XCTAssertTrue(actual.screen?.visibleFrame.contains(actual.frame) == true)
        window.close()
    }
}
