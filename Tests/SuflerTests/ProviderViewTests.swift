import SwiftUI
import XCTest

@testable import Sufler

final class ProviderViewTests: XCTestCase {
    @MainActor private func capture<V: View>(_ view: V, name: String, size: CGSize? = nil, dark: Bool = false)
        async throws
    {
        let host = NSHostingView(rootView: view)
        let frame = CGRect(origin: .zero, size: size ?? host.fittingSize)
        XCTAssertLessThanOrEqual(frame.height, 605)
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        window.setContentSize(frame.size)
        try await Task.sleep(nanoseconds: 180_000_000)
        window.displayIfNeeded()
        host.layoutSubtreeIfNeeded()
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        try png.write(to: root.appendingPathComponent(".build/provider-" + name + ".png"))
        XCTAssertGreaterThan(png.count, 8000)
    }

    @MainActor func testProviderForms() async throws {
        guard ProcessInfo.processInfo.environment["SUFLER_SNAPSHOTS"] == "1" else {
            throw XCTSkip("Opt-in provider form snapshots")
        }
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = SessionStore(vault: Vault(root: root), present: false)
        defer {
            store.finishQuit()
            try? FileManager.default.removeItem(at: root)
        }
        store.section = .connection
        store.models = [ModelChoice(id: store.prefs.model, name: "GPT-6.1 Terra", fastTier: "priority")]
        let minimum = CGSize(width: 875, height: 605)
        try await capture(ContentView(store: store), name: "subscription", size: minimum)
        try await capture(ProviderEditor(store: store) { _ in }, name: "chatgpt")
        store.connectionError = "Чтобы начать, войдите через ChatGPT или выберите другой сервис."
        try await capture(ContentView(store: store), name: "signin", size: minimum)
        store.connectionError = nil
        for service in Provider.plans {
            store.prefs.external = ProviderProfile(service)
            try await capture(ProviderEditor(store: store) { _ in }, name: service.rawValue, dark: service == .copilot)
        }
        var gemini = ProviderProfile(.gemini)
        gemini.images = true
        await store.selectProvider(try ProviderAccess(gemini, key: "synthetic"))
        try await capture(ContentView(store: store), name: "connection", size: minimum, dark: true)
        try await capture(ProviderEditor(store: store) { _ in }, name: "gemini", dark: true)
        let custom = ProviderProfile(.compatible, model: "qwen-test", address: "http://127.0.0.1:8080/v1")
        await store.selectProvider(try ProviderAccess(custom, key: ""))
        try await capture(ProviderEditor(store: store) { _ in }, name: "custom")
        await store.selectProvider(try ProviderAccess(ProviderProfile(.ollama, model: "qwen3:4b-instruct"), key: ""))
        try await capture(ProviderEditor(store: store) { _ in }, name: "ollama")
    }
}
