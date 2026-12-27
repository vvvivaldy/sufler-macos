import AVFoundation
import SwiftUI

struct ConnectionView: View {
    @ObservedObject var store: SessionStore
    @ObservedObject private var shelf: MaterialShelf
    @State private var editing = false
    @State private var verified: Double?
    @State private var usage: PlanUsage?
    @State private var refreshing = false
    @State private var refreshID = UUID()
    @State private var forceRefresh = false

    init(store: SessionStore) {
        self.store = store
        self.shelf = store.shelf
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Heading("Подключение", "Выберите, какая модель будет подсказывать") {
                    Button {
                        editing = true
                    } label: {
                        Label("Сменить сервис", systemImage: "arrow.triangle.2.circlepath")
                    }.buttonStyle(ActionStyle(featured: true, dense: true)).disabled(!store.canChangeProvider)
                }
                Tile {
                    HStack {
                        StatusDot(color: store.connected ? .green : .orange)
                        Text(store.prefs.external?.provider.name ?? "ChatGPT · подписка").font(.headline)
                        Spacer()
                        if store.busyConnecting {
                            ProgressView().controlSize(.small)
                        } else if store.prefs.external != nil {
                            Button("Настроить") { editing = true }.disabled(!store.canChangeProvider)
                        } else {
                            Link("Использование", destination: URL(string: "https://chatgpt.com/codex/settings/usage")!)
                            Button("Обновить") { Task { await store.connect(force: true) } }
                                .disabled(!store.canChangeProvider)
                        }
                    }
                    if store.connected && !store.busyConnecting && (store.prefs.external?.provider.plan ?? true) {
                        quotaRow
                    }
                    if let message = store.connectionError {
                        Text(message).foregroundStyle(.orange).textSelection(.enabled)
                        if store.prefs.external == nil {
                            ChatGPTLoginButton(store: store)
                        }
                    }
                    if shelf.compiling {
                        Text("Сервис можно сменить после остановки сборки вики.").foregroundStyle(.secondary)
                    }
                    Divider()
                    if let profile = store.prefs.external {
                        RowLabel(
                            "sparkles", profile.model,
                            profile.images
                                ? "Текст и изображения выбранной области" : "Только текст, включая вопросы с экрана")
                        if let url = try? profile.endpoint() {
                            Text(verbatim: url.absoluteString).font(.caption).foregroundStyle(.secondary)
                                .textSelection(.enabled).lineLimit(2)
                        }
                        if store.connected {
                            if let verified {
                                Label(
                                    "Получен тестовый ответ за \(verified, specifier: "%.1f") с",
                                    systemImage: "checkmark.circle.fill"
                                )
                                .foregroundStyle(Color.sea)
                            } else {
                                Text("Настройки загружены. Для проверки модели нажмите «Настроить».").foregroundStyle(
                                    .secondary)
                            }
                        }
                    } else {
                        subscription
                    }
                    HStack {
                        RowLabel(
                            "questionmark.bubble", "Когда подсказывать",
                            store.prefs.sensitivity == .strict
                                ? "Только реплики со знаком вопроса."
                                : "ИИ оценивает реплики по смыслу. Каждая оценка — запрос к модели.")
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
                        "\(store.prefs.providerName) получает вопрос, недавний диалог, прошлую подсказку, контекст и отрывки материалов. Для выбранного окна передаётся \(store.prefs.sendImages ? "текст и при необходимости изображение выделенной области" : "только распознанный текст"). На паузе в памяти остаётся до 8 с звука приложений. История и материалы хранятся на Mac.",
                    icon: "lock")
                HStack {
                    Button("Открыть папку данных") { NSWorkspace.shared.open(store.vault.root) }.buttonStyle(.link)
                    Spacer()
                    Text("Суфлёр \(SuflerVersion.current)  ·  GPLv3+").foregroundStyle(.secondary)
                }.font(.caption)
            }.page()
        }
        .sheet(isPresented: $editing) {
            ProviderEditor(store: store) { verified = $0 }
        }
    }

    private var quotaRow: some View {
        let provider = store.prefs.external?.provider
        let key = store.prefs.providerName + store.prefs.answerModel + refreshID.uuidString
        return HStack(spacing: 10) {
            if let usage, !usage.windows.isEmpty {
                Text("Осталось").foregroundStyle(.secondary)
                Text(usage.summary).fontWeight(.medium).monospacedDigit()
                    .foregroundStyle(usage.depleted ? Color.orange : Color.sea)
                    .help(
                        usage.windows.compactMap { window in
                            window.reset.map {
                                "\(window.label) · обновление \($0.formatted(date: .abbreviated, time: .shortened))"
                            }
                        }.joined(separator: "\n"))
            } else if refreshing {
                Text("Проверяю лимиты…").foregroundStyle(.secondary)
            } else {
                Text(
                    provider == .claudeCode
                        ? "Лимиты из последнего ответа или в аккаунте Claude"
                        : "Проверьте остаток квоты в аккаунте сервиса."
                )
                .foregroundStyle(.secondary)
            }
            Spacer()
            if let url = provider?.usageURL { Link("Лимиты и оплата ↗", destination: url) }
            if provider != .ollamaCloud && provider != .claudeCode {
                Button {
                    forceRefresh = true
                    refreshID = UUID()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.borderless).help("Обновить остаток квоты без запроса к модели")
                .disabled(refreshing)
            }
        }
        .font(.callout)
        .task(id: key) {
            usage = nil
            refreshing = false
            guard store.launched, provider != .ollamaCloud, !store.busyConnecting else { return }
            refreshing = true
            let refresh = forceRefresh
            forceRefresh = false
            let result = try? await store.client.usage(refresh: refresh)
            guard !Task.isCancelled else { return }
            usage = result
            refreshing = false
        }
    }

    @ViewBuilder private var subscription: some View {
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
    }

    private func privacy(_ key: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?" + key) {
            NSWorkspace.shared.open(url)
        }
    }
}

/// Direct sign-in on first launch, without a trip through the service picker.
struct ChatGPTLoginButton: View {
    @ObservedObject var store: SessionStore
    @StateObject private var signIn = BrowserSignIn()
    @State private var attempt: Task<Void, Never>?
    @State private var committing = false
    @State private var issue: String?
    var connected: () -> Void = {}

    var body: some View {
        HStack(spacing: 10) {
            if attempt != nil {
                ProgressView().controlSize(.small)
                Text(signIn.status.isEmpty ? "Подключаю…" : signIn.status).font(.callout)
                Button("Отмена") { attempt?.cancel() }.disabled(committing)
            } else {
                Button("Войти через ChatGPT") {
                    issue = nil
                    attempt = Task { @MainActor in
                        defer {
                            attempt = nil
                            committing = false
                        }
                        do {
                            try await store.signInChatGPT {
                                try await signIn.chatGPT()
                                try Task.checkCancellation()
                                committing = true
                            }
                            connected()
                        } catch {
                            if !Task.isCancelled { issue = error.localizedDescription }
                        }
                    }
                }.buttonStyle(ActionStyle(featured: true, dense: true)).disabled(!store.canSignInChatGPT)
                if let issue {
                    Text(issue).font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                } else if SubscriptionClient.codex.existing() == nil {
                    Text("Codex загрузится автоматически · \(SubscriptionClient.codex.size)").font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }.onDisappear { if !committing { attempt?.cancel() } }
    }
}
