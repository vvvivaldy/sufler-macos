import AppKit
import ScreenCaptureKit
import SwiftUI
import XCTest

@testable import Sufler

final class ScreenStreamTests: XCTestCase {
    @MainActor private func wait(until predicate: () -> Bool, seconds: Double = 5) async throws {
        for _ in 0..<Int(seconds * 20) {
            if predicate() { return }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
    }

    /// The test can only see a single window belonging to this test process.
    @MainActor func testNativeStream() async throws {
        guard ProcessInfo.processInfo.environment["SUFLER_STREAM_TEST"] == "1" else {
            throw XCTSkip("Opt-in ScreenCaptureKit test using a synthetic window")
        }
        _ = NSApplication.shared
        let window = NSWindow(contentRect: CGRect(x: 12, y: 60, width: 820, height: 440),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.title = "Суфлёр · тестовое окно"
        window.backgroundColor = .white
        window.isReleasedWhenClosed = false
        let view = try XCTUnwrap(window.contentView)
        func label(_ text: String, _ y: Double) -> NSTextField {
            let field = NSTextField(labelWithString: text)
            field.textColor = .black
            field.font = NSFont.systemFont(ofSize: 28)
            field.frame = CGRect(x: 30, y: y, width: 770, height: 60)
            view.addSubview(field)
            return field
        }
        let question = label("В чём смысл категорического императива Канта?", 320)
        _ = label("За пределами выделения", 40)
        window.orderFrontRegardless()
        defer { window.close() }
        window.display()
        try await Task.sleep(nanoseconds: 320_000_000)
        let available = try await SCShareableContent.currentProcess
        let source = try XCTUnwrap(available.windows.first { $0.windowID == CGWindowID(window.windowNumber) })
        let display = ScreenInput()
        var pages: [ScreenPage] = []
        var failures: [String] = []
        display.onIssue = { failures.append($0); print("Screen error:", $0) }
        display.onPage = { pages.append($0); print("OCR:", $0.text) }
        defer { display.close() }
        await display.open(SCContentFilter(desktopIndependentWindow: source))
        try await wait(until: { display.preview != nil || !failures.isEmpty })
        let preview = try XCTUnwrap(display.preview)
        print("Preview", preview.width, preview.height)
        let whole = try SlideReader.read(preview)
        XCTAssertTrue(whole.text.contains("выделения"))
        XCTAssertTrue(pages.isEmpty)
        // Exercise the real drag and confirmation, with the preview covering
        // the source window. A display capture would feed the preview back.
        let host = NSHostingView(rootView: ScreenEditor(display: display))
        let editor = NSWindow(contentRect: CGRect(origin: CGPoint(x: 90, y: 70), size: host.fittingSize),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        editor.isReleasedWhenClosed = false
        editor.contentView = host
        editor.orderFrontRegardless()
        defer { editor.close() }
        try await Task.sleep(nanoseconds: 300_000_000)
        editor.displayIfNeeded()
        let bounds = host.bounds
        print("Selection editor", bounds)
        func send(_ type: NSEvent.EventType, _ point: CGPoint) throws {
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: editor.windowNumber, context: nil,
                eventNumber: 1, clickCount: 1, pressure: 1))
            editor.sendEvent(event)
        }
        try send(.leftMouseDown, CGPoint(x: 38, y: bounds.height - 96))
        try send(.leftMouseDragged, CGPoint(x: 650, y: bounds.height - 252))
        try send(.leftMouseUp, CGPoint(x: 650, y: bounds.height - 252))
        try await Task.sleep(nanoseconds: 200_000_000)
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: bounds))
        host.cacheDisplay(in: bounds, to: rep)
        let url = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(".build/region.png")
        try rep.representation(using: .png, properties: [:])?.write(to: url)
        try send(.leftMouseDown, CGPoint(x: bounds.width - 92, y: 40))
        try send(.leftMouseUp, CGPoint(x: bounds.width - 92, y: 40))
        try await Task.sleep(nanoseconds: 150_000_000)
        print("Chosen area", display.area)
        XCTAssertTrue(display.connected)
        XCTAssertLessThan(display.area.height, 0.6)
        guard display.connected else { return }
        let start = Date()
        display.listen()
        try await wait(until: { !pages.isEmpty })
        print("First slide ms", Int(-start.timeIntervalSinceNow * 1000))
        let first = try XCTUnwrap(pages.first)
        XCTAssertTrue(first.text.contains("Канта"))
        XCTAssertFalse(first.text.contains("выделения"))
        let image = try XCTUnwrap(first.image)
        let cg = try XCTUnwrap(CGImage(jpegDataProviderSource: CGDataProvider(data: image as CFData)!,
                                       decode: nil, shouldInterpolate: false, intent: .defaultIntent))
        XCTAssertLessThanOrEqual(cg.height, Int(CGFloat(preview.height) * display.area.height) + 2)
        try await Task.sleep(nanoseconds: 900_000_000)
        XCTAssertEqual(pages.count, 1)
        display.pause()
        question.stringValue = "Что такое стоицизм?"
        window.display()
        try await Task.sleep(nanoseconds: 800_000_000)
        XCTAssertEqual(pages.count, 1)
        display.listen()
        try await wait(until: { pages.count > 1 })
        XCTAssertTrue(pages.last?.text.normalized.contains("стоицизм") == true)
        question.stringValue = "Вычислите 12 + 23."
        window.display()
        try await wait(until: { pages.last?.text.contains("23") == true })
        XCTAssertTrue(pages.last?.text.contains("23") == true)
        question.stringValue = "Вычислите 12 + 28."
        window.display()
        try await wait(until: { pages.last?.text.contains("28") == true })
        XCTAssertTrue(pages.last?.text.contains("28") == true)
        // Replace a transient frame during the settling window. The
        // intermediate question must never reach the answer queue.
        try await Task.sleep(nanoseconds: 700_000_000)
        let baseline = pages.count
        question.stringValue = "Сколько будет 111 плюс 222?"
        window.display()
        try await Task.sleep(nanoseconds: 120_000_000)
        question.stringValue = "Какой океан самый"
        let second = label("большой на Земле?", 275)
        window.display()
        try await wait(until: { pages.count > baseline })
        XCTAssertFalse(pages.dropFirst(baseline).contains { $0.text.contains("111") })
        XCTAssertEqual(pages.last?.question, "Какой океан самый большой на Земле?")
        second.removeFromSuperview()
        if ProcessInfo.processInfo.environment["SUFLER_LIVE_STREAM"] == "1" ||
            ProcessInfo.processInfo.environment["SUFLER_LOCAL_API"] != nil {
            try await exerciseLiveSession(display, question: question, window: window)
        }
        display.close()
        XCTAssertTrue(failures.isEmpty)
        XCTAssertNil(display.preview)
        XCTAssertFalse(display.connected)
    }

    @MainActor private func exerciseLiveSession(_ display: ScreenInput, question: NSTextField,
                                               window: NSWindow) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = SessionStore(vault: Vault(root: root), present: false)
        defer { store.finishQuit(); try? FileManager.default.removeItem(at: root) }
        if ProcessInfo.processInfo.environment["SUFLER_LOCAL_API"] != nil {
            await store.selectProvider(try ProviderLiveTests.local())
        } else {
            store.prefs.model = "gpt-6.1-terra"
            await store.connect()
            store.prefs.fast = true
        }
        try await store.client.preflight(model: store.prefs.answerModel)
        store.beginMeeting()
        display.onPage = { [weak store] page in
            print("Live OCR:", page.text)
            store?.receivePage(page)
        }
        question.stringValue = "Какова сумма семи и сорока?"
        window.display()
        try await wait(until: { store.screen.generating })
        XCTAssertTrue(store.screen.generating)
        try await Task.sleep(nanoseconds: 300_000_000)
        store.togglePause()
        display.pause()
        XCTAssertFalse(store.screen.generating)
        XCTAssertTrue(store.sessionHints.isEmpty)
        question.stringValue = "Чему равна сумма чисел 386 и 154?"
        window.display()
        try await Task.sleep(nanoseconds: 300_000_000)
        let start = Date()
        store.togglePause()
        display.listen()
        try await wait(until: { store.screen.drafts.first?.body.isEmpty == false || store.meeting?.hints.last?.origin == .screen }, seconds: 25)
        let elapsed = -start.timeIntervalSinceNow
        try await wait(until: { !store.screen.generating })
        let result = try XCTUnwrap(store.meeting?.hints.last)
        print("Native video to first text:", elapsed, "model", store.screen.firstWords ?? -1, "answer", result.body)
        XCTAssertEqual(store.meeting?.hints.count, 1)
        XCTAssertTrue(result.body.contains("540"))
        XCTAssertNil(result.problem)
        store.stop()
        try await wait(until: { !store.active })
    }
}
