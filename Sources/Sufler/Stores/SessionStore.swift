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
            if prefs.overlay != oldValue.overlay { refreshPanel() }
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
    @Published var importing = false
    @Published var showingPermissions = false
    private var launched = false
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
    private var slides = ScreenMemory()
    private var cue = ReadingCue()
    private var cueTimeout: Task<Void, Never>?
    private var screenExpiry: Task<Void, Never>?
    let vault: Vault
    private var canSavePrefs = true
    let client = CodexClient()
    private var capture: AudioInput?
    private var synthesizer: AVSpeechSynthesizer?
    private var sequence = UUID()
    private var gate = QuestionGate()
    private var search = MaterialIndex()
    private var delayed: Task<Void, Never>?
    private var responding: Task<Void, Never>?
    private var queue: [CallInput] = []
    private var activeOrigin: QuestionOrigin?
    private var progressID = UUID()
    private var activity: NSObjectProtocol?
    private let overlay: OverlayController?
    var onFinish: (() -> Void)?

    init(vault: Vault = Vault(), present: Bool = true) {
        self.vault = vault
        self.overlay = present ? OverlayController() : nil
        vault.report = { [weak self] text in DispatchQueue.main.async { self?.notice = text } }
        overlay?.onClose = { [weak self] in self?.hidePreview() }
        overlay?.onPause = { [weak self] in self?.togglePause(rewind: $0) }
        display.onPage = { [weak self] in self?.receivePage($0) }
        display.onSelecting = { [weak self] in self?.choosingScreen = $0 }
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
        do {
            boxes = try vault.readMany(CollectionBox.self, folder: "Materials").sorted {
                $0.title.localizedStandardCompare($1.title) == .orderedAscending
            }
            history = try vault.readMany(Meeting.self, folder: "Meetings").sorted { $0.started > $1.started }
            if prefs.setID != nil && selected == nil { prefs.setID = nil }
        } catch { notice = "Не удалось открыть хранилище. \(error.localizedDescription)" }
    }

    var selected: CollectionBox? { boxes.first { $0.id == prefs.setID } }
    var selectedModel: ModelChoice? { models.first { $0.id == prefs.model } }
    var active: Bool { phase != .idle }
    var locked: Bool { active || rehearsing || importing || preparingIndex || showingPermissions || choosingScreen }
    var connected: Bool { selectedModel != nil && connectionError == nil }
    var watching: Bool { active || rehearsing || previewing }

    func launch() async {
        guard !launched else { return }
        launched = true
        if AccessSetup.requiresCheck(microphone: prefs.microphone) {
            showingPermissions = true
        } else {
            await connect()
            if connected { client.prepareTurn(model: prefs.model) }
        }
    }

    func checkPermissions() {
        guard !locked, !busyConnecting else { return }
        hidePreview()
        showingPermissions = true
    }

    func connect(force: Bool = false) async {
        guard !busyConnecting else { return }
        busyConnecting = true
        connectionError = nil
        defer { busyConnecting = false }
        if force {
            client.close()
            models = []
        }
        do {
            let list = try await client.connect()
            models = list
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
        change(&boxes[i])
        vault.write(boxes[i], file: boxes[i].path)
    }

    func importFiles(_ urls: [URL], into id: UUID) {
        guard !importing, !urls.isEmpty else { return }
        importing = true
        Task {
            let output = await Task.detached(priority: .userInitiated) { () -> ([Material], [String]) in
                var files: [Material] = []
                var errors: [String] = []
                for url in urls {
                    do { files.append(try DocumentReader.read(url)) } catch {
                        errors.append(url.lastPathComponent + " — " + error.localizedDescription)
                    }
                }
                return (files, errors)
            }.value
            updateCollection(id) { box in
                for file in output.0
                where !box.materials.contains(where: { $0.name == file.name && $0.text == file.text }) {
                    box.materials.append(file)
                }
            }
            importing = false
            if !output.1.isEmpty { notice = output.1.joined(separator: "\n") }
        }
    }

    func removeCollection(_ box: CollectionBox) {
        do {
            try vault.delete(box.path)
            boxes.removeAll { $0.id == box.id }
            if prefs.setID == box.id { prefs.setID = nil }
        } catch { notice = error.localizedDescription }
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
    }

    var sessionHints: [Hint] {
        var items = meeting?.hints ?? []
        if let current, items.last?.id != current.id { items.append(current) }
        return items
    }

    func refreshPanel() {
        guard let overlay else { return }
        if phase == .listening || rehearsing {
            overlay.show(
                settings: prefs.overlay, hints: sessionHints, progress: generating && current != nil, preview: rehearsing,
                fallback: warning, paused: paused, listeningForCue: awaitingQuestion, hasList: slides.hasList)
        } else if previewing {
            overlay.show(settings: prefs.overlay, hints: [.example, .followUp], progress: false, preview: true, fallback: nil)
        } else {
            overlay.hide()
        }
    }

    func prepareIndex() async {
        let files = selected?.materials ?? []
        preparingIndex = true
        search = await Task.detached(priority: .userInitiated) { MaterialIndex(files) }.value
        preparingIndex = false
    }

    private func reset() {
        hidePreview()
        sequence = UUID()
        gate = QuestionGate()
        paused = false
        resetCue()
        clearDisplay()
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
            let vocabulary = ([selected?.title ?? ""] + (selected?.materials.map(\.name) ?? []) + [prefs.brief]).joined(
                separator: " ")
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
        meeting = Meeting(scenario: prefs.scenario, materials: selected?.title)
        phase = .listening
        display.listen()
        client.prepareTurn(model: prefs.model)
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
            slides.pause()
        } else {
            capture?.resume(rewind: rewind, emit: audioSink())
            display.listen()
            client.prepareTurn(model: prefs.model)
        }
        refreshPanel()
    }

    func receivePage(_ page: ScreenPage) {
        guard phase == .listening, !paused else { return }
        let previousKey = slides.current?.key
        let input = slides.update(page)
        if previousKey != page.key {
            queue.removeAll { $0.origin == .screen }
            screenExpiry?.cancel()
            if slides.previous != nil {
                screenExpiry = Task { [weak self] in
                    try? await Task.sleep(nanoseconds: 25_100_000_000)
                    if !Task.isCancelled { self?.slides.expire(at: Date()) }
                }
            }
            refreshPanel()
        }
        if let input {
            // A stable replacement slide can arrive before a single token of
            // the old task. Don't leave the new question behind a stale one.
            if generating, activeOrigin == .screen, firstWords == nil {
                cancelAnswer(reason: "На экране новое задание.", keepQueue: true)
                current = nil
            }
            enqueue(input)
        }
    }

    private func clearDisplay() {
        screenExpiry?.cancel()
        slides = ScreenMemory()
        queue.removeAll { $0.origin == .screen }
        for i in queue.indices { queue[i].screen = nil }
        if phase == .listening { refreshPanel() }
    }

    private func resetCue() {
        cueTimeout?.cancel()
        cue = ReadingCue()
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
        display.close()
        cancelAnswer()
        client.close()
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
                   awaitingQuestion || ReadingCue.remainder(text) != nil {
                    if cue.deadline != nil { cue.extend() }
                    showCue()
                }
            } else {
                if remotePartial.isEmpty && !text.isEmpty && phase == .listening && !generating {
                    client.prepareTurn(model: prefs.model)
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
            guard meeting != nil else { return }
            if line.speaker == .me, QuestionGate.echo(line.text, previous: meeting?.transcript ?? [], at: line.at) {
                return
            }
            meeting?.transcript.append(line)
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
        let memory = ReplyContext(line: line, meeting: meeting)
        let passages = memory.passages(for: input.searchText, in: search)
        let prompt = Prompt(question: line.text, context: memory.dialogue, passages: passages, prefs: prefs,
                            memory: memory, origin: input.origin, screen: input.screen)
        let explicit = rehearsing || input.explicit
        var hint = Hint(question: input.screen?.selection ?? line.text, origin: input.origin)
        if explicit, memory.previous == nil, let hit = passages.first, hit.relevant {
            let compact = hit.text.compactSpaces
            hint.body = String(compact.prefix(210)) + (compact.count > 210 ? "…" : "")
            hint.sources = ["Фрагмент · " + hit.source]
        }
        let original = hint
        // An ambiguous fragment may be a statement. Do not flash a draft
        // or a passage in the feed before the model confirms a response.
        current = explicit ? hint : nil
        firstWords = nil
        generating = true
        activeOrigin = input.origin
        progressID = hint.id
        refreshPanel()
        let model = input.model(preferred: prefs.model, choices: models)
        let fast = prefs.fast && models.first(where: { $0.id == model })?.fastTier != nil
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
            if activeOrigin == .screen && (skip || current?.problem != nil) { slides.allowSpokenRetry() }
            activeOrigin = nil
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
                if current?.problem == nil { client.prepareTurn(model: prefs.model) }
            }
        }
    }

    private func cancelAnswer(reason: String = "Сеанс остановлен до завершения ответа.", keepQueue: Bool = false) {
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
        activeOrigin = nil
        if !keepQueue { queue = [] }
    }
}
