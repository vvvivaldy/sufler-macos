import AVFoundation
import SwiftUI

struct ConnectionView: View {
    @ObservedObject var store: SessionStore
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Heading("Подключение", "Вход через локальный Codex CLI") {
                    Button {
                        Task { await store.connect(force: true) }
                    } label: {
                        Label("Обновить", systemImage: "arrow.clockwise")
                    }.buttonStyle(ActionStyle()).disabled(store.busyConnecting || store.locked)
                }
                Tile {
                    HStack {
                        StatusDot(color: store.connected ? .green : .orange)
                        Text(
                            store.busyConnecting
                                ? "Проверяю вход…"
                                : store.connected ? "Подписка ChatGPT подключена" : "Требуется подключение"
                        ).font(.headline)
                        Spacer()
                        Link("Использование", destination: URL(string: "https://chatgpt.com/codex/settings/usage")!)
                    }
                    if let message = store.connectionError {
                        Text(message).foregroundStyle(.orange).textSelection(.enabled)
                        Text("Откройте Терминал, введите codex login, войдите через ChatGPT и нажмите «Обновить».")
                            .textSelection(.enabled)
                        Link(
                            "Как установить Codex CLI",
                            destination: URL(string: "https://developers.openai.com/codex/cli/")!)
                    }
                    Divider()
                    HStack {
                        RowLabel("sparkles", "Модель", "Низкий уровень рассуждений")
                        Spacer()
                        if !store.models.isEmpty {
                            Picker("Модель", selection: $store.prefs.model) {
                                ForEach(store.models) { model in Text(model.name).tag(model.id) }
                            }.labelsHidden().frame(width: 225)
                                .onChange(of: store.prefs.model) { _, _ in
                                    if store.selectedModel?.fastTier == nil { store.prefs.fast = false }
                                }
                        } else {
                            Text("Недоступна").foregroundStyle(.secondary)
                        }
                    }
                    HStack {
                        RowLabel("bolt", "Fast", "Может ускорить генерацию. Квота ChatGPT расходуется быстрее.")
                        Spacer()
                        Toggle("Fast", isOn: $store.prefs.fast).labelsHidden().toggleStyle(.switch).disabled(
                            store.selectedModel?.fastTier == nil)
                    }
                    HStack {
                        RowLabel("questionmark.bubble", "Когда подсказывать",
                            store.prefs.sensitivity == .strict ? "Только реплики со знаком вопроса." :
                                "ИИ оценивает реплики по смыслу. Даже пропуск расходует квоту.")
                        Spacer()
                        Picker("Когда подсказывать", selection: $store.prefs.sensitivity) {
                            ForEach(Sensitivity.allCases) { mode in Text(mode.title).tag(mode) }
                        }.labelsHidden().frame(width: 225)
                    }
                }.disabled(store.locked)
                Tile {
                    RowLabel(
                        "waveform", "Telegram TinyASR · русский язык",
                        "Речь распознаётся на Mac. Включите звук звонка на этом устройстве. Все приложения с воспроизведением попадают в канал собеседника."
                    )
                    Divider()
                    HStack {
                        Button("Разрешения") { store.checkPermissions() }
                            .disabled(store.locked || store.busyConnecting)
                        Button("Системное аудио") { privacy("Privacy_ScreenCapture") }
                        Button("Микрофон") { privacy("Privacy_Microphone") }
                        Spacer()
                        Button("Проверить звук") { store.start(test: true) }.buttonStyle(
                            ActionStyle(featured: true, dense: true)
                        ).disabled(store.locked)
                    }
                }
                Note(
                    text:
                        "ChatGPT получает вопрос, недавний диалог, прошлую подсказку, контекст и отрывки материалов. Если вы подключили окно, передаётся текст выбранной области, для мелкого текста и визуальных задач может передаваться изображение внутри выделения. На паузе в памяти остаются до 8 с звука приложений. История и материалы хранятся на Mac в JSON.",
                    icon: "lock")
                HStack {
                    Button("Открыть папку данных") { NSWorkspace.shared.open(store.vault.root) }.buttonStyle(.link)
                    Spacer()
                    Text("Суфлёр \(SuflerVersion.current)  ·  GPLv3+").foregroundStyle(.secondary)
                }.font(.caption)
            }.page()
        }
    }

    private func privacy(_ key: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?" + key) {
            NSWorkspace.shared.open(url)
        }
    }
}
