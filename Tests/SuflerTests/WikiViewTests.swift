import AppKit
import SwiftUI
import XCTest

@testable import Sufler

final class WikiViewTests: XCTestCase {
    @MainActor func testMaterialScreens() async throws {
        guard ProcessInfo.processInfo.environment["SUFLER_SNAPSHOTS"] == "1" else {
            throw XCTSkip("Opt-in native library snapshots with synthetic files")
        }
        let app = NSApplication.shared
        let dir = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let vault = Vault(root: temp)
        let fixture = WikiFixture.cases
        let names = [
            "Хранение файлов", "Возврат покупки", "Доступ в кабинет", "Пропуска", "Командировки",
            "Льготы на проезд", "Прокат", "Правила перевозки", "Зимняя сессия", "Стипендии",
        ]
        let files = names.enumerated().map { n, title in Material(name: title + ".md", text: fixture[n].text) }
        let box = CollectionBox(title: "Справочник", materials: files)
        let library = MaterialLibrary(files)
        var book = WikiBook()
        let topics = [
            "Восстановление данных", "Заказы", "Доступ в кабинет", "Офис", "Поездки", "Проезд",
            "Прокат", "Багаж", "Обучение", "Стипендии",
        ]
        book.append(
            library.parts.enumerated().map { n, part in
                WikiBook.Note(
                    document: part.document, revision: part.revision, start: 0, anchor: 0, name: part.name,
                    title: names[n], topic: topics[n], summary: files[n].text, terms: [names[n]],
                    queries: [fixture[n].question])
            })
        vault.write(box, file: box.path)
        vault.drain()
        let store = SessionStore(vault: vault, present: false)
        defer {
            store.finishQuit()
            try? FileManager.default.removeItem(at: temp)
        }
        app.applicationIconImage = NSImage(contentsOf: dir.appendingPathComponent("Resources/Sufler.icns"))
        store.models = [ModelChoice(id: store.prefs.model, name: "GPT-6.1 Terra", fastTier: "priority")]
        store.section = .materials
        store.prefs.setID = box.id
        func snapshot<V: View>(_ root: V, _ name: String, _ size: CGSize, dark: Bool = false) async throws {
            let frame = CGRect(origin: .zero, size: size)
            let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            defer { window.close() }
            let view = NSHostingView(rootView: root)
            view.frame = frame
            window.contentView = view
            window.setContentSize(size)
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            try await Task.sleep(nanoseconds: 300_000_000)
            window.displayIfNeeded()
            view.layoutSubtreeIfNeeded()
            // The unconstrained fitting size includes every scroll row.
            // Verify the minimum and the actual constrained window instead.
            let minimum = NSHostingController(rootView: root).sizeThatFits(in: CGSize(width: size.width, height: 0))
            XCTAssertLessThanOrEqual(minimum.height, size.height + 1)
            XCTAssertLessThanOrEqual(minimum.width, size.width + 1)
            XCTAssertEqual(view.bounds.size, size)
            let image = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: image)
            let data = try XCTUnwrap(image.representation(using: .png, properties: [:]))
            try data.write(to: dir.appendingPathComponent(".build/\(name).png"))
        }
        try await snapshot(ContentView(store: store), "wiki-new", CGSize(width: 875, height: 605), dark: true)
        vault.saveWiki(book, id: box.id, render: library, title: box.title)
        vault.drain()
        store.shelf.select(box, changed: true)
        try await snapshot(ContentView(store: store), "wiki-ready", CGSize(width: 1000, height: 696))
        let reader = WikiReader(book: book, library: library, vault: vault, boxID: box.id)
        try await snapshot(reader, "wiki-reader", CGSize(width: 780, height: 515))
    }
}
