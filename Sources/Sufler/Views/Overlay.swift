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
    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        window.performDrag(with: event)
        moved?(window)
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
                        .foregroundStyle(.white.opacity(0.72)).lineLimit(2)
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

@MainActor
final class OverlayController {
    private(set) var panel: NSPanel?
    private var host: NSHostingController<AnyView>?

    var onClose: (() -> Void)?
    var onDrag: ((UInt32, Double, Double) -> Void)?

    func show(settings: OverlaySettings, hint: Hint?, progress: Bool, preview: Bool, fallback: String?) {
        guard
            let screen = NSScreen.screens.first(where: { $0.displayID == settings.screenID }) ?? NSScreen.main
                ?? NSScreen.screens.first
        else { return }
        if panel == nil {
            let window = NSPanel(
                contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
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
            let content = NSHostingController(rootView: AnyView(EmptyView()))
            content.sizingOptions = []
            window.contentViewController = content
            panel = window
            host = content
        }
        guard let panel, let host else { return }
        panel.ignoresMouseEvents = !preview
        let area = screen.visibleFrame.insetBy(dx: 10, dy: 10)
        let width = min(area.width, hint == nil && fallback == nil ? 152 : settings.width)
        var style = settings
        var size = CGSize(width: width, height: 60)
        repeat {
            let card = PromptCard(settings: style, hint: hint, progress: progress, preview: preview, fallback: fallback)
                .frame(width: width).fixedSize(horizontal: false, vertical: true)
                .overlay(alignment: .topTrailing) {
                    if preview {
                        ZStack(alignment: .topTrailing) {
                            DragArea { [weak self] window in
                                guard let screen = window.screen else { return }
                                let (x, y) = PanelGeometry.position(
                                    window.frame, in: screen.visibleFrame.insetBy(dx: 10, dy: 10))
                                self?.onDrag?(screen.displayID, x, y)
                            }
                            Button { [weak self] in
                                self?.onClose?()
                            } label: {
                                Image(systemName: "xmark.circle.fill").font(.system(size: 16)).foregroundStyle(
                                    .white.opacity(0.8))
                            }.buttonStyle(.plain).padding(14).help("Скрыть окно")
                        }
                    }
                }
            host.rootView = AnyView(card)
            size.height = max(52, ceil(host.sizeThatFits(in: CGSize(width: width, height: 10000)).height))
            style.size -= 2
        } while size.height > area.height && style.size >= 13
        let target = PanelGeometry.place(size, in: area, x: settings.x, y: settings.y)
        panel.setFrame(target, display: true, animate: false)
        if !panel.isVisible { panel.orderFrontRegardless() }
    }

    func hide() { panel?.orderOut(nil) }
}
