import AVFoundation
import AudioToolbox
import CoreAudio

/// A private Core Audio process tap. This captures playback, not display pixels.
final class PlaybackTap {
    private var tap = AudioObjectID(kAudioObjectUnknown)
    private var aggregate = AudioObjectID(kAudioObjectUnknown)
    private var io: AudioDeviceIOProcID?
    private let queue = DispatchQueue(label: "sufler.playback", qos: .userInteractive)

    // Core Audio requests permission on the first start of the aggregate
    // device. Do not dereference audio buffers during the permission check.
    static func requestAccess() throws {
        let probe = PlaybackTap()
        defer { probe.stop() }
        try probe.start(onSamples: nil)
    }

    func start(onSamples: (([Float], Double, Double) -> Void)?) throws {
        let description = CATapDescription(monoGlobalTapButExcludeProcesses: [])
        description.uuid = UUID()
        description.name = "Суфлёр · звук приложений"
        description.isPrivate = true
        description.muteBehavior = .unmuted
        try check(AudioHardwareCreateProcessTap(description, &tap), "доступ к звуку")
        do {
            var format = AudioStreamBasicDescription()
            var size = UInt32(MemoryLayout.size(ofValue: format))
            var address = AudioObjectPropertyAddress(
                mSelector: kAudioTapPropertyFormat, mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain)
            try check(AudioObjectGetPropertyData(tap, &address, 0, nil, &size, &format), "формат")
            guard format.mFormatID == kAudioFormatLinearPCM,
                format.mFormatFlags & kAudioFormatFlagIsFloat != 0, format.mBitsPerChannel == 32,
                format.mSampleRate > 0
            else { throw Issue("Неизвестный формат системного звука. Выберите другой аудиовыход.") }
            let entry: [String: Any] = [
                kAudioSubTapUIDKey: description.uuid.uuidString, kAudioSubTapDriftCompensationKey: true,
            ]
            let options: [String: Any] = [
                kAudioAggregateDeviceNameKey: "Суфлёр",
                kAudioAggregateDeviceUIDKey: UUID().uuidString,
                kAudioAggregateDeviceIsPrivateKey: true,
                kAudioAggregateDeviceTapAutoStartKey: false,
                kAudioAggregateDeviceTapListKey: [entry],
            ]
            try check(
                AudioHardwareCreateAggregateDevice(options as CFDictionary, &aggregate), "временное аудиоустройство")
            var hz = format.mSampleRate
            var rateSize = UInt32(MemoryLayout<Double>.size)
            address.mSelector = kAudioDevicePropertyNominalSampleRate
            if AudioObjectGetPropertyData(aggregate, &address, 0, nil, &rateSize, &hz) != noErr || hz == 0 {
                hz = format.mSampleRate
            }
            let rate = hz
            let status = AudioDeviceCreateIOProcIDWithBlock(&io, aggregate, queue) { _, input, inputTime, _, _ in
                guard let onSamples else { return }
                let list = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
                guard let first = list.first, let data = first.mData else { return }
                let channels = max(1, Int(first.mNumberChannels))
                let count = Int(first.mDataByteSize) / MemoryLayout<Float>.size / channels
                guard count > 0 else { return }
                let stamp = inputTime.pointee
                let time =
                    stamp.mFlags.contains(.hostTimeValid) && stamp.mHostTime > 0
                    ? AVAudioTime.seconds(forHostTime: stamp.mHostTime)
                    : AVAudioTime.seconds(forHostTime: mach_absolute_time()) - Double(count) / rate
                let samples = data.assumingMemoryBound(to: Float.self)
                if channels == 1 {
                    onSamples(Array(UnsafeBufferPointer(start: samples, count: count)), rate, time)
                } else {
                    var mono = [Float](repeating: 0, count: count)
                    for i in 0..<count { mono[i] = (samples[i * channels] + samples[i * channels + 1]) * 0.5 }
                    onSamples(mono, rate, time)
                }
            }
            try check(status, "подключение")
            try check(AudioDeviceStart(aggregate, io), "запуск")
        } catch {
            stop()
            throw error
        }
    }

    private func check(_ code: OSStatus, _ step: String) throws {
        if code != noErr {
            throw Issue(
                "Не удалось включить звук приложений (\(step), \(code)). Разрешите «Суфлёру» запись системного аудио в настройках конфиденциальности macOS и перезапустите приложение."
            )
        }
    }

    func stop() {
        if let io {
            AudioDeviceStop(aggregate, io)
            AudioDeviceDestroyIOProcID(aggregate, io)
            self.io = nil
        }
        if aggregate != kAudioObjectUnknown {
            AudioHardwareDestroyAggregateDevice(aggregate)
            aggregate = kAudioObjectUnknown
        }
        if tap != kAudioObjectUnknown {
            AudioHardwareDestroyProcessTap(tap)
            tap = kAudioObjectUnknown
        }
    }
    deinit { stop() }
}

final class VoiceInput {
    private let engine = AVAudioEngine()
    private var tapped = false
    private var observer: NSObjectProtocol?
    private let control = DispatchQueue(label: "sufler.mic")
    private var ended = false

    func start(receiver: @escaping ([Float], Double, Double) -> Void, problem: @escaping (String) -> Void) throws {
        try control.sync { try install(receiver) }
        observer = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil
        ) { [weak self] _ in
            self?.control.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                guard let self, !self.ended else { return }
                self.uninstall()
                do { try self.install(receiver) } catch { problem("Микрофон отключён. Проверьте устройство ввода.") }
            }
        }
    }

    private func install(_ receiver: @escaping ([Float], Double, Double) -> Void) throws {
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.channelCount > 0, format.sampleRate > 0, format.commonFormat == .pcmFormatFloat32 else {
            throw Issue("Проверьте доступность микрофона и устройство ввода.")
        }
        input.installTap(onBus: 0, bufferSize: 1024, format: nil) { buffer, stamp in
            let n = Int(buffer.frameLength)
            guard n > 0, let data = buffer.floatChannelData?[0] else { return }
            let stride = buffer.stride
            let samples =
                stride == 1 ? Array(UnsafeBufferPointer(start: data, count: n)) : (0..<n).map { data[$0 * stride] }
            let rate = buffer.format.sampleRate
            let time =
                stamp.isHostTimeValid && stamp.hostTime > 0
                ? AVAudioTime.seconds(forHostTime: stamp.hostTime)
                : AVAudioTime.seconds(forHostTime: mach_absolute_time()) - Double(n) / rate
            receiver(samples, rate, time)
        }
        tapped = true
        engine.prepare()
        do { try engine.start() } catch {
            uninstall()
            throw error
        }
    }

    private func uninstall() {
        if tapped {
            engine.inputNode.removeTap(onBus: 0)
            tapped = false
        }
        engine.stop()
    }

    func stop() {
        if let observer {
            NotificationCenter.default.removeObserver(observer)
            self.observer = nil
        }
        control.sync {
            ended = true
            uninstall()
        }
    }
}

/// All audio is kept in memory. Ending the session flushes pending last words before saving.
final class AudioInput {
    private let tap = PlaybackTap()
    private var microphone: VoiceInput?
    private let engine: SpeechEngine
    init(mic: Bool, vocabulary: String, emit: @escaping (SpeechEvent) -> Void) throws {
        guard let resources = Bundle.main.resourceURL else { throw Issue("Откройте приложение из пакета .app.") }
        engine = try SpeechEngine(resources: resources, microphone: mic, vocabulary: vocabulary, emit: emit)
        if mic {
            let input = VoiceInput()
            do {
                try input.start(
                    receiver: { [engine] in engine.feed($0, hz: $1, from: .me, at: $2) },
                    problem: { [engine] in engine.report($0) })
                microphone = input
            } catch {
                input.stop()
                emit(.issue("Микрофон недоступен. Учитывается только речь собеседника."))
            }
        }
        do {
            try tap.start { [engine] samples, rate, time in engine.feed(samples, hz: rate, from: .other, at: time) }
        } catch {
            microphone?.stop()
            throw error
        }
    }

    func pause() { engine.pause() }
    func resume(rewind: Bool, emit: @escaping (SpeechEvent) -> Void) { engine.resume(rewind: rewind, emit: emit) }

    func stop() {
        tap.stop()
        microphone?.stop()
        microphone = nil
        engine.finish()
    }
}
