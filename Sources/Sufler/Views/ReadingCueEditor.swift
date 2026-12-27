import SwiftUI

struct ReadingCueEditor: View {
    @Binding var phrases: [String]
    @Environment(\.dismiss) private var dismiss
    @State private var draft: String
    @State private var sample = ""

    init(phrases: Binding<[String]>) {
        _phrases = phrases
        _draft = State(initialValue: phrases.wrappedValue.joined(separator: "\n"))
    }

    private var entries: [String] {
        draft.components(separatedBy: .newlines).map(\.compactSpaces).filter { !$0.isEmpty }
    }

    var body: some View {
        let saved = ReadingCue.unique(entries)
        let invalid = entries.contains { QuestionGate.words($0).isEmpty }
        VStack(alignment: .leading, spacing: 16) {
            Heading("Фразы для чтения", "Включите микрофон Суфлёра. Скажите фразу и прочтите вопрос.") {}
            VStack(alignment: .leading, spacing: 7) {
                Text("По одной фразе на строку").font(.headline)
                TextEditor(text: $draft)
                    .font(.body).lineSpacing(5).scrollContentBackground(.hidden)
                    .padding(9).frame(height: 110)
                    .background(.background, in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.hairline))
                    .accessibilityLabel("Фразы для чтения")
                if invalid {
                    Text("В каждой фразе должно быть хотя бы одно слово или число.").foregroundStyle(.orange)
                } else if saved.isEmpty {
                    Text("Чтение по фразе отключено. Навигация и ответы с экрана продолжат работать.")
                        .foregroundStyle(.secondary)
                } else if saved.count < entries.count {
                    Text("Одинаковые фразы сохранятся один раз.").foregroundStyle(.secondary)
                } else {
                    Text("Вводные слова и короткие вставки учитываются автоматически. Лучше выбрать два-три характерных слова.")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            Tile {
                Text("Проверить фразу").font(.headline)
                TextField("Например, «Так, я зачитываю наш вопрос»", text: $sample)
                    .textFieldStyle(.roundedBorder).accessibilityLabel("Проверить фразу")
                if sample.clean.isEmpty {
                    Note(text: "Введите реплику как в разговоре. Проверка работает без микрофона и запросов к ИИ.")
                } else if let rest = ReadingCue(phrases: saved).remainder(sample) {
                    Label(rest.isEmpty ? "Фраза сработает. Жду вопрос до 10 секунд." : "Вопрос для ответа — \(rest)",
                          systemImage: "checkmark.circle.fill")
                        .foregroundStyle(Color.sea).lineLimit(3).textSelection(.enabled)
                } else {
                    Label("Нет совпадения. Проверьте начало реплики и порядок слов.", systemImage: "info.circle")
                        .foregroundStyle(.secondary)
                }
            }
            HStack {
                Button("Вернуть стандартные") { draft = ReadingCue.defaults.joined(separator: "\n") }
                    .buttonStyle(.link)
                Spacer()
                Button("Отмена") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Сохранить") {
                    phrases = saved
                    dismiss()
                }.buttonStyle(ActionStyle(featured: true, dense: true))
                    .keyboardShortcut(.defaultAction).disabled(invalid)
            }
        }
        .padding(24).frame(width: 520).background(Color(nsColor: .windowBackgroundColor))
    }
}
