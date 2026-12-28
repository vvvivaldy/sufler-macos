import CoreMedia
import CoreVideo
import CoreGraphics
import CoreImage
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
    static func copy(_ buffer: CVPixelBuffer, area: CGRect, contentSize: CGSize) -> CGImage? {
        guard CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_32BGRA else { return nil }
        let region = area.intersection(whole)
        guard !region.isNull, !region.isEmpty else { return nil }
        // The extra column pair in the output surface is not part of the window.
        let w = contentSize.width, h = contentSize.height
        guard w > 0, h > 0, w <= CGFloat(CVPixelBufferGetWidth(buffer)),
              h <= CGFloat(CVPixelBufferGetHeight(buffer)) else { return nil }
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

    // A small crop can contain 6–9 px letterforms. Scale only the
    // OCR input; neither the retained JPEG nor the selection grows.
    private static let renderer = CIContext(options: [.cacheIntermediates: false])

    private static func readable(_ image: CGImage) -> CGImage {
        let side = max(image.width, image.height)
        guard side < 900 else { return image }
        let narrow = min(image.width, image.height) * 2 < side
        let scale = min(narrow ? 3 : 2, 924 / CGFloat(side))
        let enlarged = CIImage(cgImage: image).applyingFilter("CILanczosScaleTransform",
            parameters: [kCIInputScaleKey: scale, kCIInputAspectRatioKey: 1])
        return renderer.createCGImage(enlarged, from: enlarged.extent) ?? image
    }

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
        let source = readable(frame)
        try VNImageRequestHandler(cgImage: source, options: [:]).perform([request])
        // A single row can be split into several observations by a
        // change in typeface or language. Join adjacent pieces, not columns.
        var rows: [(String, CGRect)] = []
        var uncertain: [(String, CGRect)] = []
        for observation in request.results ?? [] {
            guard let candidate = observation.topCandidates(1).first, candidate.confidence >= 0.25 else { continue }
            let line = candidate.string.compactSpaces
            let box = VNImageRectForNormalizedRect(observation.boundingBox, frame.width, frame.height)
            if line.count >= 6, box.height < 25, line.contains(where: \.isLetter),
               candidate.confidence <= 0.55 || box.width / CGFloat(line.count) < 5.2 {
                let part = ScreenPage.content(line)
                if !part.isEmpty { uncertain.append((part, box)) }
            }
            // Vision may enumerate the left half, a wrapped line below
            // it, and only then the right half of the first line.
            if let i = rows.lastIndex(where: { _, last in
                let gap = max(last.minX, box.minX) - min(last.maxX, box.maxX)
                return abs(last.midY - box.midY) < min(last.height, box.height) * 0.48
                    && gap > -min(last.width, box.width) * 0.4 && gap < max(last.height, box.height) * 1.4
            }) {
                let (prior, last) = rows[i]
                rows[i] = (last.minX < box.minX ? prior + " " + line : line + " " + prior, last.union(box))
            } else {
                rows.append((line, box))
            }
        }
        let slide = restoreHeading(withoutGhosts(rows, frame: frame), frame: frame)
        let pageRows = excludingBadges(slide, size: CGSize(width: frame.width, height: frame.height))
        let content = document(pageRows, height: CGFloat(frame.height))
        let text = String(ScreenPage.content(content.joined(separator: "\n")).prefix(4800))
        var page = ScreenPage(text: text, image: jpeg(frame))
        if !uncertain.isEmpty {
            let questions = page.tasks.map(\.text).joined(separator: "\n")
            // Give the model a close-up only for a tiny, uncertain
            // question. Never enlarge or include unrelated controls.
            let regions = uncertain.filter { questions.contains($0.0) }.map { _, box in
                rows.first { $0.1.contains(box) }?.1 ?? box
            }
            if var area = regions.first {
                for box in regions.dropFirst() {
                    let combined = area.union(box)
                    if combined.height <= max(120, 0.25 * CGFloat(frame.height)) { area = combined }
                }
                let region = CGRect(x: area.minX, y: CGFloat(frame.height) - area.maxY,
                                    width: area.width, height: area.height)
                    .insetBy(dx: -6, dy: -4).integral
                    .intersection(CGRect(x: 0, y: 0, width: frame.width, height: frame.height))
                if let crop = frame.cropping(to: region) {
                    let scale = min(4, 1250 / CGFloat(crop.width))
                    let source = CIImage(cgImage: crop).applyingFilter("CILanczosScaleTransform",
                        parameters: [kCIInputScaleKey: scale, kCIInputAspectRatioKey: 1])
                    if let image = renderer.createCGImage(source, from: source.extent) { page.textDetail = jpeg(image) }
                }
            }
        }
        return page
    }

    /// During a crossfade Vision may find a faint, clipped word from
    /// the outgoing slide between the rows of the new one. Check only
    /// small, inset fragments between two aligned, high-contrast rows.
    private static func withoutGhosts(_ rows: [(String, CGRect)], frame: CGImage) -> [(String, CGRect)] {
        guard rows.count >= 3 else { return rows }
        func contrast(_ box: CGRect) -> Int {
            let rect = CGRect(x: box.minX, y: CGFloat(frame.height) - box.maxY,
                              width: box.width, height: box.height)
            guard let band = frame.cropping(to: rect),
                  let ctx = CGContext(data: nil, width: 80, height: 20, bitsPerComponent: 8, bytesPerRow: 80,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0),
                  let pixels = ctx.data?.assumingMemoryBound(to: UInt8.self) else { return 255 }
            ctx.draw(band, in: CGRect(x: 0, y: 0, width: 80, height: 20))
            let values = UnsafeBufferPointer(start: pixels, count: 1600)
            return Int(values.max() ?? 255) - Int(values.min() ?? 0)
        }
        return rows.indices.compactMap { i in
            let (line, box) = rows[i]
            guard i > 0, i < rows.count - 1, (5...24).contains(line.count), line.allSatisfy(\.isLowercase)
            else { return rows[i] }
            let a = rows[i - 1].1, b = rows[i + 1].1
            let h = min(a.height, b.height)
            if box.height < h * 0.75, a.midY > box.midY, box.midY > b.midY,
               abs(a.minX - b.minX) < h, box.minX > a.minX + 3 * h,
               contrast(box) < 25, contrast(a) > 95, contrast(b) > 95 { return nil }
            return rows[i]
        }
    }

    /// Vision occasionally omits a whole line of a large, widely spaced
    /// title. Only re-read an empty band between two aligned lines below
    /// an explicit exercise label. Never infer missing text from history.
    static func restoreHeading(_ rows: [(String, CGRect)], frame: CGImage) -> [(String, CGRect)] {
        guard let label = rows.firstIndex(where: { ScreenPage.isLabel($0.0) }),
              rows.count >= label + 3 else { return rows }
        let heading = rows[label + 1]
        let labelBox = rows[label].1
        let h = heading.1.height
        guard h >= 14, heading.0.count <= 64, !ScreenPage.startsTask(heading.0),
              abs(heading.1.minX - labelBox.minX) < 1.6 * h,
              !heading.0.contains("?") else { return rows }
        var result = rows
        // Text drawn over the label itself is not a shared condition.
        if labelBox.maxY >= CGFloat(frame.height) * 0.82 {
            result.removeAll { line, box in
                box.midY > labelBox.midY && box.minY < labelBox.maxY && box.height < h * 0.85
            }
        }
        for i in (label + 2)..<min(label + 5, rows.count) {
            let (top, a) = rows[i - 1], (bottom, b) = rows[i]
            guard abs(a.minX - b.minX) < h, abs(a.height - b.height) < h * 0.5,
                  !top.contains("?"), !ScreenPage.startsTask(bottom) else { break }
            let gap = a.minY - b.maxY
            guard gap > 1.15 * h, gap < 4.5 * h else { continue }
            let area = CGRect(x: min(a.minX, b.minX) - h * 0.6, y: CGFloat(frame.height) - a.minY + 2,
                              width: max(a.width, b.width) + h * 1.5, height: gap - 4)
                .integral.intersection(CGRect(x: 0, y: 0, width: frame.width, height: frame.height))
            guard let band = frame.cropping(to: area) else { break }
            let request = VNRecognizeTextRequest()
            request.recognitionLanguages = recognitionLanguages
            request.recognitionLevel = .accurate
            request.minimumTextHeight = 0.12
            try? VNImageRequestHandler(cgImage: readable(band), options: [:]).perform([request])
            guard let match = request.results?.first, let candidate = match.topCandidates(1).first,
                  candidate.confidence >= 0.45, candidate.string.contains(where: \.isLetter),
                  let target = result.firstIndex(where: { $0.1 == b }) else { break }
            let rect = VNImageRectForNormalizedRect(match.boundingBox, band.width, band.height)
                .offsetBy(dx: area.minX, dy: CGFloat(frame.height) - area.maxY)
            if abs(a.minX - rect.minX) < h && rect.height > h * 0.5 {
                result.insert((candidate.string.compactSpaces, rect), at: target)
            }
            break
        }
        return result
    }

    // A clipped meeting clock and the room identifier often become one
    // unstable OCR row. Restrict the match to an isolated strip near an edge.
    private static let meetingChrome = try! NSRegularExpression(
        pattern: #"(?i)^(?:.{0,14}?\b[a-z]{2,3}[- ][a-z]{4}-[a-z]{2,3}\b.{0,5}|(?:\d{1,2}:\d\d\s*[|•]?)|.{0,7}(?:демонстрация вкладки|демонстрировать эту \w{1,2}кладку|закрыть доступ|вы показываете экран|you are presenting|sharing this tab|stop sharing)\b.*)$"#)
    private static let partialClock = try! NSRegularExpression(pattern: #"^\d{1,2}\.\d\d$"#)
    private static let cutBadge = try! NSRegularExpression(pattern: #"\([\p{L} ]{0,4}$"#)

    /// Ignore peripheral participant badges and toolbars. Keep centered headings,
    /// quantities, conditions and answer choices, even in a smaller font. A
    /// two-pixel resize on resume must not flip the heading in and out of a key.
    static func excludingBadges(_ rows: [(String, CGRect)], size: CGSize) -> [(String, CGRect)] {
        let prompts = rows.filter { text, box in
            text.count >= 6 && (text.hasSuffix("?") || ScreenPage.startsTask(text))
        }.map(\.1)
        guard !prompts.isEmpty else { return rows }
        let h = prompts.map(\.height).sorted()[prompts.count / 2]
        let body = prompts.reduce(CGRect.null) { $0.union($1) }
        func isolated(_ box: CGRect) -> Bool {
            box.maxY < body.minY - 2.5 * h || box.minY > body.maxY + 2.5 * h ||
                box.minX > body.maxX + h * 5 || box.maxX < body.minX - h * 5
        }
        func matches(_ regex: NSRegularExpression, _ value: String) -> Bool {
            regex.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)) != nil
        }
        let chrome = rows.filter { text, box in
            box.height < h * 0.96 && isolated(box) &&
                (box.midY < size.height * 0.26 || box.midY > size.height * 0.74) &&
                matches(meetingChrome, text)
        }.map(\.1)
        // A toolbar can be read either as a single string or as individual
        // controls. Group only distant, small, horizontally aligned labels.
        let controls = rows.filter { text, box in
            box.midY < size.height * 0.20 && box.height < h * 0.96 && isolated(box) &&
                text.first?.isUppercase == true && text.count <= 25 && !text.contains(where: \.isNumber)
        }.map(\.1)
        return rows.filter { text, box in
            guard box.height < h * 0.96, isolated(box) else { return true }
            if chrome.contains(box) { return false }
            let side = box.midX > size.width * 0.82 || box.midX < size.width * 0.18
            let band = chrome.contains { abs($0.midY - box.midY) < h * 0.7 }
            let edge = min(box.minY, size.height - box.maxY) < h * 0.35
            if side && band && matches(partialClock, text) { return false }
            let words = text.split(whereSeparator: \.isWhitespace)
            guard !ScreenPage.startsTask(text), !ScreenPage.visual(text),
                  !text.contains(")"),
                  !words.contains(where: { ["не", "без", "кроме", "если"].contains($0.lowercased()) })
            else { return true }
            if side && (edge || band) && text.count <= 45 && matches(cutBadge, text) {
                let name = band ? text.dropFirst() : text[...]
                if !name.contains(where: \.isNumber) { return false }
            }
            guard !text.contains(where: { $0.isNumber || "?!;=+%≥≤<>(".contains($0) }) else { return true }
            if band && (side || text.normalized.contains("meet.google.com")) { return false }
            guard !text.contains(":"), !text.hasSuffix(".") else { return true }
            if box.midY < size.height * 0.2 && controls.count >= 4 &&
                controls.lazy.filter({ abs($0.midY - box.midY) < h * 0.55 }).prefix(4).count == 4 { return false }
            // Several short title-case controls on a single line below the slide.
            if box.midY < size.height * 0.20, box.width > size.width * 0.18,
               words.filter({ $0.first?.isUppercase == true && $0.count <= 12 }).count >= 3 { return false }
            return !(side && box.height < h * 0.8 && words.count <= 5)
        }
    }

    /// The ribbon is a dense strip of controls separated from the page
    /// by a gap. Its font samples often turn into different words on
    /// consecutive video frames. Do not mix them into the task or its key.
    private static func document(_ rows: [(String, CGRect)], height: CGFloat) -> [String] {
        let controls = ["вставка", "вставить", "разметка", "рассылки", "документ", "рецензирование",
                        "главная", "формат по", "заголовок", "макет", "конструктор"]
        let top = rows.filter { $0.1.midY > height * 0.65 && $0.0.count < 50 }
        let menu = top.filter { row in
            let value = row.0.normalized
            return controls.contains { value.hasPrefix($0) || value.contains(" " + $0 + " ") }
        }
        guard top.count >= 5, menu.count >= 2, let last = menu.map(\.1.minY).min() else {
            return rows.map(\.0)
        }
        let bands = rows.map(\.1).sorted { $0.maxY > $1.maxY }
        var edge = last
        for box in bands where box.minY < last {
            if edge - box.maxY > max(9, box.height * 1.6) {
                return rows.filter { $0.1.midY < edge }.map(\.0)
            }
            edge = min(edge, box.minY)
            if edge < height * 0.64 { break }
        }
        return rows.map(\.0)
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
    private let bytes: [UInt8]
    private let width: Int
    init(_ frame: CGImage) {
        let w = frame.width >= 1440 ? 864 : 512, h = frame.width >= 1440 ? 486 : 288
        width = w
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
        guard let old, old.width == width else { return true }
        // Ignore small compression changes, plus a single thin vertical
        // blinking caret. A replacement digit or sign need not change
        // more than a handful of pixels. Keep spatial evidence for those.
        var left = width, right = 0, top = Int.max, bottom = 0
        var changed = 0, strong = 0
        for i in bytes.indices {
            let delta = abs(Int(bytes[i]) - Int(old.bytes[i]))
            if delta < 32 { continue }
            changed += 1
            if delta < 50 { continue }
            strong += 1
            let x = i % width, y = i / width
            left = min(left, x)
            right = max(right, x)
            top = min(top, y)
            bottom = max(bottom, y)
            if strong >= 3 && right - left > 2 { return true }
        }
        if strong >= 5 && bottom - top >= 4 && right - left <= 2 &&
            strong * 2 >= (bottom - top + 1) * (right - left + 1) {
            return false
        }
        return strong >= 3 || changed >= 12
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
    private var candidate: String?
    private var held: DispatchWorkItem?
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
        held?.cancel()
        held = nil
        candidate = nil
        lastStart = 0
    }

    func accept(_ image: CGImage) {
        let signature = FrameSignature(image)
        guard signature.differs(from: previous) else { return }
        previous = signature
        newest = image
        lastChange = ProcessInfo.processInfo.systemUptime
        held?.cancel()
        held = nil
        schedule()
    }

    private func schedule() {
        guard !busy, newest != nil, scheduled == nil else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let token = generation
        // Overlap OCR and settling. Do not reset a start timer on every
        // frame: a moving participant tile must not starve a static slide.
        let target = max(now + 0.025, lastStart + 0.42)
        let block = DispatchWorkItem { [weak self] in
            guard let self, token == self.generation, let image = self.newest else { return }
            self.scheduled = nil
            self.busy = true
            self.newest = nil
            self.lastStart = ProcessInfo.processInfo.systemUptime
            let changed = self.lastChange
            self.worker.async { [weak self] in
                let result = autoreleasepool { Result { try SlideReader.read(image) } }
                // A complete numbered list already contains strong end
                // markers. One 10 Hz capture interval is enough to observe
                // another frame. Preserve the full typing guard otherwise.
                var settle = 0.21
                if case .success(let page) = result, page.completeList { settle = 0.125 }
                let remaining = max(0, changed + settle - ProcessInfo.processInfo.systemUptime)
                self?.queue.asyncAfter(deadline: .now() + remaining) { [weak self] in
                    guard let self else { return }
                    self.busy = false
                    if token == self.generation { self.consider(result, token: token) }
                    self.schedule()
                }
            }
        }
        scheduled = block
        queue.asyncAfter(deadline: .now() + max(0, target - now), execute: block)
    }

    private func consider(_ result: Result<ScreenPage, Error>, token: UUID) {
        guard case .success(let page) = result else { deliver?(result); return }
        guard !page.obscured else {
            candidate = nil
            return
        }
        let tasks = page.tasks
        let key = tasks.isEmpty ? page.key : tasks.map(\.key).joined(separator: "\n")
        let same = candidate == key
        candidate = key
        // For moving video, compare OCR across frames. No forced timeout
        // that would send a half-written question while typing continues.
        if newest != nil && !same { return }
        let unfinished = tasks.last?.text.last.map { !"?!.=»".contains($0) } ?? false
        if unfinished && !same {
            let item = DispatchWorkItem { [weak self] in
                guard let self, token == self.generation, self.candidate == key else { return }
                self.held = nil
                self.deliver?(result)
            }
            held = item
            queue.asyncAfter(deadline: .now() + 0.52, execute: item)
        } else {
            deliver?(result)
        }
    }
}
