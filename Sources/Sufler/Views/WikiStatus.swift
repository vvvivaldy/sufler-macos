import SwiftUI

struct WikiStatus: View {
    @ObservedObject var store: SessionStore
    @ObservedObject var shelf: MaterialShelf
    let box: CollectionBox
    @State private var browse = false

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "books.vertical").font(.title2).foregroundStyle(Color.sea)
            if let state = shelf.snapshot {
                VStack(alignment: .leading, spacing: 5) {
                    Text(title(state)).font(.system(size: 14, weight: .semibold))
                    Text(detail(state)).font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                if shelf.compiling {
                    ProgressView().controlSize(.small)
                    Button("Остановить") { shelf.stop() }.buttonStyle(ActionStyle(dense: true))
                } else {
                    if !state.book.notes.isEmpty {
                        Button("Открыть") { browse = true }
                            .buttonStyle(ActionStyle(featured: state.ready, dense: true))
                    }
                    if !state.ready && state.error == nil {
                        Button(state.book.notes.isEmpty ? "Собрать вики" : "Дополнить") {
                            shelf.build(model: store.prefs.answerModel, destination: store.client.destination)
                        }.buttonStyle(ActionStyle(featured: true, dense: true))
                            .disabled(!store.connected || store.busyConnecting)
                    }
                }
            } else {
                ProgressView().controlSize(.small)
                Text("Готовлю локальный поиск…").font(.callout)
                Spacer()
            }
        }
        .padding(14).background(.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 13))
        .sheet(isPresented: $browse) {
            if let state = shelf.snapshot {
                WikiReader(book: state.book, library: state.library, vault: store.vault, boxID: box.id)
            }
        }
    }

    private func title(_ state: MaterialShelf.Snapshot) -> String {
        if let status = shelf.progress { return status }
        if state.book.notes.isEmpty { return "Вики для поиска по смыслу" }
        if state.ready { return "Вики готова · \(pageCount(state.book.notes.count))" }
        return "Вики · собрано \(state.book.notes.count) из \(state.library.parts.count)"
    }

    private func pageCount(_ n: Int) -> String {
        let form =
            (11...14).contains(n % 100)
            ? "страниц" : (n % 10 == 1 ? "страница" : ((2...4).contains(n % 10) ? "страницы" : "страниц"))
        return "\(n) \(form)"
    }

    private func detail(_ state: MaterialShelf.Snapshot) -> String {
        if shelf.compiling { return "Сеанс можно начать сейчас. Сборка остановится, готовые страницы сохранятся." }
        if let error = state.error { return error }
        if state.ready { return "Работает автоматически. В подсказках будут указаны исходные документы." }
        if !store.connected { return "Поиск по тексту работает. Для сборки вики выберите сервис." }
        let count = state.batches
        let unit =
            (11...14).contains(count % 100)
            ? "запросов" : (count % 10 == 1 ? "запрос" : ((2...4).contains(count % 10) ? "запроса" : "запросов"))
        let info =
            state.batches > 0
            ? "\(store.prefs.providerName) получит полный текст новых и изменённых материалов. На чтение уйдёт \(count) \(unit), на сводки — дополнительные."
            : "\(store.prefs.providerName) сопоставит готовые страницы и проверит расхождения."
        if let message = shelf.report { return message + " " + info }
        return info
    }
}

struct WikiReader: View {
    @Environment(\.dismiss) private var dismiss
    let vault: Vault
    let boxID: UUID
    let topics: [String]
    let notes: [String: [WikiBook.Note]]
    let comparisons: [String: [WikiBook.Synthesis]]
    let sources: [String: MaterialLibrary.Part]
    @State private var selected: String?
    @State private var filter = ""

    init(book: WikiBook, library: MaterialLibrary, vault: Vault, boxID: UUID) {
        self.vault = vault
        self.boxID = boxID
        notes = Dictionary(
            grouping: book.notes.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending },
            by: \.topicKey)
        topics = notes.keys.sorted()
        sources = Dictionary(uniqueKeysWithValues: library.parts.map { ($0.id, $0) })
        let groups = Dictionary(grouping: book.groups, by: { $0.topic.normalized.compactSpaces })
        comparisons = groups.mapValues { items in items.compactMap { book.syntheses[$0.id] } }
    }

    var body: some View {
        let term = filter.clean
        let visible =
            term.isEmpty
            ? topics
            : topics.filter { key in
                notes[key]?.contains {
                    $0.words.localizedCaseInsensitiveContains(term) || $0.name.localizedCaseInsensitiveContains(term)
                } == true
            }
        let key = selected.flatMap { visible.contains($0) ? $0 : nil } ?? visible.first
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Вики подборки", systemImage: "books.vertical").font(.title2.bold())
                Spacer()
                Button("Файлы Markdown") {
                    Task {
                        await Task.detached { [vault] in vault.drain() }.value
                        NSWorkspace.shared.activateFileViewerSelecting([
                            vault.wikiFolder(boxID).appendingPathComponent("index.md")
                        ])
                    }
                }.buttonStyle(ActionStyle(dense: true))
                Button("Готово") { dismiss() }.buttonStyle(ActionStyle(featured: true, dense: true))
                    .keyboardShortcut(.cancelAction)
            }
            TextField("Найти тему, понятие или источник", text: $filter).textFieldStyle(.roundedBorder)
            Divider()
            HStack(alignment: .top, spacing: 16) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 3) {
                        ForEach(visible, id: \.self) { item in
                            Button {
                                selected = item
                            } label: {
                                Text(notes[item]?.first?.topic ?? item).fontWeight(item == key ? .semibold : .regular)
                                    .multilineTextAlignment(.leading).padding(10)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(
                                        item == key ? Color.sea.opacity(0.13) : Color.clear,
                                        in: RoundedRectangle(cornerRadius: 9)
                                    )
                                    .contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    }
                }.frame(width: 210)
                Divider()
                if let key {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 14) {
                            Text(notes[key]?.first?.topic ?? key).font(.title3.bold())
                            ForEach(comparisons[key] ?? [], id: \.members) { summary in
                                Text(summary.summary)
                                if !summary.conflict.isEmpty {
                                    Label(summary.conflict, systemImage: "exclamationmark.triangle")
                                        .foregroundStyle(.orange)
                                }
                            }
                            ForEach(notes[key] ?? [], id: \.id) { note in
                                Divider()
                                Text(note.title).font(.headline)
                                Text(note.summary)
                                if let part = sources[note.id], part.sections.indices.contains(note.anchor) {
                                    DisclosureGroup(part.name + " · фрагмент \(part.start + note.anchor + 1)") {
                                        Text(part.sections[note.anchor]).frame(maxWidth: .infinity, alignment: .leading)
                                            .padding(10).background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
                                    }.foregroundStyle(Color.sea)
                                }
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled).padding(.trailing, 10)
                    }.id(key)
                } else {
                    Text("Совпадений нет").foregroundStyle(.secondary)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            Text("Сводки подготовлены ИИ. Нажмите на название файла, чтобы свериться с оригиналом.")
                .font(.caption).foregroundStyle(.secondary)
        }.padding(22).frame(width: 780, height: 515)
            .background(Color(nsColor: .windowBackgroundColor))
    }
}
