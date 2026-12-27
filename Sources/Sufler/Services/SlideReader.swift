import CoreMedia
import CoreVideo
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import Vision

/// Unit square measured from the top left of the selected window, like SwiftUI
/// drag coordinates and the BGRA rows delivered by ScreenCaptureKit.
enum VideoRegion {
    static let whole = CGRect(x: 0, y: 0, width: 1, height: 1)

    static func drag(from a: CGPoint, to b: CGPoint, in size: CGSize) -> CGRect? {
        guard size.width > 0, size.height > 0 else { return nil }
        let rect = CGRect(x: a.x / size.width, y: a.y / size.height,
                          width: (b.x - a.x) / size.width, height: (b.y - a.y) / size.height)
            .standardized.intersection(whole)
        guard rect.width * size.width >= 24, rect.height * size.height >= 15 else { return nil }
        return rect
    }

    /// Copy only the crop. Never hold the window server's surfaces while OCR
    /// runs, or carry pixels outside the user's selection into image encoding.
    static func copy(_ buffer: CVPixelBuffer, area: CGRect) -> CGImage? {
        guard CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_32BGRA else { return nil }
        let region = area.intersection(whole)
        guard !region.isNull, !region.isEmpty else { return nil }
        let w = CGFloat(CVPixelBufferGetWidth(buffer)), h = CGFloat(CVPixelBufferGetHeight(buffer))
        let left = Int(ceil(region.minX * w)), top = Int(ceil(region.minY * h))
        let width = Int(floor(region.maxX * w)) - left, height = Int(floor(region.maxY * h)) - top
        guard width >= 2, height >= 2,
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
                      | CGBitmapInfo.byteOrder32Little.rawValue),
              let dest = context.data, CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let source = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        for row in 0..<height {
            memcpy(dest + row * context.bytesPerRow, source + (row + top) * stride + left * 4, width * 4)
        }
        return context.makeImage()
    }
}

enum SlideReader {
    private static let recognitionLanguages: [String] = {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        let available = (try? request.supportedRecognitionLanguages()) ?? []
        return ["ru-RU", "en-US"].filter { available.contains($0) }
    }()

    static func warmUp() {
        let context = CGContext(data: nil, width: 480, height: 200, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
        if let frame = context?.makeImage() { _ = try? read(frame) }
    }

    static func read(_ frame: CGImage) throws -> ScreenPage {
        guard recognitionLanguages.contains("ru-RU") else {
            throw Issue("На этой версии macOS недоступно распознавание русского текста с экрана.")
        }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = recognitionLanguages
        request.usesLanguageCorrection = true
        request.minimumTextHeight = 0.008
        try VNImageRequestHandler(cgImage: frame, options: [:]).perform([request])
        let rows = (request.results ?? []).compactMap { observation -> String? in
            guard let candidate = observation.topCandidates(1).first, candidate.confidence >= 0.25 else { return nil }
            return candidate.string.compactSpaces
        }
        let text = ScreenPage.content(String(rows.joined(separator: "\n").prefix(3600)))
        return ScreenPage(text: text, image: jpeg(frame))
    }

    static func jpeg(_ frame: CGImage) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(dest, frame, [kCGImageDestinationLossyCompressionQuality: 0.82] as CFDictionary)
        guard CGImageDestinationFinalize(dest), data.length < 1_500_000 else { return nil }
        return data as Data
    }
}

/// A cheap low-resolution comparison before invoking Vision. Keep text-level
/// de-duplication separate: a participant's moving video isn't a new question.
struct FrameSignature {
    private var bytes: [UInt8]
    init(_ frame: CGImage) {
        let w = 384, h = 216
        var pixels = [UInt8](repeating: 0, count: w * h)
        pixels.withUnsafeMutableBytes { raw in
            let context = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                    bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)
            context?.interpolationQuality = .low
            context?.draw(frame, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        bytes = pixels
    }

    func differs(from old: Self?) -> Bool {
        guard let old else { return true }
        var changes = 0
        for i in bytes.indices where abs(Int(bytes[i]) - Int(old.bytes[i])) > 22 {
            changes += 1
            if changes >= 3 { return true }
        }
        return false
    }
}

/// All state lives on the capture queue. Only one Vision job can be running
/// and at most one newer frame is held. A timer handles completely still slides
/// even if ScreenCaptureKit stops emitting complete frames.
final class SlideScanner {
    private let queue: DispatchQueue
    private let worker = DispatchQueue(label: "sufler.vision", qos: .userInitiated)
    private var previous: FrameSignature?
    private var newest: CGImage?
    private var scheduled: DispatchWorkItem?
    private var generation = UUID()
    private var firstChange: TimeInterval?
    private var lastChange: TimeInterval = 0
    private var lastStart: TimeInterval = 0
    private var busy = false
    private var warm = false
    var deliver: ((Result<ScreenPage, Error>) -> Void)?

    init(queue: DispatchQueue) { self.queue = queue }

    func warmUp() {
        guard !warm else { return }
        warm = true
        worker.async { autoreleasepool { SlideReader.warmUp() } }
    }

    func clear() {
        generation = UUID()
        scheduled?.cancel()
        scheduled = nil
        newest = nil
        previous = nil
        firstChange = nil
        lastStart = 0
    }

    func accept(_ image: CGImage) {
        let signature = FrameSignature(image)
        guard signature.differs(from: previous) else { return }
        previous = signature
        newest = image
        lastChange = ProcessInfo.processInfo.systemUptime
        if firstChange == nil { firstChange = lastChange }
        schedule()
    }

    private func schedule() {
        guard !busy, let since = firstChange else { return }
        scheduled?.cancel()
        let now = ProcessInfo.processInfo.systemUptime
        // On the first change after a still slide, overlap local OCR with
        // the settling interval. Never send an intermediate frame to the
        // model. A burst of changes falls back to the normal bounded rate.
        let overlap = since == lastChange && now >= lastStart + 0.65
        let settled = min(since + 1.0, lastChange + 0.24)
        let target = overlap ? since + 0.06 : max(lastStart + 0.65, settled)
        let token = generation
        let block = DispatchWorkItem { [weak self] in
            guard let self, token == self.generation, let image = self.newest, !self.busy else { return }
            self.busy = true
            if !overlap { self.firstChange = nil }
            self.newest = nil
            let started = ProcessInfo.processInfo.systemUptime
            self.worker.async { [weak self] in
                let result = autoreleasepool { Result { try SlideReader.read(image) } }
                let remaining = max(0, settled - ProcessInfo.processInfo.systemUptime)
                self?.queue.asyncAfter(deadline: .now() + remaining) { [weak self] in
                    guard let self else { return }
                    self.busy = false
                    if token == self.generation, !overlap || self.newest == nil {
                        if overlap { self.firstChange = nil }
                        self.lastStart = started
                        self.deliver?(result)
                    }
                    self.schedule()
                }
            }
        }
        scheduled = block
        queue.asyncAfter(deadline: .now() + max(0, target - now), execute: block)
    }
}
