import AVFoundation
import AppKit
import SwiftUI

enum SectionID: String, CaseIterable, Identifiable {
    case start = "Сеанс"
    case materials = "Материалы"
    case panel = "Суфлёр"
    case history = "История"
    case connection = "Подключение"
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .start: "waveform"
        case .materials: "folder"
        case .panel: "rectangle.inset.filled.and.person.filled"
        case .history: "clock.arrow.circlepath"
        case .connection: "slider.horizontal.3"
        }
    }
}

enum Phase { case idle, preparing, listening, checking, finishing }

@MainActor
final class SessionStore: ObservableObject {
    @Published var section = SectionID.start
    @Published var prefs = Preferences() {
        didSet {
            if prefs != oldValue && canSavePrefs { vault.write(prefs, file: "preferences.json") }
            if prefs.triggers != oldValue.triggers { resetCue() }
            if prefs.setID != oldValue.setID {
                shelf.select(selected)
                importReport = nil
            }
            if prefs.overlay != oldValue.overlay || prefs.screenOverlay != oldValue.screenOverlay {
                refreshPanel()
            }
        }
    }
    @Published var boxes: [CollectionBox] = []
    @Published var history: [Meeting] = []
    @Published var meeting: Meeting?
    @Published var phase = Phase.idle
    @Published var models = [ModelChoice]()
    @Published var busyConnecting = false
    @Published var connectionError: String?
    @Published var warning: String?
    @Published var notice: String?
    private lazy var appUpdates = AppUpdates()
    @Published private(set) var checkingForUpdates = false
    @Published var importing = false
    @Published private(set) var importReport: String?
    let shelf: MaterialShelf
    @Published var showingPermissions = false
    private(set) var launched = false
    @Published var previewing = false
    @Published var rehearsing = false
    @Published var current: Hint?
    @Published var generating = false
    @Published var firstWords: TimeInterval?
    @Published var micPartial = ""
    @Published var remotePartial = ""
    @Published var micLevel = 0.0
    @Published var remoteLevel = 0.0
    @Published var heardRemote = false
    @Published var heardMic = false
    @Published var testLines: [Speaker: String] = [:]
    @Published var echoActive = false
    @Published var preparingIndex = false
    @Published private(set) var paused = false
    @Published private(set) var awaitingQuestion = false
    @Published var choosingScreen = false
    let display = ScreenInput()
    let screen: ScreenAnswers
    private let screenClient = AnswerClient(instructions: ScreenBatch.instructions, maxTokens: 2048)
    private var slides = ScreenMemory()
    private var cue = ReadingCue()
    private var cueTimeout: Task<Void, Never>?
    private var screenExpiry: Task<Void, Never>?
    let vault: Vault
    private var canSavePrefs = true
    let client = AnswerClient()
    let keys: ProviderKeys
    private var capture: AudioInput?
    private var synthesizer: AVSpeechSynthesizer?
    private var sequence = UUID()
    private var gate = QuestionGate()
    private var search = MaterialIndex()
    private var delayed: Task<Void, Never>?
    private var responding: Task<Void, Never>?
    private var queue: [CallInput] = []
    private var progressID = UUID()
    private var activity: NSObjectProtocol?
    private let overlay: OverlayController?
    private let screenPanel: OverlayController?
    var onFinish: (() -> Void)?

    init(vault: Vault = Vault(), present: Bool = true, keys: ProviderKeys = ProviderKeys()) {
        self.keys = keys
        self.screen = ScreenAnswers(client: screenClient)
        self.vault = vault
        self.shelf = MaterialShelf(vault: vault)
        self.overlay = present ? OverlayController() : nil
        self.screenPanel = present ? OverlayController(forScreen: true) : nil
        vault.report = { [weak self] text in DispatchQueue.main.async { self?.notice = text } }
        overlay?.onClose = { [weak self] in self?.hidePreview() }
        overlay?.onPause = { [weak self] in self?.togglePause(rewind: $0) }
        screenPanel?.onClose = overlay?.onClose
        screenPanel?.onPause = overlay?.onPause
        screenPanel?.onMove = { [weak self] step in
            guard let self else { return }
            self.screen.move(step)
            if let task = self.screen.selectedTask { self.slides.focus(task) }
        }
        screenPanel?.onDrag = { [weak self] screen, x, y in
            guard let self else { return }
            var p = self.prefs.screenOverlay
            p.screenID = screen
            p.x = x
            p.y = y
            self.prefs.screenOverlay = p
        }
        screen.makeBatch = { [weak self] tasks, evidence in
            let prefs = self?.prefs ?? Preferences(), models = self?.models ?? []
            let index = self?.search ?? MaterialIndex()
            let dialogue = Array(self?.meeting?.transcript.suffix(6) ?? [])
            return await Task.detached(priority: .userInitiated) {
                ScreenBatch(tasks, evidence: evidence, prefs: prefs, models: models, index: index, dialogue: dialogue)
            }.value
        }
        screen.changed = { [weak self] answers in
            guard let self, self.phase == .listening, !self.paused else { return }
            if !answers.isEmpty {
                self.meeting?.hints.append(contentsOf: answers)
                self.persist()
            } else {
                self.objectWillChange.send()
            }
            self.refreshScreen()
        }
        screen.failed = { [weak self] tasks in self?.slides.allowSpokenRetry(tasks) }
        display.onLive = { [weak self] in
            guard let self, self.phase == .listening, !self.paused else { return }
            self.screen.prepare(model: self.prefs.answerModel)
            self.refreshScreen()
        }
        display.onPage = { [weak self] in self?.receivePage($0) }
        display.onSelecting = { [weak self] choosing in
            guard let self else { return }
            self.choosingScreen = choosing
            if choosing && self.connected { self.screen.prepare(model: self.prefs.answerModel) }
        }
        display.onClear = { [weak self] in self?.clearDisplay() }
        display.onIssue = { [weak self] text in
            guard let self else { return }
            if self.phase == .listening {
                self.warning = text
                self.refreshPanel()
            } else if !self.active { self.notice = text }
        }
        overlay?.onDrag = { [weak self] screen, x, y in
            guard let self else { return }
            var p = self.prefs.overlay
            p.screenID = screen
            p.x = x
            p.y = y
            self.prefs.overlay = p
        }
        client.onDisconnect = { [weak self] message in
            self?.models = []
            self?.connectionError = message
        }
        do {
            if let stored = try vault.read(Preferences.self, file: "preferences.json") { prefs = stored }
        } catch {
            canSavePrefs = false
            notice = "Не удалось прочитать настройки. Исходный файл сохранён. Изменения действуют до выхода."
        }
        if prefs.external != nil || !canSavePrefs {
            route(.unavailable(Issue("Проверьте сервис в разделе «Подключение».")))
        }
        // Freeze both initial positions before either panel is dragged.
        let initialScreen = prefs.screenOverlay
        prefs.screenOverlay = initialScreen
        do {
            boxes = try vault.readMany(CollectionBox.self, folder: "Materials").sorted {
                $0.title.localizedStandardCompare($1.title) == .orderedAscending
            }
            history = try vault.readMany(Meeting.self, folder: "Meetings").sorted { $0.started > $1.started }
            if prefs.setID != nil && selected == nil { prefs.setID = nil }
            shelf.select(selected)
        } catch { notice = "Не удалось открыть хранилище. \(error.localizedDescription)" }
    }

    var selected: CollectionBox? { boxes.first { $0.id == prefs.setID } }
    var selectedModel: ModelChoice? { models.first { $0.id == prefs.answerModel } }
    var active: Bool { phase != .idle }
    var locked: Bool {
        active || rehearsing || importing || preparingIndex || showingPermissions || choosingScreen || checkingForUpdates
    }
    var connected: Bool { selectedModel != nil && connectionError == nil }
    var watching: Bool { active || rehearsing || previewing }

    func launch() async {
        guard !launched else { return }
        launched = true
        if AccessSetup.requiresCheck(microphone: prefs.microphone) {
            showingPermissions = true
        } else {
            await connect()
            if connected { client.prepareTurn(model: prefs.answerModel) }
        }
    }

    func checkPermissions() {
        guard !locked, !busyConnecting else { return }
        hidePreview()
        showingPermissions = true
    }

    private func route(_ destination: AnswerDestination) {
        screen.close()
        screenClient.use(destination)
        client.use(destination)
        models = []
    }

    var canCheckForUpdates: Bool { canChangeProvider && !previewing }

    func checkForUpdates() {
        runUpdateCheck(appUpdates.check)
    }

    func runUpdateCheck(_ start: (@escaping () -> Void) throws -> Void) {
        guard canCheckForUpdates else { return }
        checkingForUpdates = true
        do {
            try start { [weak self] in self?.checkingForUpdates = false }
        } catch {
            checkingForUpdates = false
            notice = error.localizedDescription
        }
    }

    var canChangeProvider: Bool { !locked && !busyConnecting && !shelf.compiling }

    var canSignInChatGPT: Bool {
        prefs.external == nil && !busyConnecting && (canChangeProvider || showingPermissions)
    }

    /// During initial setup the service picker is locked, but the default
    /// account can still be connected without changing the selected service.
    func signInChatGPT(_ login: () async throws -> Void) async throws {
        guard canSignInChatGPT else { throw Issue("Завершите текущую операцию.") }
        busyConnecting = true
        do {
            try await login()
            try Task.checkCancellation()
        } catch {
            busyConnecting = false
            throw error
        }
        busyConnecting = false
        guard canSignInChatGPT else { throw Issue("Завершите текущую операцию.") }
        await connect(force: true)
        guard connected else { throw Issue(connectionError ?? "Не удалось подключиться к ChatGPT.") }
    }

    func selectProvider(_ access: ProviderAccess?) async {
        guard canChangeProvider else { return }
        var updated = prefs
        updated.external = access?.profile
        if let profile = access?.profile {
            let previous = (prefs.savedProfiles ?? []).filter { $0.provider != profile.provider || $0.address != profile.address }
            updated.savedProfiles = previous + [profile]
        }
        prefs = updated
        await connect(force: true, checked: access)
    }

    // Do not leave an unavailable profile selected if the client exits
    // between its successful setup probe and final connection.
    func activateVerified(_ access: ProviderAccess?) async throws {
        try Task.checkCancellation()
        guard canChangeProvider else { throw Issue("Завершите текущую операцию.") }
        let previous = prefs
        let destination = client.destination
        let previousModels = models
        let previousError = connectionError
        await selectProvider(access)
        guard connected, prefs.external == access?.profile else {
            let error = Issue(connectionError ?? "Не удалось подключиться к сервису.")
            prefs = previous
            route(destination)
            models = previousModels
            connectionError = previousError
            throw error
        }
        if prefs.external?.provider != .ollamaCloud { OllamaSession.shared.stop() }
    }

    func forgetKey(for profile: ProviderProfile) async throws {
        guard canChangeProvider else { throw Issue("Завершите текущую операцию.") }
        busyConnecting = true
        defer { busyConnecting = false }
        let account = try profile.keyAccount()
        try await keys.remove(profile)
        prefs.savedProfiles?.removeAll { (try? $0.keyAccount()) == account }
        if let active = prefs.external, (try? active.keyAccount()) == account {
            let issue = Issue("Ключ удалён. Введите новый ключ или выберите другой сервис.")
            route(.unavailable(issue))
            connectionError = issue.message
        }
    }

    func connect(force: Bool = false, checked: ProviderAccess? = nil) async {
        guard !busyConnecting else { return }
        busyConnecting = true
        connectionError = nil
        defer { busyConnecting = false }
        do {
            if let profile = prefs.external {
                route(.unavailable(Issue("Настройте подключение к выбранному сервису.")))
                let resolved: ProviderAccess
                if let checked, checked.profile == profile { resolved = checked }
                else { resolved = try await keys.resolve(profile) }
                if profile.provider == .ollamaCloud && checked == nil {
                    try await OllamaSession.shared.ensureRunning()
                }
                route(.provider(resolved))
            } else if force {
                route(.subscription)
            }
            let list = try await client.connect()
            models = list
            guard prefs.external == nil else { return }
            if selectedModel == nil {
                let fallbacks = ["gpt-6.1-terra", "gpt-6-luna", "gpt-6.2-sol", "gpt-5.6-luna", "gpt-5.4-mini"]
                prefs.model = fallbacks.first(where: { key in list.contains { $0.id == key } }) ?? list[0].id
            }
            if selectedModel?.fastTier == nil { prefs.fast = false }
        } catch {
            models = []
            connectionError = error.localizedDescription
        }
    }

    func addCollection(_ title: String) {
        let box = CollectionBox(title: String(title.clean.prefix(120)))
        guard !box.title.isEmpty else { return }
        boxes.append(box)
        vault.write(box, file: box.path)
        prefs.setID = box.id
    }

    func updateCollection(_ id: UUID, change: (inout CollectionBox) -> Void) {
        guard let i = boxes.firstIndex(where: { $0.id == id }) else { return }
        if prefs.setID == id { shelf.stop(reload: false) }
        change(&boxes[i])
        vault.updateMaterials(boxes[i])
        importReport = nil
        if prefs.setID == id { shelf.select(boxes[i], changed: true) }
    }

    func importFiles(_ urls: [URL], into id: UUID) {
        guard !locked, !urls.isEmpty, let box = boxes.first(where: { $0.id == id }) else { return }
        importing = true
        importReport = "Читаю файлы…"
        if prefs.setID == id { shelf.stop() }
        Task {
            let progress: (Int) -> Void = { [weak self] count in
                DispatchQueue.main.async {
                    guard let self, self.importing else { return }
                    self.importReport = "Обработано файлов · \(count)"
                }
            }
            let result = await Task.detached(priority: .userInitiated) {
                MaterialImport(urls, existing: box.materials, progress: progress)
            }.value
            if !result.added.isEmpty {
                updateCollection(id) { $0.materials.append(contentsOf: result.added) }
            }
            importing = false
            importReport = result.report
            if !result.details.isEmpty { notice = ([result.report] + result.details).joined(separator: "\n") }
            if onFinish != nil { finishQuit() }
        }
    }

    func removeCollection(_ box: CollectionBox) {
        if prefs.setID == box.id { shelf.select(nil) }
        do {
            try vault.removeWiki(box.id)
            try vault.delete(box.path)
            boxes.removeAll { $0.id == box.id }
            if prefs.setID == box.id { prefs.setID = nil }
        } catch {
            shelf.select(selected)
            notice = error.localizedDescription
        }
    }

    func removeMeeting(_ call: Meeting) {
        do {
            try vault.delete(call.path)
            history.removeAll { $0.id == call.id }
        } catch { notice = error.localizedDescription }
    }

    func togglePreview() {
        if previewing || rehearsing {
            hidePreview()
        } else if !active {
            previewing = true
            refreshPanel()
        }
    }

    func hidePreview() {
        guard !active else { return }
        if rehearsing { cancelAnswer() }
        rehearsing = false
        previewing = false
        overlay?.hide()
        screenPanel?.hide()
    }

    var sessionHints: [Hint] {
        var items = meeting?.hints ?? []
        if let current, !items.contains(where: { $0.id == current.id }) { items.append(current) }
        items += screen.drafts
        return items.sorted { $0.at < $1.at }
    }

    private func refreshScreen() {
        guard let screenPanel else { return }
        if phase == .listening, display.connected || slides.current != nil || screen.generating {
            let cards = (meeting?.hints.filter { $0.origin == .screen } ?? []) + screen.drafts
            screenPanel.show(settings: prefs.screenOverlay, hints: cards, progress: screen.generating, preview: false,
                             fallback: nil, paused: paused, selection: screen.selection)
        } else if previewing {
            screenPanel.show(settings: prefs.screenOverlay, hints: [.screenExample], progress: false, preview: true,
                             fallback: nil)
        } else {
            screenPanel.hide()
        }
    }

    func refreshPanel() {
        guard let overlay else { return }
        if phase == .listening || rehearsing {
            var spoken = meeting?.hints.filter { $0.origin != .screen } ?? []
            if let current, spoken.last?.id != current.id { spoken.append(current) }
            overlay.show(settings: prefs.overlay, hints: spoken, progress: generating && current != nil,
                         preview: rehearsing, fallback: warning, paused: paused, listeningForCue: awaitingQuestion)
        } else if previewing {
            overlay.show(settings: prefs.overlay, hints: [.example, .followUp], progress: false, preview: true, fallback: nil)
        } else {
            overlay.hide()
        }
        refreshScreen()
    }

    func prepareIndex() async {
        preparingIndex = true
        search = await shelf.index(for: selected)
        preparingIndex = false
    }

    private func reset() {
        hidePreview()
        sequence = UUID()
        gate = QuestionGate()
        paused = false
        resetCue()
        if !display.connected { clearDisplay() }
        current = nil
        warning = nil
        firstWords = nil
        micLevel = 0
        remoteLevel = 0
        remotePartial = ""
        micPartial = ""
        heardMic = false
        heardRemote = false
        testLines = [:]
        echoActive = false
    }

    func start(test: Bool = false) {
        guard !locked else { return }
        if AccessSetup.needsMicrophoneRequest(prefs.microphone) {
            checkPermissions()
            return
        }
        reset()
        phase = .preparing
        section = .start
        Task {
            let useMic = prefs.microphone && AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
            if prefs.microphone && !useMic {
                warning = "Разрешите микрофон в настройках macOS. Пока слышен только собеседник."
            }
            if !test { await prepareIndex() }
            // TinyASR accepts only the first 600 characters. Keep the user's
            // brief before the file list and avoid joining thousands of names.
            let vocabulary = ([selected?.title ?? "", prefs.brief] +
                              (selected?.materials.prefix(80).map(\.name) ?? [])).joined(separator: " ")
            let emit = audioSink()
            do {
                let mic = useMic
                let audio = try await Task.detached(priority: .userInitiated) {
                    try AudioInput(mic: mic, vocabulary: vocabulary, emit: emit)
                }.value
                capture = audio
                if test { phase = .checking } else { beginMeeting() }
                activity = ProcessInfo.processInfo.beginActivity(
                    options: [.userInitiatedAllowingIdleSystemSleep], reason: "Распознавание разговора")
            } catch {
                phase = .idle
                notice = error.localizedDescription
                sequence = UUID()
            }
            if onFinish != nil { if active { stop() } else { finishQuit() } }
        }
    }

    func beginMeeting() {
        resetCue()
        meeting = Meeting(scenario: prefs.scenario, materials: selected?.title)
        phase = .listening
        display.listen()
        client.prepareTurn(model: prefs.answerModel)
        refreshPanel()
    }

    private func audioSink() -> (SpeechEvent) -> Void {
        let seq = sequence
        return { [weak self] event in
            DispatchQueue.main.async { if self?.sequence == seq { self?.receive(event) } }
        }
    }

    func togglePause(rewind: Bool = false) {
        guard phase == .listening else { return }
        sequence = UUID()
        paused.toggle()
        gate = QuestionGate()
        resetCue()
        micPartial = ""
        remotePartial = ""
        micLevel = 0
        remoteLevel = 0
        heardRemote = false
        heardMic = false
        if paused {
            cancelAnswer(reason: "Ответ прерван паузой.")
            current = nil
            capture?.pause()
            display.pause()
            screenExpiry?.cancel()
            slides.release(screen.pause())
            slides.pause()
        } else {
            capture?.resume(rewind: rewind, emit: audioSink())
            display.listen()
            client.prepareTurn(model: prefs.answerModel)
        }
        refreshPanel()
    }

    func receivePage(_ page: ScreenPage) {
        guard phase == .listening, !paused else { return }
        let previousKey = slides.current?.key
        let input = slides.update(page)
        if previousKey != slides.current?.key {
            screenExpiry?.cancel()
            if slides.previous != nil {
                screenExpiry = Task { [weak self] in
                    try? await Task.sleep(nanoseconds: 25_100_000_000)
                    if !Task.isCancelled { self?.slides.expire(at: Date()) }
                }
            }
        }
        screen.synchronize(slides.visible, input: input?.screen, at: page.captured)
    }

    private func clearDisplay() {
        screenExpiry?.cancel()
        screen.close()
        slides = ScreenMemory()
        for i in queue.indices { queue[i].screen = nil }
        if phase == .listening { refreshPanel() }
    }

    private func resetCue() {
        cueTimeout?.cancel()
        cue = ReadingCue(phrases: prefs.triggers)
        awaitingQuestion = false
    }

    private func showCue() {
        cueTimeout?.cancel()
        if !awaitingQuestion {
            awaitingQuestion = true
            refreshPanel()
        }
        cueTimeout = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            guard let self, !Task.isCancelled else { return }
            self.resetCue()
            self.refreshPanel()
        }
    }

    func testSignal() {
        guard phase == .checking else { return }
        testLines = [:]
        heardMic = false
        heardRemote = false
        if synthesizer == nil { synthesizer = AVSpeechSynthesizer() }
        synthesizer?.stopSpeaking(at: .immediate)
        let sample = AVSpeechUtterance(string: "Тест звука. Сколько времени займёт подключение команды?")
        sample.voice = AVSpeechSynthesisVoice(language: "ru-RU")
        sample.volume = 0.55
        synthesizer?.speak(sample)
    }

    func stop() {
        guard phase == .listening || phase == .checking else { return }
        if phase == .listening { display.pause(); display.close() }
        resetCue()
        screenExpiry?.cancel()
        phase = .finishing
        synthesizer?.stopSpeaking(at: .immediate)
        synthesizer = nil
        delayed?.cancel()
        cancelAnswer()
        queue = []
        overlay?.hide()
        screenPanel?.hide()
        let audio = capture
        capture = nil
        Task {
            await Task.detached(priority: .userInitiated) { audio?.stop() }.value
            // Flush main-queue callbacks that the decoder submitted while finishing.
            await withCheckedContinuation { c in DispatchQueue.main.async { c.resume() } }
            if let call = meeting, !call.empty {
                var final = call
                final.ended = Date()
                vault.write(final, file: final.path)
                history.insert(final, at: 0)
            }
            if let activity {
                ProcessInfo.processInfo.endActivity(activity)
                self.activity = nil
            }
            meeting = nil
            search = MaterialIndex()
            phase = .idle
            reset()
            if onFinish != nil { finishQuit() }
        }
    }

    func finishQuit() {
        if overlay != nil { OllamaSession.shared.stop() }
        display.close()
        cancelAnswer()
        screen.close()
        client.close()
        shelf.close()
        vault.drain()
        let reply = onFinish
        onFinish = nil
        reply?()
    }

    func receive(_ event: SpeechEvent) {
        guard !paused else { return }
        switch event {
        case .level(let who, let value):
            if who == .me {
                if !echoActive { echoActive = true }
                micLevel = value
                if value > 0.012 { heardMic = true }
            } else {
                remoteLevel = value
                if value > 0.012 { heardRemote = true }
            }
        case .partial(let who, let text):
            if who == .me {
                micPartial = text
                if phase == .listening, !text.isEmpty,
                   awaitingQuestion || cue.recognizes(text) {
                    if cue.deadline != nil { cue.extend() }
                    showCue()
                }
            } else {
                if remotePartial.isEmpty && !text.isEmpty && phase == .listening && !generating {
                    client.prepareTurn(model: prefs.answerModel)
                }
                remotePartial = text
            }
        case .issue(let message):
            warning = message
            refreshPanel()
        case .recovered(let lines):
            guard phase == .listening, !lines.isEmpty, meeting != nil else { return }
            let remote = lines.filter { $0.speaker == .other }
            meeting?.transcript.append(contentsOf: remote)
            persist()
            if var line = remote.first {
                line.text = remote.map(\.text).joined(separator: " ")
                if gate.accept(line, mode: .normal), let input = slides.spoken(line, origin: .rewind) {
                    enqueue(input)
                }
            }
        case .phrase(let line):
            if phase == .checking || (phase == .preparing && meeting == nil) {
                // Keep both channel results independently. Show even residual echo
                // during the test instead of hiding it with transcript matching.
                let previous = testLines[line.speaker, default: ""]
                testLines[line.speaker] = String((previous + " " + line.text).clean.suffix(210))
                return
            }
            guard meeting?.record(line) == true else { return }
            persist()
            guard phase == .listening else { return }
            if line.speaker == .me {
                let request = cue.receive(line, list: slides.hasList)
                if cue.deadline != nil { showCue() }
                else if awaitingQuestion {
                    cueTimeout?.cancel()
                    awaitingQuestion = false
                    refreshPanel()
                }
                if let request {
                    var spoken = line
                    spoken.text = request
                    if let input = slides.spoken(spoken, origin: .reading) { enqueue(input) }
                }
            } else if gate.accept(line, mode: prefs.sensitivity), let input = slides.spoken(line, origin: .remote) {
                enqueue(input)
            }
        }
    }

    private func persist() {
        guard let call = meeting, !call.empty else { return }
        vault.write(call, file: call.path)
    }

    private func enqueue(_ input: CallInput) {
        guard !paused else { return }
        let line = input.line
        if let item = input.screen?.selection, ScreenPage.isListCommand(line.text), screen.focus(item) {
            return
        }
        // Combine adjacent speech fragments while a response is in flight.
        // Never merge across a reply from the local speaker.
        if input.origin == .remote, queue.last?.origin == .remote, let prev = queue.last?.line,
            line.at.timeIntervalSince(prev.at) < 1.5,
            !prev.text.contains("?"), meeting?.transcript.dropLast().last?.speaker == .other,
            QuestionGate.words(prev.text) != QuestionGate.words(line.text) {
            queue[queue.count - 1].line.text += " " + line.text
        } else if input.origin != .remote, let index = queue.firstIndex(where: { !$0.explicit }) {
            queue.insert(input, at: index)
        } else {
            queue.append(input)
        }
        if !generating {
            delayed?.cancel()
            delayed = Task {
                // A new fragment must not delay an already queued question.
                if self.queue.first?.canStartImmediately == false {
                    try? await Task.sleep(nanoseconds: 140_000_000)
                }
                if !Task.isCancelled { next() }
            }
        }
    }

    func rehearse(_ question: String) {
        guard !locked, !question.clean.isEmpty else { return }
        reset()
        rehearsing = true
        let seq = sequence
        Task {
            await prepareIndex()
            guard rehearsing, sequence == seq else { return }
            queue = [CallInput(line: Utterance(speaker: .other, text: question.clean))]
            next()
        }
    }

    private func next() {
        guard !paused, !generating, phase == .listening || rehearsing, !queue.isEmpty else { return }
        let input = queue.removeFirst()
        let line = input.line
        let memory = ReplyContext(line: line, meeting: meeting,
                                  screenFocus: screen.selection.focus, refersToScreen: input.screen?.isReferenced == true)
        let passages = memory.passages(for: input.searchText, in: search)
        let prompt = Prompt(question: line.text, context: memory.dialogue, passages: passages, prefs: prefs,
                            memory: memory, origin: input.origin, screen: input.screen, rehearsal: rehearsing)
        let explicit = rehearsing || input.explicit
        var hint = Hint(question: input.screen?.selection ?? line.text, origin: input.origin)
        if explicit, memory.previous == nil, let excerpt = passages.first?.excerpt(for: input.searchText) {
            hint.body = excerpt.text
            hint.sources = ["Фрагмент · " + excerpt.source]
        }
        let original = hint
        // An ambiguous fragment may be a statement. Do not flash a draft
        // or a passage in the feed before the model confirms a response.
        current = explicit ? hint : nil
        firstWords = nil
        generating = true
        progressID = hint.id
        refreshPanel()
        let model = input.model(preferred: prefs.answerModel, choices: models)
        let fast = prefs.useFast && models.first(where: { $0.id == model })?.fastTier != nil
        let started = Date()
        responding = Task {
            var skip = false
            do {
                let raw = try await client.respond(prompt, model: model, fast: fast) { [weak self] part in
                    guard let self, self.progressID == original.id, let (text, sources) = prompt.parse(part) else {
                        return
                    }
                    if self.firstWords == nil { self.firstWords = Date().timeIntervalSince(started) }
                    if self.current == nil { self.current = original }
                    self.current?.body = text
                    self.current?.sources = sources
                    self.refreshPanel()
                }
                guard progressID == original.id else { return }
                if let (text, sources) = prompt.parse(raw, final: true) {
                    if current == nil { current = original }
                    current?.body = text
                    current?.sources = sources
                    current?.topic = memory.topicForAnswer(text, input: input, marked: prompt.continuesTopic(raw))
                } else {
                    skip = true
                    current =
                        rehearsing
                        ? Hint(question: line.text, body: "Модель не нашла вопроса. Попробуйте другую формулировку.")
                        : nil
                }
            } catch {
                guard progressID == original.id, !Task.isCancelled else { return }
                if current == nil { current = original }
                if current?.body.isEmpty != false { current?.body = "Не удалось получить подсказку." }
                current?.problem = error.localizedDescription
            }
            generating = false
            if !skip, let final = current, meeting != nil {
                meeting?.hints.append(final)
                persist()
            }
            refreshPanel()
            responding = nil
            if !queue.isEmpty {
                next()
            } else if phase == .listening {
                if current?.problem == nil { client.prepareTurn(model: prefs.answerModel) }
            }
        }
    }

    private func cancelAnswer(reason: String = "Сеанс остановлен до завершения ответа.") {
        progressID = UUID()
        delayed?.cancel()
        responding?.cancel()
        responding = nil
        client.cancel()
        if generating, var hint = current, !hint.body.isEmpty, meeting != nil {
            hint.problem = reason
            meeting?.hints.append(hint)
        }
        generating = false
        queue = []
    }
}
