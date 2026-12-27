import SwiftUI

struct ScreenChoice: View {
    @ObservedObject var display: ScreenInput
    var voice: Bool
    var phrases: [String]
    var editPhrases: (() -> Void)?

    private var subtitle: String {
        if display.connected {
            return display.area == VideoRegion.whole ? "Подключено всё окно" : "Подключена выделенная область"
        }
        guard voice, let example = phrases.first else { return "Подключите окно с демонстрацией." }
        let short = example.count > 30 ? String(example.prefix(30)) + "…" : example
        return "Или скажите «\(short)» и прочтите вопрос вслух."
    }

    var body: some View {
        HStack(spacing: 10) {
            RowLabel("rectangle.inset.filled.on.rectangle", "Вопросы с экрана", subtitle)
            Spacer()
            if let editPhrases {
                Button("Фразы", action: editPhrases).buttonStyle(ActionStyle(dense: true))
                    .help("Настроить фразы для чтения вопроса вслух")
            }
            if display.connected {
                Button("Область") { display.edit() }.buttonStyle(ActionStyle(dense: true))
                Button { display.close() } label: { Image(systemName: "xmark.circle.fill").font(.title3) }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
                    .help("Отключить окно").accessibilityLabel("Отключить окно")
            } else if display.selecting {
                Button("Отмена") { display.close() }.buttonStyle(ActionStyle(dense: true))
            } else {
                Button("Выбрать окно") { display.select() }.buttonStyle(ActionStyle(dense: true))
            }
        }
    }
}

struct ScreenEditor: View {
    @ObservedObject var display: ScreenInput
    let sendImages: Bool
    @State private var area: CGRect
    @State private var draft: CGRect?
    init(display: ScreenInput, sendImages: Bool = true) {
        self.sendImages = sendImages
        self.display = display
        _area = State(initialValue: display.area)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Heading("Область демонстрации", "Выделите мышью слайды или оставьте всё окно.") {
                Button("Всё окно") { area = VideoRegion.whole }.disabled(area == VideoRegion.whole)
            }
            ZStack {
                RoundedRectangle(cornerRadius: 12).fill(Color.black.opacity(0.92))
                if let frame = display.preview {
                    let aspect = CGFloat(frame.width) / CGFloat(frame.height)
                    Image(decorative: frame, scale: 1).resizable().aspectRatio(aspect, contentMode: .fit)
                        .overlay {
                            GeometryReader { proxy in
                                let size = proxy.size
                                let box = draft ?? area
                                let region = CGRect(x: box.minX * size.width, y: box.minY * size.height,
                                                    width: box.width * size.width, height: box.height * size.height)
                                ZStack(alignment: .topLeading) {
                                    Path { path in
                                        path.addRect(CGRect(origin: .zero, size: size))
                                        path.addRect(region)
                                    }.fill(.black.opacity(0.55), style: FillStyle(eoFill: true))
                                    Rectangle().strokeBorder(.mint, lineWidth: 3)
                                        .frame(width: region.width, height: region.height)
                                        .offset(x: region.minX, y: region.minY)
                                }
                                .frame(width: size.width, height: size.height, alignment: .topLeading)
                                .contentShape(Rectangle())
                                .gesture(DragGesture(minimumDistance: 1)
                                    .onChanged { value in
                                        draft = VideoRegion.drag(from: value.startLocation, to: value.location, in: size)
                                    }
                                    .onEnded { value in
                                        if let rect = VideoRegion.drag(from: value.startLocation, to: value.location, in: size) {
                                            area = rect
                                        }
                                        draft = nil
                                    })
                            }
                        }
                } else { ProgressView("Получаю изображение…").colorScheme(.dark) }
            }
            .frame(width: 640, height: 330).clipShape(RoundedRectangle(cornerRadius: 12))
            Note(text: sendImages
                ? "Сервис получит текст и при необходимости изображение выделенной области. Видео не сохраняется."
                : "Сервис получит только распознанный текст выделения. Изображения не передаются. Видео не сохраняется.", icon: "lock")
            HStack {
                Spacer()
                Button("Отмена") {
                    if display.connected && display.preview != nil { display.use(display.area) }
                    else { display.close() }
                }.keyboardShortcut(.cancelAction)
                Button(area == VideoRegion.whole ? "Подключить окно" : "Подключить область") {
                    display.use(area)
                }.buttonStyle(ActionStyle(featured: true)).disabled(display.preview == nil)
            }
        }.padding(24).frame(width: 688).background(Color(nsColor: .windowBackgroundColor)).tint(.pine)
    }
}

/// Keep presentation outside the individual tabs. Closing or switching a tab
/// must not leave the picker attached with its preview invisible.
struct ScreenSheet: ViewModifier {
    @ObservedObject var display: ScreenInput
    var sendImages: Bool = true
    func body(content: Content) -> some View {
        content.sheet(isPresented: Binding(get: { display.editing }, set: { _ in })) {
            ScreenEditor(display: display, sendImages: sendImages).interactiveDismissDisabled()
        }
    }
}
