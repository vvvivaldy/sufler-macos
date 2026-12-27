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
        overlay.show(settings: OverlaySettings(), hints: [.example, .followUp], progress: false, preview: true, fallback: nil)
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
        // Preview shows the previous turn, then starts the new one on its own.
        let scroller = try XCTUnwrap(content.subviews.compactMap { $0 as? NSScrollView }.first)
        let document = try XCTUnwrap(scroller.documentView)
        XCTAssertEqual(document.subviews.count, 1)
        try await Task.sleep(nanoseconds: 1_300_000_000)
        XCTAssertEqual(document.subviews.count, 2)
        overlay.jump()
        try await Task.sleep(nanoseconds: 120_000_000)
        XCTAssertEqual(document.subviews.count, 2)
        XCTAssertGreaterThan(scroller.contentView.bounds.minY, 20)
        let end = try XCTUnwrap(content.bitmapImageRepForCachingDisplay(in: content.bounds))
        content.cacheDisplay(in: content.bounds, to: end)
        try end.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent(".build/history.png"))
        let wheel = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel,
            wheelCount: 1, wheel1: 1400, wheel2: 0, wheel3: 0))
        scroller.scrollWheel(with: try XCTUnwrap(NSEvent(cgEvent: wheel)))
        try await Task.sleep(nanoseconds: 240_000_000)
        XCTAssertTrue(overlay.browsing)
        var fast = OverlaySettings()
        fast.instant = true
        let items: [Hint] = [.example, .followUp, Hint(question: "Третий вопрос?", body: "Третий ответ.")]
        overlay.show(settings: fast, hints: items, progress: true, preview: false, fallback: nil)
        XCTAssertTrue(overlay.browsing)
        XCTAssertEqual(document.subviews.count, 3)
        XCTAssertEqual(scroller.contentView.bounds.minY, 0)
        overlay.jump()
        XCTAssertFalse(overlay.browsing)
        XCTAssertEqual(scroller.contentView.bounds.maxY, document.bounds.maxY, accuracy: 1)
        try await Task.sleep(nanoseconds: 150_000_000)
        let point = CGPoint(x: 52, y: actual.frame.height - 22)
        let date = ProcessInfo.processInfo.systemUptime
        func mouse(_ type: NSEvent.EventType, _ location: CGPoint) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(with: type, location: location, modifierFlags: [], timestamp: date,
                windowNumber: actual.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        }
        let start = actual.frame
        var position: CGPoint?
        overlay.onDrag = { _, x, y in position = CGPoint(x: x, y: y) }
        actual.sendEvent(try mouse(.leftMouseDown, point))
        actual.sendEvent(try mouse(.leftMouseDragged, CGPoint(x: point.x + 82, y: point.y - 47)))
        actual.sendEvent(try mouse(.leftMouseUp, point))
        print("Drag", start, "to", actual.frame)
        XCTAssertNotNil(position)
        XCTAssertEqual(actual.frame.minX, start.minX + 82, accuracy: 1)
        XCTAssertEqual(actual.frame.minY, start.minY - 47, accuracy: 1)
        XCTAssertFalse(actual.isKeyWindow)
        overlay.hide()
        XCTAssertTrue(document.subviews.isEmpty)
        overlay.show(settings: OverlaySettings(), hints: [], progress: false, preview: false, fallback: nil)
        XCTAssertFalse(actual.ignoresMouseEvents)
        XCTAssertLessThan(actual.frame.height, 100)
        var settings = OverlaySettings()
        settings.width = 400
        settings.size = 34
        settings.y = 1
        overlay.show(settings: settings, hints: [.example, .followUp], progress: false, preview: false, fallback: nil)
        print("Narrow panel:", actual.frame)
        XCTAssertGreaterThan(actual.frame.height, 240)
        XCTAssertEqual(actual.frame.width, 400)
        XCTAssertTrue(actual.screen?.visibleFrame.contains(actual.frame) == true)
        func capture(_ name: String) async throws {
            try await Task.sleep(nanoseconds: 120_000_000)
            content.layoutSubtreeIfNeeded()
            let rep = try XCTUnwrap(content.bitmapImageRepForCachingDisplay(in: content.bounds))
            content.cacheDisplay(in: content.bounds, to: rep)
            let data = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
            try data.write(to: dir.appendingPathComponent(".build/\(name).png"))
        }
        func press(_ distanceFromRight: CGFloat) async throws {
            let p = CGPoint(x: actual.frame.width - distanceFromRight, y: actual.frame.height - 22)
            actual.sendEvent(try mouse(.leftMouseDown, p))
            actual.sendEvent(try mouse(.leftMouseUp, p))
            try await Task.sleep(nanoseconds: 80_000_000)
        }
        var actions: [Bool] = []
        overlay.onPause = { actions.append($0) }
        try await capture("small")
        try await press(95)
        XCTAssertEqual(actions, [false])
        overlay.show(settings: settings, hints: [.example, .followUp], progress: false, preview: false,
                     fallback: nil, paused: true)
        try await capture("pause")
        try await press(95)
        try await press(200)
        XCTAssertEqual(actions, [false, false, true])
        XCTAssertFalse(actual.isKeyWindow)
        overlay.hide()
        overlay.show(settings: settings, hints: [], progress: false, preview: false, fallback: nil, paused: true)
        try await capture("compact")
        try await press(70)
        try await press(170)
        XCTAssertEqual(actions, [false, false, true, false, true])
        store.beginMeeting()
        store.meeting?.hints = [.example]
        store.togglePause()
        try await Task.sleep(nanoseconds: 180_000_000)
        window.displayIfNeeded()
        let paused = try XCTUnwrap(hosted.bitmapImageRepForCachingDisplay(in: hosted.bounds))
        hosted.cacheDisplay(in: hosted.bounds, to: paused)
        try paused.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent(".build/pause-main.png"))
        store.stop()
        for _ in 0..<100 where store.active { try await Task.sleep(nanoseconds: 20_000_000) }
        window.close()
    }
}
