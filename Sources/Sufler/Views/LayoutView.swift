import SwiftUI

struct LayoutView: View {
    @ObservedObject var store: SessionStore
    @State private var monitors = NSScreen.screens
    @State private var editingScreen = false
    private var settings: Binding<OverlaySettings> {
        editingScreen ? $store.prefs.screenOverlay : $store.prefs.overlay
    }
    private var screen: NSScreen? {
        monitors.first { $0.displayID == settings.wrappedValue.screenID } ?? NSScreen.main ?? monitors.first
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Heading("Окна суфлёра", "Разместите каждое окно там, где удобно читать") {
                    Button {
                        store.togglePreview()
                    } label: {
                        Label(
                            store.previewing || store.rehearsing ? "Скрыть" : "Показать на экране",
                            systemImage: store.previewing || store.rehearsing ? "eye.slash" : "eye")
                    }.buttonStyle(ActionStyle(featured: true)).disabled(store.active)
                }
                Picker("Окно", selection: $editingScreen) {
                    Label("Разговор", systemImage: "waveform").tag(false)
                    Label("С экрана", systemImage: "rectangle.on.rectangle").tag(true)
                }.pickerStyle(.segmented).labelsHidden().frame(maxWidth: 350)
                HStack(spacing: 18) {
                    MiniScreen(settings: settings, other: editingScreen ? store.prefs.overlay : store.prefs.screenOverlay,
                               screen: screen, editingScreen: editingScreen)
                    VStack(alignment: .leading, spacing: 14) {
                        Text("Монитор").font(.headline)
                        Picker("Экран", selection: settings.screenID) {
                            Text("Текущий").tag(UInt32?.none)
                            ForEach(monitors, id: \.displayID) { m in Text(m.localizedName).tag(Optional(m.displayID)) }
                        }.labelsHidden().frame(maxWidth: .infinity)
                        Text("Положение").font(.headline)
                        HStack(spacing: 7) {
                            ForEach([0.0, 0.5, 1.0], id: \.self) { x in
                                VStack(spacing: 6) {
                                    ForEach([0.0, 0.5, 1.0], id: \.self) { y in
                                        let active =
                                            abs(x - settings.wrappedValue.x) < 0.06
                                            && abs(y - settings.wrappedValue.y) < 0.06
                                        Button {
                                            var p = settings.wrappedValue
                                            p.x = x
                                            p.y = y
                                            settings.wrappedValue = p
                                        } label: {
                                            RoundedRectangle(cornerRadius: 5).fill(
                                                active ? Color.pine : Color.primary.opacity(0.10)
                                            )
                                            .frame(width: 34, height: 17)
                                        }.buttonStyle(.plain)
                                    }
                                }
                            }
                        }
                    }.frame(width: 185, alignment: .leading)
                }
                Tile {
                    SliderRow(
                        title: "Ширина", value: settings.width, range: 400...960, step: 10, unit: "пт")
                    SliderRow(
                        title: "Высота", value: settings.height, range: 180...600, step: 10, unit: "пт")
                    SliderRow(
                        title: "Размер текста", value: settings.size, range: 15...34, step: 1, unit: "пт")
                    SliderRow(
                        title: "Плотность фона", value: settings.opacity, range: 0.48...1, step: 0.01,
                        unit: "%", factor: 100)
                    Divider()
                    SliderRow(
                        title: "Скорость текста", value: settings.wordsPerMinute, range: 90...480,
                        step: 15, unit: "сл/мин")
                        .disabled(settings.wrappedValue.instant)
                    HStack {
                        Toggle("Без задержки", isOn: settings.instant)
                        Spacer()
                        Toggle("Показывать вопрос", isOn: settings.showQuestion)
                    }
                }
                HStack(alignment: .top, spacing: 20) {
                    Note(
                        text:
                            "Тяните за заголовок, чтобы переместить окно. Прокрутите вверх, чтобы перечитать ответы. Кнопка «Вниз» вернёт к новым подсказкам.",
                        icon: "hand.draw")
                    Spacer()
                    Button("Сбросить вид") { settings.wrappedValue = editingScreen
                            ? .forScreen(opposite: store.prefs.overlay) : OverlaySettings() }.buttonStyle(
                        ActionStyle(dense: true))
                }
            }.page()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) {
            _ in monitors = NSScreen.screens
        }
    }
}

private struct MiniScreen: View {
    @Binding var settings: OverlaySettings
    let other: OverlaySettings
    let screen: NSScreen?
    let editingScreen: Bool
    var body: some View {
        let w = screen?.visibleFrame.width ?? 1440
        let h = screen?.visibleFrame.height ?? 900
        GeometryReader { geo in
            let size = geo.size
            let card = CGSize(
                width: min(size.width, size.width * settings.width / w),
                height: min(size.height, size.height * settings.height / h))
            let dx = size.width - card.width
            let dy = size.height - card.height
            ZStack(alignment: .topLeading) {
                Backdrop()
                HStack(spacing: 4) {
                    ForEach(0..<3) { _ in Circle().fill(.white.opacity(0.46)).frame(width: 5, height: 5) }
                }.padding(9)
                if (other.screenID ?? NSScreen.main?.displayID) == screen?.displayID {
                    let width = min(size.width, size.width * other.width / w)
                    let height = min(size.height, size.height * other.height / h)
                    RoundedRectangle(cornerRadius: 6).fill(.black.opacity(0.25))
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.white.opacity(0.45),
                            style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
                        .overlay(Image(systemName: editingScreen ? "waveform" : "rectangle.on.rectangle")
                            .foregroundStyle(.white.opacity(0.8)))
                        .frame(width: width, height: height)
                        .offset(x: (size.width - width) * other.x, y: (size.height - height) * other.y)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Capsule().fill(editingScreen ? Color.cyan : .mint).frame(width: card.width * 0.25, height: 3)
                    ForEach([0.87, 0.62, 0.77], id: \.self) { ratio in
                        Capsule().fill(.white.opacity(0.9)).frame(width: card.width * ratio, height: 3)
                    }
                }.frame(width: card.width, height: card.height)
                    .background(.black.opacity(settings.opacity), in: RoundedRectangle(cornerRadius: 6))
                    .offset(x: dx * settings.x, y: dy * settings.y)
            }.clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0).onChanged { d in
                        var copy = settings
                        copy.x = max(0, min(1, (d.location.x - card.width / 2) / max(1, dx)))
                        copy.y = max(0, min(1, (d.location.y - card.height / 2) / max(1, dy)))
                        settings = copy
                    })
        }
        .aspectRatio(max(1.3, min(2.2, w / h)), contentMode: .fit)
        .frame(maxWidth: .infinity, maxHeight: 242)
    }
}

private struct SliderRow: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let unit: String
    var factor: Double = 1
    var body: some View {
        HStack(spacing: 16) {
            Text(title).frame(width: 130, alignment: .leading)
            Slider(value: $value, in: range, step: step).controlSize(.small)
            Text("\(Int((value*factor).rounded())) \(unit)").monospacedDigit().foregroundStyle(.secondary).frame(
                width: 85, alignment: .trailing)
        }
    }
}
