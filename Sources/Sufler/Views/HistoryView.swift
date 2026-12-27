import SwiftUI
import UniformTypeIdentifiers

struct HistoryView: View {
    @ObservedObject var store: SessionStore
    @State private var selected: UUID?
    @State private var filter = ""
    @State private var delete = false
    @State private var hintsOnly = false
    var filtered: [Meeting] {
        let term = filter.clean.normalized
        if term.isEmpty { return store.history }
        return store.history.filter { call in
            call.scenario.title.normalized.contains(term) || call.materials?.normalized.contains(term) == true
                || call.transcript.contains { $0.text.normalized.contains(term) }
                || call.hints.contains { $0.body.normalized.contains(term) || $0.question.normalized.contains(term) }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if let id = selected, let call = store.history.first(where: { $0.id == id }) {
                HStack {
                    Button {
                        selected = nil
                    } label: {
                        Label("Все сеансы", systemImage: "chevron.left")
                    }.buttonStyle(ActionStyle(dense: true))
                    Spacer()
                    Button {
                        export(call)
                    } label: {
                        Label("Экспорт", systemImage: "square.and.arrow.up")
                    }.buttonStyle(ActionStyle(dense: true))
                    Button {
                        delete = true
                    } label: {
                        Image(systemName: "trash")
                    }.buttonStyle(ActionStyle(destructive: true, dense: true))
                }
                Heading(
                    call.scenario.title,
                    call.started.formatted(date: .long, time: .shortened) + (call.materials.map { "  ·  " + $0 } ?? "")
                ) {
                    Picker("Фильтр", selection: $hintsOnly) {
                        Text("Всё").tag(false)
                        Text("Подсказки (\(call.hints.count))").tag(true)
                    }.pickerStyle(.segmented).labelsHidden().fixedSize()
                }
                ScrollView {
                    let entries = (call.transcript.map { Entry.line($0) } + call.hints.map { Entry.hint($0) }).sorted {
                        $0.date < $1.date
                    }
                    LazyVStack(alignment: .leading, spacing: 15) {
                        if hintsOnly && call.hints.isEmpty {
                            Empty(
                                icon: "text.bubble", title: "Подсказок нет",
                                details: "В этом сеансе сохранилась только расшифровка.")
                        }
                        ForEach(entries) { item in
                            switch item {
                            case .line(let line): if !hintsOnly { SpeechLine(line: line) }
                            case .hint(let hint):
                                PromptCard(settings: OverlaySettings(), hint: hint, compact: true).textSelection(
                                    .enabled)
                            }
                        }
                    }.padding(.trailing, 8)
                }
                .alert("Удалить этот сеанс?", isPresented: $delete) {
                    Button("Отмена", role: .cancel) {}
                    Button("Удалить", role: .destructive) {
                        store.removeMeeting(call)
                        selected = nil
                    }
                } message: {
                    Text("Локальная расшифровка и подсказки будут удалены.")
                }
            } else {
                Heading("История", "Расшифровки и подсказки на этом Mac") {
                    Button {
                        NSWorkspace.shared.open(store.vault.root.appendingPathComponent("Meetings"))
                    } label: {
                        Label("В Finder", systemImage: "folder")
                    }.buttonStyle(ActionStyle(dense: true))
                }
                if store.history.isEmpty {
                    Spacer()
                    Empty(
                        icon: "clock.arrow.circlepath", title: "Здесь появятся сеансы",
                        details:
                            "Завершите разговор, чтобы перечитать реплики и подсказки или выгрузить их в Markdown. Аудио не сохраняется."
                    )
                    Spacer()
                } else {
                    TextField("Поиск по тексту, сценарию и материалам", text: $filter).textFieldStyle(.roundedBorder)
                    ScrollView {
                        LazyVStack(spacing: 10) {
                            if filtered.isEmpty { Text("Ничего не найдено").foregroundStyle(.secondary) }
                            ForEach(filtered) { call in
                                Button {
                                    selected = call.id
                                    hintsOnly = false
                                } label: {
                                    Tile {
                                        HStack {
                                            Text(call.started, format: .dateTime.day().month().year().hour().minute())
                                                .font(.callout).foregroundStyle(.secondary)
                                            Text(call.scenario.title).foregroundStyle(Color.sea)
                                            Spacer()
                                            Text("Подсказок: \(call.hints.count)").font(.caption)
                                            Image(systemName: "chevron.right").foregroundStyle(.secondary)
                                        }
                                        Text(call.title).font(.headline).lineLimit(2).multilineTextAlignment(.leading)
                                    }
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
        }.page()
    }
    private func export(_ call: Meeting) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue =
            "Суфлёр-" + call.started.ISO8601Format().replacingOccurrences(of: ":", with: "-") + ".md"
        if panel.runModal() == .OK, let url = panel.url {
            do { try call.exported.write(to: url, atomically: true, encoding: .utf8) } catch {
                store.notice = error.localizedDescription
            }
        }
    }

    private enum Entry: Identifiable {
        case line(Utterance)
        case hint(Hint)
        var date: Date {
            switch self {
            case .line(let l): l.at
            case .hint(let h): h.at
            }
        }
        var id: UUID {
            switch self {
            case .line(let l): l.id
            case .hint(let h): h.id
            }
        }
    }
}
