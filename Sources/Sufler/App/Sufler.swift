import AppKit
import SwiftUI

@main
struct SuflerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var store = SessionStore()

    var body: some Scene {
        Window("Суфлёр", id: "home") {
            ContentView(store: store)
                .task {
                    delegate.store = store
                    await store.launch()
                }
                .onReceive(
                    NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
                ) { _ in
                    store.refreshPanel()
                }
        }
        .defaultSize(width: 1000, height: 696)
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(after: .appInfo) {
                UpdateButton(store: store, inMenu: true)
            }
            CommandGroup(replacing: .newItem) {}
            CommandMenu("Сеанс") {
                SessionActions(store: store)
            }
        }
        MenuBarExtra {
            Tray(store: store)
        } label: {
            Label(
                store.active ? "Суфлёр включён" : "Суфлёр",
                systemImage: store.active ? "waveform.circle.fill" : "text.bubble")
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var store: SessionStore?
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        signal(SIGPIPE, SIG_IGN)
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let store else { return .terminateNow }
        if store.active || store.importing {
            store.onFinish = { NSApp.reply(toApplicationShouldTerminate: true) }
            store.stop()
            return .terminateLater
        }
        store.finishQuit()
        return .terminateNow
    }
}

struct Tray: View {
    @ObservedObject var store: SessionStore
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        Button("Открыть Суфлёр") {
            openWindow(id: "home")
            NSApp.activate(ignoringOtherApps: true)
        }
        SessionActions(store: store)
        Divider()
        Button("Выйти из Суфлёра") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }
}

struct SessionActions: View {
    @ObservedObject var store: SessionStore
    var body: some View {
        if store.active {
            if store.phase == .listening {
                Button(store.paused ? "Продолжить" : "Пауза") { store.togglePause() }
                if store.paused {
                    Button("Продолжить с последними 8 с") { store.togglePause(rewind: true) }
                }
            }
            Button("Остановить") { store.stop() }
                .keyboardShortcut(".", modifiers: [.command, .shift])
                .disabled(store.phase == .preparing || store.phase == .finishing)
        } else {
            Button("Начать сеанс") { store.start() }
                .disabled(store.locked || (!store.connected && store.selected?.materials.isEmpty != false))
            Button(store.watching ? "Скрыть окно" : "Предпросмотр") { store.togglePreview() }
                .disabled(store.showingPermissions || store.choosingScreen)
        }
    }
}
