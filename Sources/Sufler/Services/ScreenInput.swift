import AppKit
import ScreenCaptureKit
import SwiftUI

/// The system picker grants this stream access to one specific window. Never
/// enumerate other windows, fall back to a display or remember a grant on disk.
@MainActor
final class ScreenInput: NSObject, ObservableObject, SCContentSharingPickerObserver {
    @Published private(set) var selecting = false
    @Published private(set) var editing = false
    @Published private(set) var preview: CGImage?
    @Published private(set) var connected = false
    @Published private(set) var area = VideoRegion.whole

    var onPage: ((ScreenPage) -> Void)?
    var onSelecting: ((Bool) -> Void)?
    var onClear: (() -> Void)?
    var onLive: (() -> Void)?
    var onIssue: ((String) -> Void)?
    private var stream: SCStream?
    private var sink: WindowFrames?
    private var windowSize = CGSize.zero
    private var watching = false
    private var activePicker = false
    private var epoch = UUID()
    private var change: Task<Void, Never>?
    private var timeout: Task<Void, Never>?
    private var padded = false

    func select() {
        guard !selecting, !editing, stream == nil else { return }
        selecting = true
        onSelecting?(true)
        let picker = SCContentSharingPicker.shared
        var configuration = SCContentSharingPickerConfiguration()
        configuration.allowedPickerModes = [.singleWindow]
        configuration.excludedBundleIDs = [Bundle.main.bundleIdentifier ?? "io.github.vvvivaldy.Sufler"]
        configuration.allowsChangingSelectedContent = false
        picker.defaultConfiguration = configuration
        picker.add(self)
        picker.isActive = true
        activePicker = true
        picker.present(using: .window)
    }

    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) {
        Task { @MainActor [weak self] in
            if self?.selecting == true && self?.stream == nil { self?.close() }
        }
    }

    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didUpdateWith filter: SCContentFilter,
                                         for stream: SCStream?) {
        Task { @MainActor [weak self] in
            guard let self, self.selecting, self.stream == nil, stream == nil else { return }
            await self.open(filter)
        }
    }

    nonisolated func contentSharingPickerStartDidFailWithError(_ error: Error) {
        Task { @MainActor [weak self] in
            if self?.selecting == true { self?.fail("Не удалось открыть выбор окна. Попробуйте ещё раз.") }
        }
    }

    private func configuration() -> SCStreamConfiguration {
        let c = SCStreamConfiguration()
        c.width = Int(windowSize.width) + (padded ? 2 : 0)
        c.height = Int(windowSize.height)
        // Force a new surface after a pause without stretching the image.
        // ScreenCaptureKit can change its output width by two pixels. Keep
        // the content rectangle and the crop fixed in both configurations.
        c.destinationRect = CGRect(origin: .zero, size: windowSize)
        c.queueDepth = 3
        c.pixelFormat = kCVPixelFormatType_32BGRA
        c.showsCursor = false
        c.capturesAudio = false
        c.ignoreShadowsSingleWindow = true
        c.shouldBeOpaque = true
        c.scalesToFit = true
        c.preservesAspectRatio = false
        c.minimumFrameInterval = CMTime(value: 1, timescale: 10)
        return c
    }

    func open(_ filter: SCContentFilter) async {
        guard stream == nil, filter.style == .window else {
            fail("Выберите отдельное окно звонка.")
            return
        }
        let size = filter.contentRect.size
        guard size.width > 1, size.height > 1 else { fail("Разверните выбранное окно и повторите."); return }
        let scale = min(max(CGFloat(filter.pointPixelScale), 1), 1920 / size.width, 1440 / size.height)
        windowSize = CGSize(width: max(2, Int(size.width * scale) / 2 * 2),
                            height: max(2, Int(size.height * scale) / 2 * 2))
        let output = WindowFrames(contentSize: windowSize)
        let input = SCStream(filter: filter, configuration: configuration(), delegate: output)
        stream = input
        sink = output
        selecting = false
        editing = true
        onSelecting?(true)
        output.stopped = { [weak self, weak input] in
            Task { @MainActor in
                guard let self, let input, self.stream === input else { return }
                self.fail("Окно больше недоступно. Для вопросов с экрана выберите окно заново.")
            }
        }
        updateOutput()
        do {
            try input.addStreamOutput(output, type: .screen, sampleHandlerQueue: output.queue)
            try await input.startCapture()
            if stream !== input { try? await input.stopCapture() }
        } catch {
            if stream === input { fail("Не удалось подключить окно. Выберите открытое окно звонка ещё раз.") }
        }
    }

    func edit() {
        guard connected, !editing else { return }
        editing = true
        onSelecting?(true)
        onClear?()
        updateOutput()
        refresh()
    }

    func use(_ region: CGRect) {
        guard editing, preview != nil, VideoRegion.whole.contains(region), !region.isEmpty else { return }
        area = region
        connected = true
        editing = false
        preview = nil
        onSelecting?(false)
        updateOutput()
        if watching { refresh() }
    }

    func listen() {
        watching = true
        if connected && !editing {
            updateOutput()
            refresh()
        }
    }

    func pause() {
        watching = false
        if editing || selecting { close() }
        else { updateOutput() }
    }

    // The stream stays attached to the same picker grant. Change its output
    // extent on resume so a perfectly static window sends a fresh full frame.
    private func refresh() {
        guard let stream else { return }
        padded.toggle()
        let config = configuration()
        let last = change
        change = Task { [weak self] in
            await last?.value
            guard !Task.isCancelled, self?.stream === stream else { return }
            do { try await stream.updateConfiguration(config) }
            catch {
                if self?.stream === stream { self?.fail("Окно недоступно. Подключите демонстрацию заново.") }
            }
        }
    }

    private func updateOutput() {
        timeout?.cancel()
        let token = UUID()
        epoch = token
        guard let sink else { return }
        if editing {
            timeout = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 7_000_000_000)
                guard !Task.isCancelled, let self, self.epoch == token, self.preview == nil else { return }
                self.fail("Нет изображения. Разверните окно звонка и выберите его снова.")
            }
            sink.set(mode: .preview, area: VideoRegion.whole) { [weak self] event in
                guard let self, self.epoch == token, case .preview(let image) = event else { return }
                self.preview = image
                self.timeout?.cancel()
            }
        } else if connected && watching {
            onLive?()
            sink.set(mode: .live, area: area) { [weak self] event in
                guard let self, self.epoch == token else { return }
                if case .page(let result) = event {
                    switch result {
                    case .success(let page): self.onPage?(page)
                    case .failure(let error):
                        self.fail((error as? Issue)?.message ?? "Ошибка распознавания экрана. Звук продолжает работать.")
                    }
                }
            }
        } else { sink.set(mode: .off, area: area, receive: nil) }
    }

    private func fail(_ message: String) {
        close()
        onIssue?(message)
    }

    func close() {
        let old = stream
        stream = nil
        change?.cancel()
        change = nil
        timeout?.cancel()
        epoch = UUID()
        sink?.set(mode: .off, area: area, receive: nil)
        sink = nil
        if activePicker {
            let picker = SCContentSharingPicker.shared
            picker.remove(self)
            picker.isActive = false
            activePicker = false
        }
        selecting = false
        editing = false
        preview = nil
        connected = false
        area = VideoRegion.whole
        onSelecting?(false)
        onClear?()
        if let old { Task { try? await old.stopCapture() } }
    }
}

private final class WindowFrames: NSObject, SCStreamOutput, SCStreamDelegate {
    enum Mode { case preview, live, off }
    enum Event { case preview(CGImage), page(Result<ScreenPage, Error>) }

    let queue = DispatchQueue(label: "sufler.frames", qos: .userInitiated)
    var stopped: (() -> Void)?
    private let contentSize: CGSize

    init(contentSize: CGSize) {
        self.contentSize = contentSize
    }

    private lazy var scanner = SlideScanner(queue: queue)
    private var mode = Mode.off
    private var area = VideoRegion.whole
    private var receive: (@MainActor (Event) -> Void)?
    private var lastPreview: TimeInterval = 0

    func set(mode: Mode, area: CGRect, receive: (@MainActor (Event) -> Void)?) {
        queue.async { [self] in
            scanner.clear()
            self.area = area
            self.mode = mode
            self.receive = receive
            lastPreview = 0
            if mode == .preview { scanner.warmUp() }
            scanner.deliver = { result in DispatchQueue.main.async { receive?(.page(result)) } }
        }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard mode != .off, type == .screen, sample.isValid,
              let info = (CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false)
                  as? [[SCStreamFrameInfo: Any]])?.first,
              let status = info[.status] as? Int, SCFrameStatus(rawValue: status) == .complete,
              let buffer = sample.imageBuffer else { return }
        if mode == .preview {
            let now = ProcessInfo.processInfo.systemUptime
            guard now - lastPreview > 0.18 else { return }
            lastPreview = now
        }
        guard let image = VideoRegion.copy(buffer, area: area, contentSize: contentSize) else { return }
        if mode == .preview {
            DispatchQueue.main.async { [receive] in receive?(.preview(image)) }
        } else { scanner.accept(image) }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) { stopped?() }
}
