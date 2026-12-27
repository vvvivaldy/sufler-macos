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
    @State private var filter = ""
    @State private var remove: String?
    @State private var toDelete: Material?
    @State private var targeted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Heading("Материалы", "Выберите подборку для разговора и вопросов с экрана") {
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
                    Text("Подборка").font(.body.weight(.medium))
                    Picker("Подборка", selection: $store.prefs.setID) {
                        Text("Без материалов").tag(UUID?.none)
                        ForEach(store.boxes) { b in Text("\(b.title) (\(b.materials.count))").tag(Optional(b.id)) }
                    }.labelsHidden().frame(maxWidth: 385, alignment: .leading)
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
                                Label("Файлы и папки", systemImage: "folder.badge.plus")
                            }.buttonStyle(ActionStyle())
                            Button {
                                edit = .note(box.id, nil)
                            } label: {
                                Label("Вставить текст", systemImage: "text.alignleft")
                            }.buttonStyle(ActionStyle())
                        }
                        Text("Перетащите папку или файлы PDF, DOCX, PPTX, TXT, MD, CSV, TSV, RTF").font(.callout)
                            .foregroundStyle(.secondary)
                        if let report = store.importReport {
                            Text(report).font(.callout.weight(.medium)).foregroundStyle(Color.sea)
                        }
                    }.padding(.vertical, 14).frame(maxWidth: .infinity)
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
                        WikiStatus(store: store, shelf: store.shelf, box: box)
                        if box.materials.count > 8 {
                            TextField("Найти по названию", text: $filter).textFieldStyle(.roundedBorder)
                        }
                        ScrollView {
                            LazyVStack(spacing: 0) {
                                ForEach(visible(box)) { file in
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
                                    }.padding(.vertical, 9).padding(.horizontal, 4)
                                    Divider()
                                }
                            }
                        }
                    } else {
                        Spacer()
                    }
                    Note(
                        text:
                            "Копии текста хранятся на Mac. Исходные файлы не меняются. При ответе подходящие фрагменты передаются в \(store.prefs.providerName)."
                    )
                } else {
                    Empty(
                        icon: "folder", title: "Выберите подборку",
                        details: "В этом разделе можно добавлять, редактировать и удалять материалы.")
                    Spacer()
                }
            }
        }.page().disabled(store.locked)
            .onChange(of: store.prefs.setID) { _, _ in filter = "" }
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

    private func visible(_ box: CollectionBox) -> [Material] {
        let term = filter.clean
        if box.materials.count <= 8 || term.isEmpty { return box.materials }
        return box.materials.filter { $0.name.localizedCaseInsensitiveContains(term) }
    }

    private func importFiles(into id: UUID) {
        let picker = NSOpenPanel()
        picker.allowsMultipleSelection = true
        picker.canChooseDirectories = true
        picker.canChooseFiles = true
        picker.resolvesAliases = false
        picker.allowedContentTypes = [.folder] + DocumentReader.extensions.compactMap { UTType(filenameExtension: $0) }
        picker.message = "Выберите файлы или папки с документами. Вложенные папки тоже будут прочитаны."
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
