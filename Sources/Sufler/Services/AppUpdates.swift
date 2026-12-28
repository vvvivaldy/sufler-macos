import AppKit
import Sparkle

/// Sparkle is created only after an explicit user action. The containing
/// session prevents calls and imports from starting during installation.
@MainActor
final class AppUpdates: NSObject, SPUUpdaterDelegate {
    private lazy var controller = SPUStandardUpdaterController(
        startingUpdater: false, updaterDelegate: self, userDriverDelegate: nil)
    private var started = false
    private var completion: (() -> Void)?

    func check(completion: @escaping () -> Void) throws {
        if !started {
            try controller.updater.start()
            started = true
        }
        guard controller.updater.canCheckForUpdates else {
            throw Issue("Проверка обновлений уже выполняется.")
        }
        self.completion = completion
        NSApp.activate(ignoringOtherApps: true)
        controller.checkForUpdates(nil)
    }

    func updater(
        _ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: Error?
    ) {
        let finished = completion
        completion = nil
        finished?()
    }
}
