import SwiftUI

struct ProviderEditor: View {
    @ObservedObject var store: SessionStore
    @Environment(\.dismiss) private var dismiss
    @State private var selection: Provider?
    @State private var draft: ProviderProfile
    @State private var key = ""
    @StateObject private var signIn = BrowserSignIn()
    @State private var problem: String?
    @State private var models = [String]()
    @State private var showList = false
    @State private var search = ""
    @State private var confirmingRemoval = false
    @State private var operation: Task<Void, Never>?
    @State private var committing = false
    var onVerified: (Double?) -> Void

    init(store: SessionStore, onVerified: @escaping (Double?) -> Void) {
        self.store = store
        self.onVerified = onVerified
        _selection = State(initialValue: store.prefs.external?.provider)
        _draft = State(initialValue: store.prefs.external ?? ProviderProfile(.compatible))
    }

    private var busy: Bool { operation != nil }
    private var saved: ProviderProfile? {
        guard let account = try? draft.keyAccount() else { return nil }
        return store.prefs.savedProfiles?.last { (try? $0.keyAccount()) == account && $0.keyed }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Heading("Сервис ответов", "Для разговора, вопросов с экрана и сборки вики") {}
            Tile {
                Picker(
                    "Способ подключения",
                    selection: Binding(
                        get: { selection?.plan ?? true },
                        set: { subscription in
                            let current = store.prefs.external?.provider
                            if (current?.plan ?? true) == subscription {
                                selection = current
                            } else {
                                selection = subscription ? nil : .deepSeek
                            }
                        })
                ) {
                    Text("Подписка").tag(true)
                    Text("API и локальные").tag(false)
                }.pickerStyle(.segmented).labelsHidden()
                Picker("Сервис", selection: $selection) {
                    if selection?.plan ?? true { Text("ChatGPT · Codex").tag(Optional<Provider>.none) }
                    ForEach((selection?.plan ?? true) ? Provider.plans : Provider.apiCases) { provider in
                        Text(provider == .compatible ? "Другой · OpenAI-совместимый" : provider.name)
                            .tag(Optional(provider))
                    }
                }
                .onChange(of: selection) { _, value in
                    key = ""
                    problem = nil
                    models = []
                    guard let value else { return }
                    draft =
                        store.prefs.external?.provider == value
                        ? store.prefs.external ?? ProviderProfile(value)
                        : store.prefs.savedProfiles?.last { $0.provider == value } ?? ProviderProfile(value)
                }
                Divider()
                if let provider = selection {
                    fields(provider)
                } else {
                    RowLabel(
                        "person.crop.circle", "Подписка ChatGPT через Codex",
                        "Используется вход в Codex на этом Mac. Ответы и сборка вики расходуют квоту подписки.")
                    setupInfo(.codex)
                }
            }.disabled(busy)
            if let provider = selection {
                Note(
                    text: provider.plan
                        ? "Проверка отправит один пример без личных данных. Расходуется квота сервиса. Автоматического перехода на API нет."
                        : provider.local
                            ? "Проверка отправит короткий пример локальному серверу. Для работы без облака выберите загруженную на Mac модель."
                            : "Проверка отправит один короткий пример без ваших данных. Действует тариф сервера. Квота ChatGPT не расходуется. Ключ хранится в Связке ключей macOS.",
                    icon: "lock")
            }
            if let problem {
                Label(problem, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if busy {
                    ProgressView().controlSize(.small)
                    Text(signIn.status.isEmpty ? "Проверяю…" : signIn.status)
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Button("Отмена") {
                    operation?.cancel()
                    dismiss()
                }
                .keyboardShortcut(.cancelAction).disabled(committing)
                Button(buttonTitle) { start(check: true) }
                    .buttonStyle(ActionStyle(featured: true, dense: true))
                    .keyboardShortcut(.defaultAction)
                    .disabled(busy || (selection != nil && draft.model.clean.isEmpty))
            }
        }
        .padding(24).frame(width: 535).background(Color(nsColor: .windowBackgroundColor)).tint(.pine)
        .interactiveDismissDisabled(busy)
        .onDisappear {
            if !committing {
                operation?.cancel()
                if store.prefs.external?.provider != .ollamaCloud { OllamaSession.shared.stop() }
            }
        }
        .alert("Удалить API-ключ из Связки ключей?", isPresented: $confirmingRemoval) {
            Button("Отмена", role: .cancel) {}
            Button("Удалить", role: .destructive) { forget() }
        } message: {
            Text("Для повторного подключения к \(draft.name) понадобится новый ввод ключа.")
        }
    }

    @ViewBuilder private func fields(_ provider: Provider) -> some View {
        if provider.plan {
            if let tool = SubscriptionClient(provider) { setupInfo(tool) }
            Text(planNote(provider)).font(.callout).fixedSize(horizontal: false, vertical: true)
        } else if provider == .compatible {
            HStack {
                TextField("Базовый адрес API, например https://example.com/v1", text: $draft.address)
                    .textFieldStyle(.roundedBorder)
                    .onChange(of: draft.address) { _, _ in
                        key = ""
                        models = []
                        problem = nil
                    }
                let other = (store.prefs.savedProfiles ?? []).filter { $0.provider == .compatible }
                if other.count > 1 || other.first.map({ $0.address != draft.address }) == true {
                    Menu("Адреса") {
                        ForEach(other, id: \.address) { item in
                            Button(item.address) { draft = item }
                        }
                    }.fixedSize()
                }
            }
            Text("Chat Completions · HTTPS или HTTP на этом Mac. Указывайте только доверенный адрес без ключа.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        } else {
            Text(provider.local ? "Запустите сервер \(provider.name) на этом Mac · \(provider.base)" : provider.base)
                .font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
        }
        if !provider.plan && provider != .ollama {
            HStack {
                SecureField(
                    saved != nil
                        ? "Ключ сохранён · введите новый для замены"
                        : provider.keyRequired ? "API-ключ" : "API-ключ, если нужен", text: $key
                )
                .textFieldStyle(.roundedBorder).onChange(of: key) { _, _ in models = [] }
                if saved != nil {
                    Button("Удалить ключ") { confirmingRemoval = true }.buttonStyle(.link)
                }
            }
        }
        HStack {
            TextField("Идентификатор модели", text: $draft.model).textFieldStyle(.roundedBorder)
            Button("Список моделей") { start(check: false) }
                .popover(isPresented: $showList, arrowEdge: .bottom) { catalog }
        }
        if provider.cli == nil {
            Toggle("Передавать изображения выбранной области", isOn: $draft.images)
                .toggleStyle(.switch).controlSize(.small)
        }
        Text(
            draft.images
                ? "Включайте только для моделей с поддержкой изображений. Проверка тестирует текст."
                : "Экран читается на Mac. Модель получит только текст, без изображений."
        )
        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private var buttonTitle: String {
        if store.connected && store.prefs.external?.provider == selection {
            return selection == nil ? "Проверить подключение" : "Проверить и подключить"
        }
        return selection?.loginTitle ?? "Войти через ChatGPT"
    }

    @ViewBuilder private func setupInfo(_ tool: SubscriptionClient) -> some View {
        let installed = tool.existing() != nil
        HStack {
            Label(
                installed ? "\(tool.name) найден" : "\(tool.name) · \(tool.size)",
                systemImage: installed ? "checkmark.circle.fill" : "arrow.down.circle"
            )
            .foregroundStyle(Color.sea)
            Spacer()
            if tool == .claude {
                Link("Условия ↗", destination: URL(string: "https://code.claude.com/docs/en/legal-and-compliance")!)
            }
            if let url = selection?.usageURL { Link("Лимиты и оплата ↗", destination: url) }
        }.font(.callout)
        Text(
            installed
                ? "Используем существующий вход. При необходимости клиент откроет браузер."
                : "При подключении Суфлёр сам загрузит и проверит официальный клиент. Завершите вход в браузере."
        )
        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private func planNote(_ provider: Provider) -> String {
        switch provider {
        case .antigravity:
            "Войдите в личный аккаунт Google. Суфлёр отключает дополнительные AI-кредиты для своих запросов в Antigravity."
        case .copilot:
            "Выберите доступную в Copilot модель GPT, Claude или Gemini. Проверьте бюджет дополнительных расходов в GitHub."
        case .claudeCode:
            "Вход выполняется в официальном Claude Code по вашей подписке. Проверьте настройки платного перерасхода в Claude."
        case .ollamaCloud:
            "Выберите облачную модель с окончанием :cloud или -cloud. Запросы уходят в облако. Могут расходоваться купленные кредиты."
        default: ""
        }
    }

    private var catalog: some View {
        let matches = models.filter { search.clean.isEmpty || $0.localizedCaseInsensitiveContains(search.clean) }
        return VStack(alignment: .leading, spacing: 9) {
            TextField("Найти модель", text: $search).textFieldStyle(.roundedBorder)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(matches, id: \.self) { id in
                        Button {
                            draft.model = id
                            showList = false
                        } label: {
                            Text(verbatim: id).lineLimit(2).padding(6).frame(maxWidth: .infinity, alignment: .leading)
                                .background(
                                    id == draft.model ? Color.sea.opacity(0.15) : .clear,
                                    in: RoundedRectangle(cornerRadius: 6)
                                )
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                    if matches.isEmpty { Text("Нет совпадений").foregroundStyle(.secondary) }
                }
            }
        }.frame(width: 365, height: 245).padding(14)
    }

    private func start(check: Bool) {
        guard !busy else { return }
        problem = nil
        operation = Task { @MainActor in
            defer { operation = nil }
            do {
                guard let selection else {
                    try await signIn.chatGPT()
                    try Task.checkCancellation()
                    committing = true
                    try await store.activateVerified(nil)
                    onVerified(nil)
                    dismiss()
                    return
                }
                let connection = ProviderHTTP()
                if !check && selection == .openRouter {
                    let names = try await connection.publicOpenRouterModels()
                    try Task.checkCancellation()
                    models = names
                    search = ""
                    showList = true
                    return
                }
                var profile = draft
                profile.keyed = selection.keyRequired || saved != nil || !key.clean.isEmpty
                if selection.keyRequired && saved == nil && key.clean.isEmpty {
                    throw Issue("Введите API-ключ для \(selection.name).")
                }
                let access = try await store.keys.resolve(profile, entered: key, needsModel: check)
                try Task.checkCancellation()
                if selection.plan { try await signIn.authorize(access) }
                try Task.checkCancellation()
                let plan = access.planClient
                if !check {
                    let names: [String]
                    if let plan { names = try await plan.models() } else { names = try await connection.models(access) }
                    try Task.checkCancellation()
                    models = names
                    search = ""
                    showList = true
                    return
                }
                if selection == .ollama && Provider.cloudModel(access.profile.model) {
                    throw Issue("Для облачной модели выберите «Подписка» → Ollama Cloud.")
                }
                let elapsed = try await signIn.probe(access, http: connection)
                try Task.checkCancellation()
                guard store.canChangeProvider else { throw Issue("Завершите текущую операцию.") }
                committing = true
                if !key.clean.isEmpty { try await store.keys.save(access) }
                try await store.activateVerified(access)
                onVerified(elapsed)
                dismiss()
            } catch {
                if selection == .ollamaCloud && store.prefs.external?.provider != .ollamaCloud {
                    OllamaSession.shared.stop()
                }
                committing = false
                if !Task.isCancelled {
                    problem = error.localizedDescription + (check ? "" : " Модель можно ввести вручную.")
                }
            }
        }
    }

    private func forget() {
        guard let saved else { return }
        committing = true
        operation = Task { @MainActor in
            defer {
                operation = nil
                committing = false
            }
            do {
                try await store.forgetKey(for: saved)
                key = ""
                models = []
                problem = nil
                onVerified(nil)
            } catch { problem = error.localizedDescription }
        }
    }
}
