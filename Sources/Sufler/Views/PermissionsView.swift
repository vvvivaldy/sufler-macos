import AVFoundation
import SwiftUI

enum AccessSetup {
    // An ad hoc build may require a new decision from macOS after an update.
    static let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "local"
    static let key = "checkedPermissionsBuild"

    static func needsMicrophoneRequest(_ enabled: Bool) -> Bool {
        enabled && AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined
    }

    static func requiresCheck(microphone: Bool, defaults: UserDefaults = .standard) -> Bool {
        defaults.string(forKey: key) != build || needsMicrophoneRequest(microphone)
    }
}

struct PermissionsView: View {
    @ObservedObject var store: SessionStore
    @State private var microphone = Check.waiting
    @State private var playback = Check.waiting
    @State private var storage = Check.waiting
    @State private var connection = Check.waiting
    @State private var finished = false

    private enum Check {
        case waiting, checking
        case done(String)
        case problem(String)

        var failed: Bool {
            if case .problem = self { return true }
            return false
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Разрешения Суфлёра").font(.system(size: 23, weight: .bold, design: .rounded))
            Text(
                "Если macOS запросит доступ, выберите «Разрешить». Во время проверки звук не сохраняется и не распознаётся."
            )
            .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 12) {
                row("mic", "Микрофон", microphone)
                Divider()
                row("waveform", "Системное аудио", playback)
                Divider()
                row("folder", "Материалы и история", storage)
                Divider()
                row("bubble.left", store.prefs.providerName, connection)
            }.padding(16).background(.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 14))
            if finished && connection.failed && store.prefs.external == nil {
                ChatGPTLoginButton(store: store) { connection = .done("Подключено через ChatGPT.") }
            }
            Text("Для звонка достаточно локальных копий материалов. Доступ ко всему диску не нужен.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                if finished {
                    if microphone.failed || playback.failed {
                        Button("Настройки macOS") {
                            let pane = microphone.failed ? "Privacy_Microphone" : "Privacy_ScreenCapture"
                            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?" + pane)
                            {
                                NSWorkspace.shared.open(url)
                            }
                        }
                    }
                    if microphone.failed || playback.failed || storage.failed || connection.failed {
                        Button("Повторить") { Task { await run() } }
                    }
                }
                Spacer()
                Button(finished ? "Готово" : "Идёт проверка…") {
                    if !playback.failed && !storage.failed {
                        UserDefaults.standard.set(AccessSetup.build, forKey: AccessSetup.key)
                    }
                    store.showingPermissions = false
                }.buttonStyle(ActionStyle(featured: true)).disabled(!finished)
            }.disabled(store.busyConnecting)
        }
        .padding(26).frame(width: 520).tint(.pine)
        .task { await run() }
    }

    private func row(_ icon: String, _ label: String, _ state: Check) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).foregroundStyle(Color.sea).font(.title3).frame(width: 24)
            VStack(alignment: .leading, spacing: 3) {
                Text(label).font(.headline)
                Group {
                    switch state {
                    case .waiting: Text("Ожидает проверки")
                    case .checking: Text("Проверяю…")
                    case .done(let text), .problem(let text): Text(text)
                    }
                }.font(.callout).foregroundStyle(state.failed ? Color.orange : .secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            switch state {
            case .waiting: Image(systemName: "circle").foregroundStyle(.tertiary)
            case .checking: ProgressView().controlSize(.small)
            case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.sea)
            case .problem: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
        }
    }

    @MainActor private func run() async {
        finished = false
        microphone = .checking
        playback = .waiting
        storage = .waiting
        connection = .waiting
        if store.prefs.microphone {
            if AccessSetup.needsMicrophoneRequest(true) { _ = await AVCaptureDevice.requestAccess(for: .audio) }
            microphone =
                AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
                ? .done("Доступ разрешён. Суфлёр сможет учитывать ваши реплики.")
                : .problem("Нет доступа. Будет слышен только собеседник.")
        } else {
            microphone = .done("Выключен в настройках сеанса.")
        }
        guard !Task.isCancelled else { return }
        playback = .checking
        do {
            try await Task.detached { try PlaybackTap.requestAccess() }.value
            // A successful device start does not prove that the tap receives speech.
            playback = .done("Аудиоканал создан. Перед звонком нажмите «Проверить звук».")
        } catch { playback = .problem("Разрешите системное аудио в настройках macOS и перезапустите Суфлёр.") }
        guard !Task.isCancelled else { return }
        storage = .checking
        do {
            try await Task.detached { [vault = store.vault] in try vault.checkStorage() }.value
            storage = .done("Чтение и запись в папке Суфлёра доступны.")
        } catch { storage = .problem("Папка Суфлёра недоступна. Проверьте права и свободное место.") }
        guard !Task.isCancelled else { return }
        connection = .checking
        if !store.connected { await store.connect() }
        if store.connected {
            do {
                try await store.client.preflight(model: store.prefs.answerModel)
                connection = .done("Настройки проверены. Запрос модели не отправлялся.")
            } catch { connection = .problem(error.localizedDescription) }
        } else {
            connection = .problem("Выберите сервис в разделе «Подключение».")
        }
        finished = true
    }
}
