import SwiftUI

struct ProviderEditor: View {
    @ObservedObject var store: SessionStore
    @Environment(\.dismiss) private var dismiss
    @State private var selection: Provider?
    @State private var draft: ProviderProfile
    @State private var key = ""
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
                Picker("Сервис", selection: $selection) {
                    Text("ChatGPT · подписка").tag(Optional<Provider>.none)
                    Divider()
                    ForEach(Provider.allCases) { provider in
                        Text(provider == .compatible ? "Другой · OpenAI-совместимый" : provider.name)
                            .tag(Optional(provider))
                    }
                }
                .onChange(of: selection) { _, value in
                    key = ""
                    problem = nil
                    models = []
                    guard let value else { return }
                    draft = store.prefs.savedProfiles?.last { $0.provider == value } ?? ProviderProfile(value)
                }
                Divider()
                if let provider = selection {
                    fields(provider)
                } else {
                    RowLabel(
                        "person.crop.circle", "Подписка ChatGPT через Codex",
                        "Используется вход в Codex на этом Mac. Ответы и сборка вики расходуют квоту подписки.")
                    Link("Установить Codex CLI", destination: URL(string: "https://developers.openai.com/codex/cli/")!)
                }
            }.disabled(busy)
            if let provider = selection {
                Note(
                    text: provider.local
                        ? "Проверка отправит короткий пример локальному серверу. Для работы без облака выберите загруженную на Mac модель."
                        : "Проверка отправит один короткий пример без ваших данных. Действует тариф сервера. Квота ChatGPT не расходуется. Ключ хранится в Связке ключей macOS.",
                    icon: "lock")
            }
            if let problem {
                Label(problem, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if busy { ProgressView().controlSize(.small) }
                Spacer()
                Button("Отмена") {
                    operation?.cancel()
                    dismiss()
                }
                .keyboardShortcut(.cancelAction).disabled(committing)
                Button(selection == nil ? "Выбрать ChatGPT" : "Проверить и подключить") { start(check: true) }
                    .buttonStyle(ActionStyle(featured: true, dense: true))
                    .keyboardShortcut(.defaultAction)
                    .disabled(busy || (selection != nil && draft.model.clean.isEmpty))
            }
        }
        .padding(24).frame(width: 535).background(Color(nsColor: .windowBackgroundColor)).tint(.pine)
        .interactiveDismissDisabled(busy)
        .onDisappear { if !committing { operation?.cancel() } }
        .alert("Удалить API-ключ из Связки ключей?", isPresented: $confirmingRemoval) {
            Button("Отмена", role: .cancel) {}
            Button("Удалить", role: .destructive) { forget() }
        } message: {
            Text("Для повторного подключения к \(draft.name) понадобится новый ввод ключа.")
        }
    }

    @ViewBuilder private func fields(_ provider: Provider) -> some View {
        if provider == .compatible {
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
        if provider != .ollama {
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
        Toggle("Передавать изображения выбранной области", isOn: $draft.images)
            .toggleStyle(.switch).controlSize(.small)
        Text(
            draft.images
                ? "Включайте только для моделей с поддержкой изображений. Проверка тестирует текст."
                : "Экран читается на Mac. Модель получит только текст, без изображений."
        )
        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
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
                    committing = true
                    await store.selectProvider(nil)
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
                if !check {
                    let names = try await connection.models(access)
                    try Task.checkCancellation()
                    models = names
                    search = ""
                    showList = true
                    return
                }
                let started = Date()
                _ = try await connection.probe(access)
                let elapsed = -started.timeIntervalSinceNow
                try Task.checkCancellation()
                guard store.canChangeProvider else { throw Issue("Завершите текущую операцию.") }
                committing = true
                if !key.clean.isEmpty { try await store.keys.save(access) }
                await store.selectProvider(access)
                onVerified(elapsed)
                dismiss()
            } catch {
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
