import AppKit
import SwiftUI

extension NSScreen {
    var displayID: UInt32 {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }
}

struct PanelGeometry {
    static func place(_ size: CGSize, in visible: CGRect, x: Double, y: Double) -> CGRect {
        let w = min(size.width, visible.width)
        let h = min(size.height, visible.height)
        let left = visible.minX + max(0, min(1, x)) * (visible.width - w)
        let top = visible.maxY - max(0, min(1, y)) * (visible.height - h)
        return CGRect(x: left.rounded(), y: (top - h).rounded(), width: w, height: h)
    }
    static func position(_ panel: CGRect, in screen: CGRect) -> (Double, Double) {
        let x = (panel.minX - screen.minX) / max(1, screen.width - panel.width)
        let y = (screen.maxY - panel.maxY) / max(1, screen.height - panel.height)
        return (max(0, min(1, x)), max(0, min(1, y)))
    }
}

private final class DragSurface: NSView {
    var moved: ((NSWindow) -> Void)?
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    private var anchor = CGPoint.zero
    private var dragged = false
    override func mouseDown(with event: NSEvent) {
        dragged = false
        anchor = event.locationInWindow
        NSCursor.closedHand.push()
    }
    override func mouseDragged(with event: NSEvent) {
        guard let window else { return }
        dragged = true
        let point = window.convertPoint(toScreen: event.locationInWindow)
        window.setFrameOrigin(CGPoint(x: point.x - anchor.x, y: point.y - anchor.y))
    }
    override func mouseUp(with event: NSEvent) {
        NSCursor.pop()
        if dragged, let window { moved?(window) }
    }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
}

private struct DragArea: NSViewRepresentable {
    let moved: (NSWindow) -> Void
    func makeNSView(context: Context) -> DragSurface {
        let view = DragSurface()
        view.moved = moved
        return view
    }
    func updateNSView(_ view: DragSurface, context: Context) { view.moved = moved }
}

struct PromptCard: View {
    let settings: OverlaySettings
    let hint: Hint?
    var progress = false
    var preview = false
    var fallback: String?
    var compact = false
    var size: Double { settings.size * (compact ? 0.79 : 1) }
    var mint: Color { Color(red: 0.44, green: 0.94, blue: 0.79) }
    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 7 : 10) {
            HStack(spacing: 7) {
                Image(systemName: progress || hint == nil ? "waveform" : "text.bubble.fill")
                    .foregroundStyle(mint)
                Text(
                    preview && !progress
                        ? "Предпросмотр" : (progress ? "Готовлю ответ" : hint == nil ? "Слушаю" : "Подсказка")
                )
                .foregroundStyle(mint)
                if let hint, !hint.sources.isEmpty {
                    Text("·  " + hint.sourceLabel).foregroundStyle(.white.opacity(0.73)).lineLimit(1).truncationMode(
                        .middle)
                }
                Spacer(minLength: 5)
                if progress { ProgressView().controlSize(.small).colorScheme(.dark) }
                if preview && !compact { Color.clear.frame(width: 24, height: 14) }
            }
            .font(.system(size: compact ? 11 : 13, weight: .semibold))
            if let hint {
                if settings.showQuestion {
                    Text(hint.question).font(.system(size: max(12, size * 0.73), weight: .medium))
                        .foregroundStyle(.white.opacity(0.72)).lineLimit(preview ? 2 : nil)
                        .fixedSize(horizontal: false, vertical: true)
                }
                let lines = hint.body.split(separator: "\n").map(String.init)
                if !lines.isEmpty {
                    Text(lines[0]).font(.system(size: size, weight: .semibold))
                        .foregroundStyle(.white).fixedSize(horizontal: false, vertical: true)
                    ForEach(Array(lines.dropFirst().enumerated()), id: \.offset) { _, line in
                        HStack(alignment: .firstTextBaseline, spacing: 9) {
                            Text("•").foregroundStyle(mint)
                            Text(line.trimmingCharacters(in: CharacterSet(charactersIn: "•–- "))).foregroundStyle(
                                .white.opacity(0.92)
                            )
                            .fixedSize(horizontal: false, vertical: true)
                        }.font(.system(size: size * 0.88, weight: .regular))
                    }
                }
                if let error = hint.problem {
                    Text(error).font(.system(size: 13, weight: .medium)).foregroundStyle(.orange).fixedSize(
                        horizontal: false, vertical: true)
                }
            } else if let fallback {
                Text(fallback).font(.callout).foregroundStyle(.orange)
            }
        }
        .padding(.horizontal, compact ? 17 : 21).padding(.vertical, compact ? 14 : 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: compact ? 16 : 20, style: .continuous).fill(
                Color(red: 0.034, green: 0.078, blue: 0.102).opacity(settings.opacity))
        )
        .overlay(
            RoundedRectangle(cornerRadius: compact ? 16 : 20, style: .continuous).strokeBorder(.white.opacity(0.14))
        )
        .environment(\.colorScheme, .dark)
    }
}

private let voiceAccent = Color(red: 0.44, green: 0.94, blue: 0.79)
private let screenAccent = Color(red: 0.51, green: 0.82, blue: 1)

private struct AnswerRow: View {
    let hint: Hint
    let number: Int
    let style: OverlaySettings
    private var accent: Color { hint.origin == .screen ? screenAccent : voiceAccent }
    private var label: String {
        if hint.body.isEmpty && hint.problem == nil { return "Готовлю ответ…" }
        if hint.origin == .screen && !hint.sources.isEmpty { return hint.sources.joined(separator: " · ") }
        return hint.sourceLabel
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if number > 1 {
                Rectangle().fill(.white.opacity(0.17)).frame(height: 1).padding(.bottom, 6)
            }
            HStack(spacing: 8) {
                Text(hint.screenNumber.map { "№\($0)" } ?? String(format: "%02d", number))
                    .monospacedDigit().foregroundStyle(accent)
                Text(label).lineLimit(1).truncationMode(.middle).help(hint.sourceLabel)
                Spacer(minLength: 4)
                Text(hint.at, format: .dateTime.hour().minute()).monospacedDigit()
            }
            .font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.7))
            if style.showQuestion {
                Text(hint.question).font(.system(size: max(14, style.size * 0.8), weight: .medium))
                    .foregroundStyle(accent).fixedSize(horizontal: false, vertical: true)
            }
            let lines = hint.body.split(separator: "\n").map(String.init)
            if let first = lines.first {
                Text(first).font(.system(size: style.size, weight: .semibold)).foregroundStyle(.white)
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(Array(lines.dropFirst().enumerated()), id: \.offset) { _, line in
                    HStack(alignment: .firstTextBaseline, spacing: 9) {
                        Text("•").foregroundStyle(accent)
                        Text(line.trimmingCharacters(in: CharacterSet(charactersIn: "•–- ")))
                            .foregroundStyle(.white.opacity(0.92)).fixedSize(horizontal: false, vertical: true)
                    }.font(.system(size: style.size * 0.9))
                }
            }
            if let problem = hint.problem {
                Text(problem).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
        }
        .lineSpacing(2).padding(.horizontal, 19).padding(.top, 11).padding(.bottom, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .environment(\.colorScheme, .dark)
    }
}

private struct FeedHeader: View {
    let title: String
    let forScreen: Bool
    private var accent: Color { forScreen ? screenAccent : voiceAccent }
    let preview: Bool
    let collapsed: Bool
    let browsing: Bool
    let pending: Bool
    let count: Int
    let paused: Bool
    let pause: (Bool) -> Void
    let move: (NSWindow) -> Void
    let jump: () -> Void
    let replay: () -> Void
    let toggle: () -> Void
    let position: Int?
    let total: Int
    let navigate: (Int) -> Void
    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "arrow.up.and.down.and.arrow.left.and.right")
                Text(title).lineLimit(1).truncationMode(.tail)
                if count > 0 && !paused && total < 2 {
                    Text("\(count)").monospacedDigit()
                        .padding(.horizontal, 7).padding(.vertical, 2).background(.white.opacity(0.12), in: Capsule())
                }
                Spacer(minLength: 0)
            }
            .font(.system(size: 13, weight: .semibold)).foregroundStyle(paused ? Color.orange : accent)
            .frame(maxHeight: .infinity)
            .overlay(DragArea(moved: move).help("Перетащите окно за заголовок"))
            if !paused && !collapsed, let position, total > 1 {
                HStack(spacing: 0) {
                    Button { navigate(-1) } label: {
                        Image(systemName: "chevron.left").frame(width: 26, height: 28)
                    }.disabled(position == 0).help("Предыдущий вопрос")
                    Text("\(position + 1)/\(total)").monospacedDigit()
                    Button { navigate(1) } label: {
                        Image(systemName: "chevron.right").frame(width: 26, height: 28)
                    }.disabled(position + 1 == total).help("Следующий вопрос")
                }.font(.system(size: 12, weight: .semibold))
                    .background(.white.opacity(0.1), in: Capsule())
            }
            if !paused && !collapsed && (browsing || pending) {
                Button(action: jump) {
                    Label(browsing ? "Вниз" : "Сразу", systemImage: browsing ? "arrow.down" : "forward.end.fill")
                        .font(.system(size: 12, weight: .medium)).padding(.horizontal, 9).frame(height: 25)
                        .background(.white.opacity(0.1), in: Capsule())
                }.help(browsing ? "Вернуться к последней подсказке" : "Показать весь полученный текст")
            }
            if preview {
                Button(action: replay) { Image(systemName: "arrow.counterclockwise").frame(width: 20, height: 26) }
                    .help("Воспроизвести заново")
            } else {
                if paused {
                    Button { pause(true) } label: {
                        Label("8 с", systemImage: "gobackward").font(.system(size: 13, weight: .semibold))
                            .padding(.horizontal, 10).frame(height: 30)
                            .background(.white.opacity(0.13), in: Capsule())
                    }
                    .accessibilityLabel("Продолжить с последними 8 секундами")
                    .help("Продолжить и распознать до 8 последних секунд звука приложений")
                }
                Button { pause(false) } label: {
                    Label(paused ? "Продолжить" : "Пауза", systemImage: paused ? "play.fill" : "pause.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .frame(width: 115, height: 30)
                        .foregroundStyle(paused ? Color.black : accent)
                        .background(paused ? accent : accent.opacity(0.14), in: Capsule())
                        .contentShape(Capsule())
                }
                .help(paused ? "Продолжить с текущего момента. Звук из паузы будет удалён." :
                        "Приостановить распознавание и подсказки. В памяти останутся до 8 с системного звука.")
            }
            if preview || count > 0 || collapsed {
                Button(action: toggle) {
                    Image(systemName: preview ? "xmark" : (collapsed ? "chevron.down" : "chevron.up"))
                        .frame(width: 22, height: 26)
                }.help(preview ? "Закрыть" : (collapsed ? "Развернуть" : "Свернуть"))
            }
        }
        .padding(.horizontal, 16).foregroundStyle(.white.opacity(0.92))
        .buttonStyle(.plain).environment(\.colorScheme, .dark)
    }
}

private final class FeedDocument: NSView {
    override var isFlipped: Bool { true }
}

private final class HeaderHost: NSHostingView<FeedHeader> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor
final class OverlayController: NSObject {
    private(set) var panel: NSPanel?
    private var header: HeaderHost?
    private let scroll = NSScrollView()
    private let document = FeedDocument()
    private let fade = CAGradientLayer()
    private var lastPlacement: CGRect?
    private var rows: [NSHostingController<AnswerRow>] = []
    private var feed = ReadingFeed()
    private var settings = OverlaySettings()
    private var preview = false
    private var generating = false
    private var paused = false
    private var listeningForCue = false
    private let forScreen: Bool
    private var selection = ScreenAnswers.Selection()
    private var pinned: UUID?
    var onMove: ((Int) -> Void)?

    init(forScreen: Bool = false) {
        self.forScreen = forScreen
        super.init()
    }
    private var collapsed = false
    private var fallback: String?
    private var ticking: Task<Void, Never>?
    private var updating = false
    private(set) var browsing = false
    var onClose: (() -> Void)?
    var onPause: ((Bool) -> Void)?
    var onDrag: ((UInt32, Double, Double) -> Void)?

    private var compact: Bool { collapsed || feed.items.isEmpty }

    func show(settings: OverlaySettings, hints: [Hint], progress: Bool, preview: Bool, fallback: String?,
              paused: Bool = false, listeningForCue: Bool = false, selection: ScreenAnswers.Selection? = nil) {
        self.paused = paused
        self.listeningForCue = listeningForCue
        if let selection, selection.revision != self.selection.revision {
            // Keep the first answer in view while the remaining rows grow.
            // An explicit choice also jumps past any slow reading animation.
            if !browsing || self.selection.ids == selection.ids {
                pinned = selection.focus
                browsing = false
            }
            self.selection = selection
        }
        let changedSpeed = settings.wordsPerMinute != self.settings.wordsPerMinute
        if changedSpeed || settings.instant { stopTimer() }
        self.settings = settings
        self.preview = preview
        self.generating = progress
        self.fallback = fallback
        if preview && hints.count == 2 && feed.items.isEmpty {
            feed.update([hints[0]], instant: true)
        }
        let chosen = pinned.flatMap { id in hints.firstIndex(where: { $0.id == id }) }
        feed.update(hints, instant: settings.instant)
        if let chosen, chosen > feed.index { feed.reveal(chosen) }
        if panel == nil { build() }
        place()
        render()
        if panel?.isVisible != true { panel?.orderFrontRegardless() }
    }

    private func build() {
        let window = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                             backing: .buffered, defer: false)
        window.title = forScreen ? "Суфлёр • Экран" : "Суфлёр • Подсказки"
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.level = .floating
        window.hidesOnDeactivate = false
        window.isReleasedWhenClosed = false
        window.isFloatingPanel = true
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary]
        window.animationBehavior = .none
        window.isExcludedFromWindowsMenu = true
        let canvas = NSView()
        canvas.wantsLayer = true
        canvas.layer?.cornerRadius = 17
        canvas.layer?.cornerCurve = .continuous
        canvas.layer?.masksToBounds = true
        canvas.layer?.borderColor = NSColor.white.withAlphaComponent(0.19).cgColor
        canvas.layer?.borderWidth = 1
        window.contentView = canvas
        let bar = HeaderHost(rootView: makeHeader())
        bar.sizingOptions = []
        canvas.addSubview(bar)
        self.header = bar
        scroll.wantsLayer = true
        fade.colors = [NSColor.clear.cgColor, NSColor.black.cgColor]
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.scrollerKnobStyle = .light
        scroll.autohidesScrollers = true
        scroll.verticalScrollElasticity = .none
        scroll.documentView = document
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(didScroll),
            name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        canvas.addSubview(scroll)
        panel = window
    }

    private func makeHeader() -> FeedHeader {
        let status: String
        if paused { status = forScreen ? "Экран · пауза" : "Пауза" }
        else if forScreen { status = generating && !collapsed ? "Экран · пишу…" : "С экрана" }
        else if listeningForCue { status = "Слушаю вопрос" }
        else if let fallback { status = fallback }
        else if generating && !collapsed { status = "Готовлю ответ…" }
        else { status = feed.items.isEmpty ? "Слушаю" : "Подсказки" }
        return FeedHeader(title: preview ? (forScreen ? "С экрана" : "Разговор") : status, forScreen: forScreen,
            preview: preview, collapsed: collapsed,
            browsing: browsing, pending: feed.pending, count: feed.items.count,
            paused: paused, pause: { [weak self] rewind in self?.onPause?(rewind) },
            move: { [weak self] window in
                guard let self, let screen = window.screen else { return }
                let (x, y) = PanelGeometry.position(window.frame, in: screen.visibleFrame.insetBy(dx: 10, dy: 10))
                self.settings.screenID = screen.displayID
                self.settings.x = x
                self.settings.y = y
                self.lastPlacement = nil
                self.onDrag?(screen.displayID, x, y)
                self.place()
            },
            jump: { [weak self] in self?.jump() },
            replay: { [weak self] in
                guard let self else { return }
                let items = self.feed.items
                self.stopTimer()
                self.feed = ReadingFeed()
                self.browsing = false
                self.show(settings: self.settings, hints: items, progress: self.generating, preview: true,
                          fallback: self.fallback)
            },
            toggle: { [weak self] in
                guard let self else { return }
                if self.preview { self.onClose?() }
                else {
                    self.collapsed.toggle()
                    self.place()
                    self.render()
                }
            }, position: selection.focus.flatMap { selection.ids.firstIndex(of: $0) },
            total: selection.ids.count, navigate: { [weak self] in self?.onMove?($0) })
    }

    private func place() {
        guard let panel, let screen = NSScreen.screens.first(where: { $0.displayID == settings.screenID })
            ?? NSScreen.main ?? NSScreen.screens.first else { return }
        updating = true
        defer { updating = false }
        let area = screen.visibleFrame.insetBy(dx: 10, dy: 10)
        let narrow = collapsed || (compact && fallback == nil)
        let size = CGSize(width: narrow ? min(settings.width, 366) : settings.width,
                          height: compact ? 44 : settings.height)
        let target = PanelGeometry.place(size, in: area, x: settings.x, y: settings.y)
        // Incoming tokens must not snap the panel back during a drag.
        if lastPlacement != target {
            panel.setFrame(target, display: true, animate: false)
            lastPlacement = target
        }
        panel.contentView?.layer?.backgroundColor = NSColor(srgbRed: 0.034, green: 0.078, blue: 0.102,
                                                           alpha: settings.opacity).cgColor
        header?.frame = CGRect(x: 0, y: target.height - 44, width: target.width, height: 44)
        scroll.isHidden = compact
        if !compact {
            scroll.frame = CGRect(x: 0, y: 7, width: target.width, height: max(0, target.height - 51))
            scroll.layoutSubtreeIfNeeded()
        }
    }

    private func render() {
        updating = true
        defer { updating = false }
        header?.rootView = makeHeader()
        let count = feed.items.isEmpty ? 0 : feed.index + 1
        while rows.count > count { rows.removeLast().view.removeFromSuperview() }
        let offset = scroll.contentView.bounds.minY
        let width = scroll.contentSize.width
        if !compact && width > 0 {
            var top: CGFloat = 0
            for i in 0..<count {
                let item = i == feed.index ? feed.active! : feed.items[i]
                let row = AnswerRow(hint: item, number: i + 1, style: settings)
                let host: NSHostingController<AnswerRow>
                if i < rows.count {
                    host = rows[i]
                    if host.rootView.hint != item || host.rootView.style != settings || host.view.frame.width != width {
                        host.rootView = row
                    } else if top == host.view.frame.minY {
                        top += host.view.frame.height
                        continue
                    }
                } else {
                    host = NSHostingController(rootView: row)
                    host.sizingOptions = []
                    document.addSubview(host.view)
                    rows.append(host)
                }
                let height = ceil(host.sizeThatFits(in: CGSize(width: width, height: 10000)).height)
                host.view.frame = CGRect(x: 0, y: top, width: width, height: height)
                top += height
            }
            document.setFrameSize(CGSize(width: width, height: max(top, scroll.contentSize.height)))
            let bottom = max(0, top - scroll.contentSize.height)
            let position = pinned.flatMap { id in rows.first(where: { $0.rootView.hint.id == id })?.view.frame.minY }
            let target = position.map { max(0, $0 - 1) } ?? (browsing ? offset : bottom)
            scroll.contentView.scroll(to: CGPoint(x: 0, y: min(bottom, target)))
            scroll.reflectScrolledClipView(scroll.contentView)
            updateFade()
            if browsing && bottom <= offset + 3 {
                browsing = false
                header?.rootView = makeHeader()
            }
        }
        schedule()
    }

    private func updateFade() {
        guard let layer = scroll.layer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        fade.frame = layer.bounds
        let top: CGFloat = scroll.isFlipped ? 0 : 1
        fade.startPoint = CGPoint(x: 0.5, y: top)
        let depth = 17 / max(1, layer.bounds.height)
        fade.endPoint = CGPoint(x: 0.5, y: top == 0 ? depth : 1 - depth)
        layer.mask = scroll.contentView.bounds.minY > 2 ? fade : nil
    }

    @objc private func didScroll() {
        guard !updating, !compact else { return }
        pinned = nil
        updateFade()
        let away = document.frame.height - scroll.contentView.bounds.maxY > 3
        if browsing != away {
            browsing = away
            header?.rootView = makeHeader()
        }
    }

    func jump() {
        pinned = nil
        stopTimer()
        if !browsing { feed.finish() }
        browsing = false
        render()
    }

    private func schedule() {
        guard feed.pending else { stopTimer(); return }
        guard ticking == nil else { return }
        let delay = feed.delay(at: settings.wordsPerMinute)
        ticking = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            self.ticking = nil
            self.feed.step()
            self.render()
        }
    }

    private func stopTimer() {
        ticking?.cancel()
        ticking = nil
    }

    func hide() {
        stopTimer()
        panel?.orderOut(nil)
        selection = ScreenAnswers.Selection()
        pinned = nil
        lastPlacement = nil
        feed = ReadingFeed()
        rows.forEach { $0.view.removeFromSuperview() }
        rows = []
        collapsed = false
        browsing = false
    }
}
