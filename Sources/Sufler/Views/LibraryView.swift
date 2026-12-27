import SwiftUI
import UniformTypeIdentifiers

private enum Edit: Identifiable {
    case newBox
    case rename(CollectionBox)
    case note(UUID, Material?)
    var id: String {
        switch self {
        case .newBox: "new"
        case .rename(let b): b.id.uuidString
        case .note(let id, _): "note" + id.uuidString
        }
    }
}

struct LibraryView: View {
    @ObservedObject var store: SessionStore
    @State private var edit: Edit?
    @State private var remove: String?
    @State private var toDelete: Material?
    @State private var targeted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 19) {
            Heading("Материалы", "Суфлёр сначала ищет ответ в выбранной подборке") {
                Button {
                    edit = .newBox
                } label: {
                    Label("Новая подборка", systemImage: "plus")
                }
                .buttonStyle(ActionStyle(featured: true))
            }
            if store.boxes.isEmpty {
                Spacer()
                Empty(
                    icon: "folder.badge.plus", title: "Создайте первую подборку",
                    details:
                        "Например, «Тарифы», «Резюме» или «Философия». Добавьте файлы и заметки, затем выберите подборку перед звонком."
                )
                Spacer()
            } else {
                HStack {
                    Picker("Подборка", selection: $store.prefs.setID) {
                        Text("Без материалов").tag(UUID?.none)
                        ForEach(store.boxes) { b in Text(b.title).tag(Optional(b.id)) }
                    }.frame(maxWidth: 385)
                    Spacer()
                    if let box = store.selected {
                        Menu {
                            Button("Переименовать") { edit = .rename(box) }
                            Button("Удалить подборку", role: .destructive) {
                                toDelete = nil
                                remove = "Удалить «\(box.title)» со всеми материалами?"
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                        }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    }
                }
                if let box = store.selected {
                    VStack(spacing: 11) {
                        HStack(spacing: 10) {
                            if store.importing { ProgressView().controlSize(.small) }
                            Button {
                                importFiles(into: box.id)
                            } label: {
                                Label("Добавить файлы", systemImage: "doc.badge.plus")
                            }.buttonStyle(ActionStyle())
                            Button {
                                edit = .note(box.id, nil)
                            } label: {
                                Label("Вставить текст", systemImage: "text.alignleft")
                            }.buttonStyle(ActionStyle())
                        }
                        Text("Или перетащите PDF, DOCX, PPTX, TXT, MD, CSV, TSV или RTF").font(.callout)
                            .foregroundStyle(.secondary)
                    }.padding(.vertical, 24).frame(maxWidth: .infinity)
                        .background(Color.sea.opacity(targeted ? 0.14 : 0.04), in: RoundedRectangle(cornerRadius: 16))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16).strokeBorder(
                                Color.sea.opacity(0.38), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                        )
                        .dropDestination(for: URL.self) { urls, _ in
                            guard !store.locked else { return false }
                            let files = urls.filter(\.isFileURL)
                            store.importFiles(files, into: box.id)
                            return !files.isEmpty
                        } isTargeted: {
                            targeted = $0
                        }
                    if !box.materials.isEmpty {
                        ScrollView {
                            LazyVStack(spacing: 0) {
                                ForEach(box.materials) { file in
                                    HStack {
                                        Button {
                                            edit = .note(box.id, file)
                                        } label: {
                                            RowLabel("doc.text", file.name, "\(file.text.count.formatted()) зн.").frame(
                                                maxWidth: .infinity, alignment: .leading
                                            ).contentShape(Rectangle())
                                        }.buttonStyle(.plain)
                                        Button {
                                            toDelete = file
                                            remove = "Удалить «\(file.name)» из подборки?"
                                        } label: {
                                            Image(systemName: "trash")
                                        }
                                        .buttonStyle(.borderless).foregroundStyle(.secondary).help("Удалить")
                                    }.padding(.vertical, 12).padding(.horizontal, 4)
                                    Divider()
                                }
                            }
                        }
                    } else {
                        Spacer()
                    }
                    Note(
                        text:
                            "Сохраняется копия текста. Изменения в исходном файле не синхронизируются. При ответе выбранные фрагменты могут передаваться в ChatGPT."
                    )
                } else {
                    Empty(
                        icon: "folder", title: "Выберите подборку",
                        details: "В этом разделе можно добавлять, редактировать и удалять материалы.")
                    Spacer()
                }
            }
        }.page().disabled(store.locked)
            .sheet(item: $edit) { item in EditSheet(store: store, edit: item) }
            .alert(remove ?? "Удалить?", isPresented: Binding(get: { remove != nil }, set: { if !$0 { remove = nil } }))
        {
            Button("Отмена", role: .cancel) {}
            Button("Удалить", role: .destructive) {
                if let box = store.selected {
                    if let file = toDelete {
                        store.updateCollection(box.id) { $0.materials.removeAll { $0.id == file.id } }
                    } else {
                        store.removeCollection(box)
                    }
                }
            }
        } message: {
            Text("Исходные файлы на диске останутся без изменений.")
        }
    }

    private func importFiles(into id: UUID) {
        let picker = NSOpenPanel()
        picker.allowsMultipleSelection = true
        picker.canChooseDirectories = false
        picker.allowedContentTypes = DocumentReader.extensions.compactMap { UTType(filenameExtension: $0) }
        picker.prompt = "Добавить"
        if picker.runModal() == .OK { store.importFiles(picker.urls, into: id) }
    }
}

private struct EditSheet: View {
    @ObservedObject var store: SessionStore
    let edit: Edit
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var text = ""
    var note: Bool {
        if case .note = edit { return true }
        return false
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(note ? "Материал" : "Название подборки").font(.title2.bold())
            TextField(note ? "Название материала" : "Например, «Проект Альфа»", text: $name).textFieldStyle(
                .roundedBorder)
            if note {
                TextEditor(text: $text).font(.body).padding(7).frame(minHeight: 245).background(
                    .background, in: RoundedRectangle(cornerRadius: 9))
                Text("\(text.count.formatted()) / 2 000 000").font(.caption).foregroundStyle(
                    text.count > DocumentReader.limit ? Color.red : .secondary)
            }
            HStack {
                Spacer()
                Button("Отмена", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Сохранить") {
                    let title = String(name.clean.prefix(120))
                    switch edit {
                    case .newBox: store.addCollection(title)
                    case .rename(let box): store.updateCollection(box.id) { $0.title = title }
                    case .note(let id, let file):
                        store.updateCollection(id) { box in
                            let material = Material(id: file?.id ?? UUID(), name: title, text: text.clean)
                            if let i = box.materials.firstIndex(where: { $0.id == material.id }) {
                                box.materials[i] = material
                            } else {
                                box.materials.append(material)
                            }
                        }
                    }
                    dismiss()
                }.keyboardShortcut(.defaultAction).disabled(
                    name.clean.isEmpty || (note && (text.clean.isEmpty || text.count > DocumentReader.limit)))
            }
        }.padding(24).frame(width: note ? 550 : 395)
            .onAppear {
                switch edit {
                case .newBox: break
                case .rename(let b): name = b.title
                case .note(_, let m):
                    name = m?.name ?? ""
                    text = m?.text ?? ""
                }
            }
    }
}
