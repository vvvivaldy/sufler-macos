import CTinyASR
import Foundation

enum SpeechEvent {
    case level(Speaker, Double)
    case partial(Speaker, String)
    case phrase(Utterance)
    case recovered([Utterance])
    case issue(String)
}

/// Carries fractional source frames across audio callbacks, including 44.1 kHz.
struct MonoResampler {
    var rate = 0.0
    private var fraction = 0.0
    private var sum = 0.0
    mutating func process(_ input: [Float], at hz: Double) -> [Float] {
        guard hz.isFinite, (4000...384000).contains(hz) else { return [] }
        if rate != hz {
            rate = hz
            sum = 0
            fraction = 0
        }
        if hz == 16000 { return input }
        var result: [Float] = []
        let step = 16000.0 / hz
        result.reserveCapacity(Int(Double(input.count) * step) + 1)
        for sample in input {
            var remaining = step
            while remaining > 1e-10 {
                let piece = min(remaining, 1 - fraction)
                sum += Double(sample) * piece
                fraction += piece
                remaining -= piece
                if fraction > 1 - 1e-10 {
                    result.append(Float(sum))
                    fraction = 0
                    sum = 0
                }
            }
        }
        return result
    }
}

private struct Recognized: Decodable {
    struct Word: Decodable {
        let text: String
        let join: Bool?
    }
    var type: String
    var words: [Word]?
    var open: [Word]?
    var tail: [Word]?
    var text: String {
        let parts = words ?? ((open ?? []) + (tail ?? []))
        return parts.reduce(into: "") { text, w in
            if !text.isEmpty && w.join != true { text += " " }
            text += w.text
        }.clean
    }
}

private final class StreamDecoder {
    private var session: OpaquePointer
    private let model: OpaquePointer
    private let vocabulary: String
    private var meterSamples = 0
    private var meterEnergy = 0.0
    private var trailingSilence = 0
    private var pauseDetected = false
    private var lastPacket = ProcessInfo.processInfo.systemUptime
    let speaker: Speaker
    private var audio = [Float]()
    private var partial = ""
    private var hypotheses = [String]()
    private let emit: (SpeechEvent) -> Void
    private var reported = false

    init(model: OpaquePointer, speaker: Speaker, vocabulary: String, emit: @escaping (SpeechEvent) -> Void) throws {
        self.model = model
        self.vocabulary = String(vocabulary.prefix(600))
        self.speaker = speaker
        self.emit = emit
        var error = [CChar](repeating: 0, count: 512)
        guard let session = tinyasr_session_new(model, "ru", nil, 3, 1, &error, 512) else {
            throw Issue("Ошибка распознавания: " + String(cString: error))
        }
        self.session = session
        if !vocabulary.isEmpty {
            tinyasr_session_set_context(session, nil, String(vocabulary.prefix(600)), nil, 1.1)
        }
    }

    deinit { tinyasr_session_free(session) }

    func push(_ samples: [Float]) {
        guard !samples.isEmpty else { return }
        lastPacket = ProcessInfo.processInfo.systemUptime
        audio += samples
        // Pass 20 ms frames to the decoder without making the UI refresh
        // four times as often. Preserve the original energy and VAD checks.
        if audio.count < 320 { return }
        meterSamples += audio.count
        meterEnergy += audio.reduce(0.0) { $0 + Double($1 * $1) }
        audio.withUnsafeBufferPointer { decode(tinyasr_session_push(session, $0.baseAddress, $0.count)) }
        audio.removeAll(keepingCapacity: true)
        guard meterSamples >= 1280 else { return }
        let rms = sqrt(meterEnergy / Double(meterSamples))
        emit(.level(speaker, min(1.0, rms * 8)))
        if rms < 0.0015 {
            trailingSilence += meterSamples
        } else {
            trailingSilence = 0
            pauseDetected = false
        }
        meterSamples = 0
        meterEnergy = 0
        // The ASR can wait three seconds for a low-confidence turn. Finalize
        // earlier only when both the VAD and the energy agree on a pause.
        if pauseDetected, trailingSilence >= 10400,
            !partial.isEmpty, QuestionGate.detect(partial) || trailingSilence >= 14400
        {
            finishAndRenew()
        }
    }

    func flushIfInputStopped() {
        // A paused player or Bluetooth route change may stop callbacks instead of sending zero PCM.
        if !partial.isEmpty, ProcessInfo.processInfo.systemUptime - lastPacket > 0.9 { finishAndRenew() }
    }

    private func finishAndRenew() {
        var error = [CChar](repeating: 0, count: 512)
        guard let next = tinyasr_session_new(model, "ru", nil, 3, 1, &error, 512) else { return }
        if !vocabulary.isEmpty { tinyasr_session_set_context(next, nil, vocabulary, nil, 1.1) }
        end()
        tinyasr_session_free(session)
        session = next
        meterSamples = 0
        meterEnergy = 0
        trailingSilence = 0
        pauseDetected = false
        audio.removeAll(keepingCapacity: true)
        partial = ""
        hypotheses.removeAll()
        emit(.partial(speaker, ""))
    }

    func end() {
        if !audio.isEmpty {
            audio.withUnsafeBufferPointer { decode(tinyasr_session_push(session, $0.baseAddress, $0.count)) }
        }
        decode(tinyasr_session_finish(session))
    }

    private func decode(_ raw: UnsafePointer<CChar>?) {
        guard let raw else { return }
        let string = String(cString: raw)
        if string == "[]" { return }
        do {
            for event in try JSONDecoder().decode([Recognized].self, from: Data(string.utf8)) {
                if event.type == "eou" { pauseDetected = true }
                if event.type == "commit" && !event.text.isEmpty {
                    pauseDetected = false
                    let raw = event.text
                    let text = SpeechEndings.repair(raw, hypotheses: hypotheses)
                    hypotheses.removeAll(keepingCapacity: true)
                    emit(.phrase(Utterance(speaker: speaker, text: text, originalText: raw == text ? nil : raw)))
                } else if event.type == "partial", event.text != partial {
                    partial = event.text
                    if partial.isEmpty {
                        hypotheses.removeAll(keepingCapacity: true)
                    } else {
                        if hypotheses.count == 6 { hypotheses.removeFirst() }
                        hypotheses.append(String(partial.suffix(100)))
                    }
                    emit(.partial(speaker, partial))
                }
            }
        } catch {
            if !reported {
                emit(.issue("Не удалось разобрать фрагмент речи."))
                reported = true
            }
        }
    }
}

/// All recognizer access, including shutdown, runs on one queue. One model, two independent sessions.
final class SpeechEngine {
    private let worker = DispatchQueue(label: "sufler.speech", qos: .userInitiated)
    private var model: OpaquePointer?
    private var streams: [Speaker: StreamDecoder] = [:]
    private var stopped = false
    private var renderConverter = MonoResampler()
    private var micConverter = MonoResampler()
    private var echo: EchoCanceller?
    private let microphone: Bool
    private let vocabulary: String
    private var playbackMemory: PlaybackMemory?
    private var acceptAudioAfter: TimeInterval?
    private var sink: (SpeechEvent) -> Void
    private var watchdog: DispatchSourceTimer?
    init(resources: URL, microphone: Bool, vocabulary: String = "", emit: @escaping (SpeechEvent) -> Void) throws {
        self.microphone = microphone
        self.vocabulary = vocabulary
        self.sink = emit
        let vad = resources.appendingPathComponent("vad.onnx").path
        let asr = resources.appendingPathComponent("ru.tzf").path
        var error = [CChar](repeating: 0, count: 512)
        guard let model = tinyasr_load_file(asr, vad, &error, 512) else {
            throw Issue("Не удалось открыть встроенную модель речи. " + String(cString: error))
        }
        // Share one extra worker between both channels. The same full
        // context beam runs, with no change to recognition settings.
        tinyasr_set_threads(model, 2)
        self.model = model
        try openDecoders()
        let timer = DispatchSource.makeTimerSource(queue: worker)
        timer.schedule(deadline: .now() + 1, repeating: 0.25)
        timer.setEventHandler { [weak self] in
            guard let self, !self.stopped else { return }
            self.playbackMemory?.expire(at: ProcessInfo.processInfo.systemUptime)
            for channel in self.streams.values { channel.flushIfInputStopped() }
        }
        timer.resume()
        watchdog = timer
    }
    deinit {
        watchdog?.cancel()
        streams.removeAll()
        tinyasr_free(model)
    }
    private func openDecoders() throws {
        guard let model else { throw Issue("Модель речи недоступна.") }
        echo = microphone ? try EchoCanceller() : nil
        for speaker in microphone ? [Speaker.other, .me] : [.other] {
            streams[speaker] = try StreamDecoder(model: model, speaker: speaker, vocabulary: vocabulary) {
                [weak self] event in self?.deliver(event)
            }
        }
    }

    // The control commands share the audio queue. A new pair of decoders prevents
    // a partial phrase or echo tail from leaking across a pause boundary.
    func pause() {
        let boundary = ProcessInfo.processInfo.systemUptime
        worker.async { [weak self] in
            guard let self, !self.stopped, self.playbackMemory == nil else { return }
            self.streams.removeAll()
            self.echo = nil
            self.renderConverter = MonoResampler()
            self.micConverter = MonoResampler()
            self.playbackMemory = PlaybackMemory()
            self.acceptAudioAfter = boundary
        }
    }

    private var restoring: [Utterance]?
    private func deliver(_ event: SpeechEvent) {
        if restoring != nil {
            if case .phrase(let line) = event { restoring?.append(line) }
        } else { sink(event) }
    }

    func resume(rewind: Bool, emit: @escaping (SpeechEvent) -> Void) {
        let boundary = ProcessInfo.processInfo.systemUptime
        worker.async { [weak self] in
            guard let self, !self.stopped, self.playbackMemory != nil else { return }
            self.sink = emit
            self.acceptAudioAfter = boundary
            self.renderConverter = MonoResampler()
            do { try self.openDecoders() } catch {
                self.streams.removeAll()
                self.playbackMemory = nil
                emit(.issue("Не удалось возобновить распознавание. Перезапустите сеанс."))
                return
            }
            let recent = rewind ? self.playbackMemory?.take(at: boundary) : nil
            self.playbackMemory = nil
            guard let recent, !recent.isEmpty else { return }
            // Feed into the live decoder without ending the utterance. This
            // also works when the user resumes in the middle of a question.
            self.restoring = []
            for start in stride(from: 0, to: recent.count, by: 3200) {
                self.streams[.other]?.push(Array(recent[start..<min(start + 3200, recent.count)]))
            }
            let lines = self.restoring ?? []
            self.restoring = nil
            if !lines.isEmpty { emit(.recovered(lines)) }
        }
    }

    func report(_ message: String) {
        worker.async { [weak self] in self?.sink(.issue(message)) }
    }

    func feed(_ samples: [Float], hz: Double, from speaker: Speaker, at time: Double? = nil) {
        let received = ProcessInfo.processInfo.systemUptime
        worker.async { [weak self] in
            guard let self, !self.stopped else { return }
            if let time, let boundary = self.acceptAudioAfter, time < boundary { return }
            if self.playbackMemory != nil {
                if speaker == .other {
                    let mono = self.renderConverter.process(samples, at: hz)
                    self.playbackMemory?.append(mono, at: received)
                }
                return
            }
            switch speaker {
            case .other:
                let playback = self.renderConverter.process(samples, at: hz)
                self.echo?.playback(playback, at: time)
                self.streams[.other]?.push(playback)
            case .me:
                guard let echo = self.echo else { return }
                let mic = self.micConverter.process(samples, at: hz)
                self.streams[.me]?.push(echo.capture(mic, at: time))
            }
        }
    }
    func finish() {
        worker.sync {
            guard !stopped else { return }
            stopped = true
            playbackMemory = nil
            watchdog?.cancel()
            if let echo { streams[.me]?.push(echo.flush()) }
            for s in streams.values { s.end() }
            streams.removeAll()
        }
    }
}
