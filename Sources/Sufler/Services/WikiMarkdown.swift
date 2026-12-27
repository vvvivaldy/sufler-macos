import Foundation

/// A browsable Markdown projection. Paths are generated solely from local
/// UUIDs and integer offsets. No links, HTML or filenames from the model run.
enum WikiMarkdown {
    static func files(_ book: WikiBook, library: MaterialLibrary, title: String) -> [String: String] {
        let pages = book.notes.values.sorted { $0.id < $1.id }
        let topics = Dictionary(grouping: pages, by: \.topicKey)
        let groups = Dictionary(grouping: book.groups, by: { $0.topic.normalized.compactSpaces })
        let parts = Dictionary(uniqueKeysWithValues: library.parts.map { ($0.id, $0) })
        let topicPaths = topics.mapValues { "topic-\($0[0].id).md" }
        var vocabulary: [String: Set<String>] = [:]
        for page in pages {
            for concept in page.concepts { vocabulary[concept, default: []].insert(page.topicKey) }
        }
        var files: [String: String] = [:]
        var index = [
            "# \(escape(title))", "Темы \(topics.count) · Страницы источников \(pages.count)",
            "[Как устроена вики](schema.md) · [Журнал](log.md)",
            "Сводки подготовлены ИИ. Сверяйте факты с исходными материалами.",
        ]
        for key in topics.keys.sorted() {
            guard let notes = topics[key], let path = topicPaths[key], let first = notes.first else { continue }
            let topicName = escape(first.topic)
            let summaries = (groups[key] ?? []).compactMap { book.syntheses[$0.id] }
            let intro = summaries.first?.summary ?? first.summary
            index.append("## [\(topicName)](\(path)) · \(notes.count)\n\n\(escape(intro))")
            var lines = ["[К оглавлению](index.md)", "# " + topicName]
            var related = Set<String>()
            for item in summaries {
                lines.append(escape(item.summary))
                if !item.conflict.isEmpty { lines.append("**Расхождения**\n\n" + escape(item.conflict)) }
            }
            lines.append("## Источники")
            for note in notes {
                guard let part = parts[note.id], part.sections.indices.contains(note.anchor) else { continue }
                let sourcePath = "source-\(note.id).md"
                let name = escape(part.name)
                let heading = escape(note.title)
                let source = escape(note.summary)
                lines.append("### [\(heading)](\(sourcePath))\n\n\(name) · \(source)")
                for concept in note.concepts { related.formUnion(vocabulary[concept] ?? []) }
                let quote = part.sections[note.anchor].components(separatedBy: .newlines)
                    .map { "    " + $0 }.joined(separator: "\n")
                files[sourcePath] =
                    [
                        "[Оглавление](index.md) · [\(topicName)](\(path))", "# " + heading,
                        "Источник \(name) · Фрагмент \(note.start + note.anchor + 1)", source,
                        "## Понятия", note.terms.map(escape).joined(separator: " · "),
                        "## Возможные вопросы", note.queries.map { "- " + escape($0) }.joined(separator: "\n"),
                        "## Из оригинала", quote,
                    ].joined(separator: "\n\n") + "\n"
            }
            related.remove(key)
            if !related.isEmpty {
                lines.append("## Связанные темы")
                lines.append(
                    related.sorted().prefix(12).compactMap { candidate -> String? in
                        guard let page = topics[candidate]?.first, let path = topicPaths[candidate] else { return nil }
                        return "- [\(escape(page.topic))](\(path))"
                    }.joined(separator: "\n"))
            }
            files[path] = lines.joined(separator: "\n\n") + "\n"
        }
        files["index.md"] = index.joined(separator: "\n\n") + "\n"
        files["schema.md"] = """
            [К оглавлению](index.md)

            # Как устроена вики

            Копии исходного текста хранятся в «Материалах». Страница источника содержит выжимку, термины, возможные вопросы и опорный фрагмент. Темы связывают эти страницы. Для нескольких источников одной темы Суфлёр готовит сводку и отмечает возможные расхождения.

            Для ответа Суфлёр ищет по исходному тексту и по формулировкам вики. В подсказку передаются фрагменты оригиналов. Проверяйте числа, условия и исключения.

            Суфлёр обновляет эти файлы автоматически. Правьте тексты в разделе «Материалы». Личные правки в файлах вики не импортируются и могут быть перезаписаны.
            """
        let formatter = ISO8601DateFormatter()
        let journal = book.log.map { item in
            "- \(formatter.string(from: item.date)) · Новых страниц \(item.added) · Устаревших \(item.removed) · Сводок \(item.compared)"
        }
        files["log.md"] = (["[К оглавлению](index.md)\n\n# Журнал\n"] + journal).joined(separator: "\n") + "\n"
        return files
    }

    private static func escape(_ value: String) -> String {
        var result = ""
        for char in value.compactSpaces {
            if "\\[]()*_<>!#\u{0060}|~".contains(char) { result.append("\\") }
            result.append(char)
        }
        return result
    }
}
