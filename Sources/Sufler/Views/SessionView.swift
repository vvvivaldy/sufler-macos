import SwiftUI

struct SessionView: View {
    @ObservedObject var store: SessionStore
    @State private var testSheet = false
    @State private var submittedQuestion: String?
    @State private var editingPhrases = false
    @State private var question = ""
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 19) {
                if store.active { LiveView(store: store) } else { setup }
            }.page()
        }.sheet(isPresented: $editingPhrases) {
            ReadingCueEditor(phrases: $store.prefs.triggers)
        }.sheet(isPresented: $testSheet, onDismiss: {
            // Complete the sheet transition before changing focus and showing the overlay.
            guard let submittedQuestion else { return }
            self.submittedQuestion = nil
            store.rehearse(submittedQuestion)
        }) {
            RehearsalSheet(provider: store.prefs.providerName, question: $question) { submittedQuestion = $0 }
        }
    }

    @ViewBuilder private var setup: some View {
        Heading("Новый сеанс", "Выберите контекст перед звонком") {
            Button {
                store.start()
            } label: {
                Label("Начать сеанс", systemImage: "play.fill")
            }
            .buttonStyle(ActionStyle(featured: true))
            .disabled(store.locked || (!store.connected && store.selected?.materials.isEmpty != false))
        }
        if let message = store.connectionError {
            HStack {
                Note(text: message, icon: "exclamationmark.triangle")
                Spacer()
                Button("Подключение") { store.section = .connection }.buttonStyle(ActionStyle(dense: true))
            }
        }
        ZStack {
            Backdrop()
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text(store.rehearsing ? "Пробный ответ" : "Так выглядит подсказка")
                        .foregroundStyle(.white).font(.system(size: 14, weight: .semibold))
                    Spacer()
                    Button {
                        if store.rehearsing { store.hidePreview() } else { store.section = .panel }
                    } label: {
                        Label(
                            store.rehearsing ? "Завершить" : "Настроить окно",
                            systemImage: store.rehearsing ? "xmark" : "slider.horizontal.3"
                        )
                        .font(.system(size: 12, weight: .medium)).padding(.horizontal, 11).frame(height: 28)
                        .foregroundStyle(.white).background(.white.opacity(0.13), in: Capsule())
                    }.buttonStyle(.plain)
                }
                PromptCard(
                    settings: store.prefs.overlay, hint: store.rehearsing ? store.current : .example,
                    progress: store.generating, preview: !store.rehearsing, compact: true
                )
                .frame(maxWidth: 580).frame(maxWidth: .infinity)
                .shadow(color: .black.opacity(0.16), radius: 12, y: 6)
                .padding(.bottom, 5)
            }.padding(19)
        }.clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        Tile {
            ScreenChoice(display: store.display, voice: store.prefs.microphone, phrases: store.prefs.triggers) {
                editingPhrases = true
            }.disabled(store.rehearsing || store.importing || store.showingPermissions)
            Divider()
            HStack {
                RowLabel("person.2", "Сценарий")
                Spacer()
                Picker("Сценарий", selection: $store.prefs.scenario) {
                    ForEach(Scenario.allCases) { choice in Label(choice.title, systemImage: choice.symbol).tag(choice) }
                }.labelsHidden().frame(width: 250)
            }
            HStack {
                RowLabel("folder", "Подборка")
                Spacer()
                Button {
                    store.section = .materials
                } label: {
                    Image(systemName: "plus").fontWeight(.semibold)
                }
                .help("Добавить материалы")
                Picker("Подборка", selection: $store.prefs.setID) {
                    Text("Без материалов").tag(UUID?.none)
                    ForEach(store.boxes) { box in Text("\(box.title) (\(box.materials.count))").tag(Optional(box.id)) }
                }.labelsHidden().frame(width: 250)
            }
            TextField(
                store.prefs.scenario == .custom
                    ? "Опишите роль, цель и желаемую форму ответа"
                    : "Моя роль, тема или цель разговора (необязательно)", text: $store.prefs.brief, axis: .vertical
            )
            .textFieldStyle(.roundedBorder).lineLimit(1...4)
            .onChange(of: store.prefs.brief) { _, value in
                if value.count > 1500 { store.prefs.brief = String(value.prefix(1500)) }
            }
            Divider()
            HStack(spacing: 18) {
                Toggle("Учитывать мой микрофон", isOn: $store.prefs.microphone).help(
                    "Микрофон Суфлёра работает даже при выключенном микрофоне в приложении звонка.")
                    .onChange(of: store.prefs.microphone) { _, enabled in
                        if AccessSetup.needsMicrophoneRequest(enabled) { store.checkPermissions() }
                    }
                Spacer()
                if store.prefs.external == nil {
                    Toggle(isOn: $store.prefs.fast) { Label("Fast", systemImage: "bolt.fill") }
                        .disabled(store.selectedModel?.fastTier == nil)
                        .help("Ускоренная генерация может расходовать больше квоты ChatGPT.")
                }
            }.toggleStyle(.switch).controlSize(.small)
        }.disabled(store.rehearsing || store.importing || store.preparingIndex || store.showingPermissions)
        HStack(spacing: 10) {
            Button {
                store.start(test: true)
            } label: {
                Label("Проверить звук", systemImage: "waveform")
            }
            .buttonStyle(ActionStyle()).disabled(store.locked)
            Button {
                if question.isEmpty {
                    question =
                        store.selected == nil
                        ? "В чём разница между аргументом и примером?" : "Какие основные условия стоит обсудить?"
                }
                testSheet = true
            } label: {
                Label("Проверить ответ", systemImage: "text.bubble")
            }
            .buttonStyle(ActionStyle()).disabled(store.locked || !store.connected)
            Spacer()
            if let elapsed = store.firstWords, store.rehearsing {
                Text("Первые слова за \(elapsed, specifier:"%.1f") с").font(.caption).foregroundStyle(.secondary)
            }
        }
        Note(
            text: store.prefs.useFast
                ? "Fast может быстрее расходовать квоту. Текст и фрагменты материалов передаются в ChatGPT. Предупредите участников о расшифровке."
                : "Речь распознаётся на Mac. Текст и фрагменты материалов передаются в \(store.prefs.providerName). Предупредите участников о расшифровке.",
            icon: "lock")
    }
}

/// Read the binding in the sheet itself so the button validates the same
/// initial value as the field, even when both are set in one UI update.
private struct RehearsalSheet: View {
    let provider: String
    @Binding var question: String
    let submit: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 17) {
            Text("Проверить ответ").font(.title2.bold())
            Text(
                "Отправьте пробный вопрос в \(provider) с текущим сценарием и материалами. Микрофон не включится, в истории ничего не появится."
            )
            .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            TextField("Ваш вопрос", text: $question, axis: .vertical).textFieldStyle(.roundedBorder).lineLimit(
                2...5)
            HStack {
                Spacer()
                Button("Отмена", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Получить подсказку") {
                    submit(question)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction).disabled(question.clean.isEmpty)
            }
        }.padding(24).frame(width: 460)
    }
}

private struct LiveView: View {
    @ObservedObject var store: SessionStore
    var checking: Bool { store.phase == .checking }
    var body: some View {
        if store.phase == .preparing || store.phase == .finishing {
            ProgressView(store.phase == .preparing ? "Подключаю звук…" : "Завершаю распознавание…")
                .frame(maxWidth: .infinity, minHeight: 380)
        } else {
            Heading(
                checking ? "Проверка звука" : store.paused ? "На паузе" : "Сеанс идёт",
                checking ? "Без запросов к ИИ и сохранения истории" : store.prefs.scenario.title
            ) {
                if let time = store.meeting?.started {
                    Text(time, style: .timer).font(.title3.monospacedDigit()).frame(width: 80)
                }
                if !checking {
                    Button { store.togglePause() } label: {
                        Label(store.paused ? "Продолжить" : "Пауза", systemImage: store.paused ? "play.fill" : "pause.fill")
                    }.buttonStyle(ActionStyle(featured: store.paused))
                }
                Button {
                    store.stop()
                } label: {
                    Label(checking ? "Завершить тест" : "Завершить", systemImage: "stop.fill")
                }
                .buttonStyle(ActionStyle(featured: true, destructive: true))
            }
            if let warning = store.warning { Note(text: warning, icon: "exclamationmark.triangle") }
            if store.paused {
                Tile {
                    RowLabel("pause.circle", "Подсказки, распознавание и история на паузе",
                             "«Продолжить» начнёт слушать с этого момента. Если вы пропустили вопрос, верните до 8 с звука приложений из памяти Mac.")
                    Button("Продолжить с последними 8 с") { store.togglePause(rewind: true) }
                        .buttonStyle(ActionStyle(dense: true))
                }
            } else {
                Tile {
                    if !checking {
                        ScreenChoice(display: store.display, voice: store.prefs.microphone, phrases: store.prefs.triggers)
                        Divider()
                    }
                    if store.echoActive {
                        Label("Эхоподавление включено", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(Color.sea).font(.system(size: 12, weight: .semibold))
                    }
                    Meter(
                        title: "Собеседник", level: store.remoteLevel, heard: store.heardRemote,
                        partial: store.remotePartial, result: checking ? (store.testLines[.other] ?? "") : nil)
                    if store.prefs.microphone {
                        Divider()
                        Meter(
                            title: "Микрофон", level: store.micLevel, heard: store.heardMic, partial: store.micPartial,
                            result: checking ? (store.testLines[.me] ?? "") : nil)
                    }
                }
            }
            if checking {
                Tile {
                    RowLabel(
                        "speaker.wave.2", "Воспроизведите речь на Mac",
                        "Нажмите кнопку и помолчите. Текст должен появиться только в строке «Собеседник».")
                    Button("Произнести тестовую фразу") { store.testSignal() }.buttonStyle(ActionStyle(featured: true))
                    if store.prefs.microphone {
                        RowLabel(
                            "mic", "Скажите несколько слов",
                            "В строке «Микрофон» должна появиться ваша фраза. Можно говорить одновременно с тестовым голосом."
                        )
                    }
                    if let mic = store.testLines[.me], let remote = store.testLines[.other],
                        QuestionGate.echo(mic, previous: [Utterance(speaker: .other, text: remote)], at: Date())
                    {
                        Note(
                            text: "Оба канала распознали похожий текст. Убавьте громкость динамиков и повторите тест.",
                            icon: "exclamationmark.triangle")
                    }
                }
                Note(
                    text:
                        "Индикатор может реагировать на шум. Ориентируйтесь на текст в каждой строке. Если звука нет, проверьте разрешения в разделе «Подключение»."
                )
            } else {
                Tile {
                    RowLabel("text.alignleft", "Последние реплики")
                    if let call = store.meeting, !call.transcript.isEmpty {
                        ForEach(call.transcript.suffix(7).reversed()) { line in SpeechLine(line: line) }
                    } else {
                        Text(store.paused ? "Пока нет записанных реплик." : "Жду речь. Подсказки появятся автоматически.")
                            .foregroundStyle(.secondary)
                    }
                }
                let hints = store.sessionHints
                if !hints.isEmpty {
                    HStack {
                        RowLabel("text.bubble", "Подсказки")
                        Spacer()
                        Text("\(hints.count)").foregroundStyle(.secondary)
                    }
                    LazyVStack(spacing: 12) {
                        ForEach(hints.reversed()) { hint in
                            let fromScreen = hint.origin == .screen
                            let writing = fromScreen ? store.screen.drafts.contains { $0.id == hint.id }
                                : store.generating && hint.id == store.current?.id
                            PromptCard(settings: fromScreen ? store.prefs.screenOverlay : store.prefs.overlay,
                                       hint: hint, progress: writing, compact: true)
                                .textSelection(.enabled)
                        }
                    }
                }
                Note(
                    text:
                        "Можно свернуть окно. Для остановки откройте меню Суфлёра в строке меню macOS. При демонстрации всего экрана подсказки могут быть видны."
                )
            }
        }
    }
}

private struct Meter: View {
    let title: String
    let level: Double
    let heard: Bool
    let partial: String
    let result: String?
    var body: some View {
        HStack(spacing: 14) {
            StatusDot(color: (result.map { !$0.isEmpty } ?? heard) ? .green : .secondary)
            Text(title).fontWeight(.medium).frame(width: 106, alignment: .leading)
            ProgressView(value: min(1, level * 2)).frame(width: 110)
            if let result {
                let text = partial.isEmpty ? result : partial
                Text(text.isEmpty ? "Речь пока не распознана" : text)
                    .foregroundStyle(text.isEmpty ? Color.secondary : Color.primary)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            } else {
                Text(partial.isEmpty ? (heard ? "Звук поступал" : "Пока тихо") : partial).foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }.frame(minHeight: 30)
    }
}

struct SpeechLine: View {
    let line: Utterance
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(line.at, format: .dateTime.hour().minute().second()).font(.caption.monospacedDigit()).foregroundStyle(
                .secondary)
            Text(line.speaker.title).font(.system(size: 12, weight: .semibold)).foregroundStyle(
                line.speaker == .me ? .secondary : Color.sea)
            Text(line.text).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            if let original = line.originalText {
                Image(systemName: "text.badge.checkmark").foregroundStyle(.secondary)
                    .help("Распознано до исправления окончания — «\(original)»")
                    .accessibilityLabel("До исправления окончания — \(original)")
            }
        }
    }
}
