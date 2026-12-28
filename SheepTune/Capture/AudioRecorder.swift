@preconcurrency import AVFoundation
import AudioToolbox
import CoreAudio
import Foundation

nonisolated struct AudioInputDevice: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
}

/// Core Audio input-device discovery and UID-to-device resolution. UIDs are
/// stable across launches; the numeric AudioDeviceID values are not.
nonisolated enum AudioInputDevices {
    static var available: [AudioInputDevice] {
        allDeviceIDs()
            .filter(hasInputChannels)
            .compactMap { deviceID in
                guard let uid = stringProperty(
                    deviceID: deviceID,
                    selector: kAudioDevicePropertyDeviceUID
                ),
                let name = stringProperty(
                    deviceID: deviceID,
                    selector: kAudioObjectPropertyName
                ) else { return nil }
                return AudioInputDevice(id: uid, name: name)
            }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    static var systemDefault: AudioInputDevice? {
        guard let deviceID = defaultDeviceID(),
              hasInputChannels(deviceID),
              let uid = stringProperty(deviceID: deviceID, selector: kAudioDevicePropertyDeviceUID),
              let name = stringProperty(deviceID: deviceID, selector: kAudioObjectPropertyName)
        else { return nil }
        return AudioInputDevice(id: uid, name: name)
    }

    /// Returns the preferred input when present, otherwise the current macOS
    /// default. This lookup happens immediately before every recording.
    static func resolve(preferredUID: String?) -> AudioDeviceID? {
        let inputs = allDeviceIDs().filter(hasInputChannels)
        if let preferredUID,
           let preferred = inputs.first(where: {
               stringProperty(deviceID: $0, selector: kAudioDevicePropertyDeviceUID) == preferredUID
           }) {
            return preferred
        }

        guard let defaultID = defaultDeviceID(), inputs.contains(defaultID) else {
            return nil
        }
        return defaultID
    }

    private static func allDeviceIDs() -> [AudioDeviceID] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var dataSize: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &dataSize
        ) == noErr else { return [] }

        let count = Int(dataSize) / MemoryLayout<AudioDeviceID>.size
        var devices = [AudioDeviceID](repeating: 0, count: count)
        let status = devices.withUnsafeMutableBytes { bytes in
            AudioObjectGetPropertyData(
                AudioObjectID(kAudioObjectSystemObject),
                &address,
                0,
                nil,
                &dataSize,
                bytes.baseAddress!
            )
        }
        return status == noErr ? devices : []
    }

    private static func defaultDeviceID() -> AudioDeviceID? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var deviceID = AudioDeviceID(kAudioObjectUnknown)
        var dataSize = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &dataSize,
            &deviceID
        )
        return status == noErr && deviceID != kAudioObjectUnknown ? deviceID : nil
    }

    private static func hasInputChannels(_ deviceID: AudioDeviceID) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: kAudioDevicePropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain
        )
        var dataSize: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(deviceID, &address, 0, nil, &dataSize) == noErr,
              dataSize >= MemoryLayout<AudioBufferList>.size
        else { return false }

        let storage = UnsafeMutableRawPointer.allocate(
            byteCount: Int(dataSize),
            alignment: MemoryLayout<AudioBufferList>.alignment
        )
        defer { storage.deallocate() }
        guard AudioObjectGetPropertyData(deviceID, &address, 0, nil, &dataSize, storage) == noErr else {
            return false
        }

        let bufferList = storage.assumingMemoryBound(to: AudioBufferList.self)
        return UnsafeMutableAudioBufferListPointer(bufferList).contains {
            $0.mNumberChannels > 0
        }
    }

    private static func stringProperty(
        deviceID: AudioDeviceID,
        selector: AudioObjectPropertySelector
    ) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var value: CFString?
        var dataSize = UInt32(MemoryLayout<CFString?>.size)
        let status = withUnsafeMutablePointer(to: &value) { pointer in
            AudioObjectGetPropertyData(deviceID, &address, 0, nil, &dataSize, pointer)
        }
        return status == noErr ? value as String? : nil
    }
}

/// Captures microphone audio and hands back 16 kHz mono float samples, the
/// format every transcription engine here wants.
///
/// This type must not inherit the target's default `MainActor` isolation.
/// Core Audio invokes the input callback on a realtime audio thread; an
/// actor-isolated callback traps in Swift's executor check before processing
/// its first buffer.
nonisolated final class AudioRecorder {
    static let sampleRate: Double = 16_000
    /// Anything shorter than this is almost certainly a stray keypress.
    static let minimumDuration: TimeInterval = 0.25
    /// Matches the ceiling Wispr Flow uses; keeps a runaway session bounded.
    static let maximumDuration: TimeInterval = 300

    private let sink = SampleSink()
    private var session: InputCaptureSession?

    /// Most recent RMS level, 0...1, for the overlay meter.
    var level: Float { sink.level }

    var capturedDuration: TimeInterval {
        Double(sink.count) / Self.sampleRate
    }

    func start(preferredDeviceUID: String? = nil) throws {
        guard session == nil else { return }

        sink.reset()

        guard let deviceID = AudioInputDevices.resolve(preferredUID: preferredDeviceUID) else {
            throw AudioRecorderError.noInputDevice
        }
        guard let targetFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: Self.sampleRate,
            channels: 1,
            interleaved: false
        ) else {
            throw AudioRecorderError.formatUnavailable
        }

        let session = try InputCaptureSession(
            deviceID: deviceID,
            converter: AudioBufferConverter(targetFormat: targetFormat),
            sink: sink
        )
        try session.start()
        self.session = session
    }

    /// Stops capture and returns everything recorded since `start()`.
    @discardableResult
    func stop() -> [Float] {
        guard let session else { return [] }
        session.stop()
        self.session = nil
        return sink.drain()
    }

    func cancel() {
        _ = stop()
        sink.reset()
    }
}

/// An input-only AUHAL bound to one device for one recording.
///
/// AVAudioEngine is unsuitable here: on macOS its input and output nodes share
/// a single AUHAL, so selecting a microphone also retargets output to a device
/// with no output streams, and Core Audio then silently fails to start I/O.
private nonisolated final class InputCaptureSession: @unchecked Sendable {
    private let unit: AudioUnit
    private let buffer: AVAudioPCMBuffer
    private let converter: AudioBufferConverter
    private let sink: SampleSink
    private var isRunning = false

    private static let inputBus: AudioUnitElement = 1
    private static let outputBus: AudioUnitElement = 0

    init(deviceID: AudioDeviceID, converter: AudioBufferConverter, sink: SampleSink) throws {
        var description = AudioComponentDescription(
            componentType: kAudioUnitType_Output,
            componentSubType: kAudioUnitSubType_HALOutput,
            componentManufacturer: kAudioUnitManufacturer_Apple,
            componentFlags: 0,
            componentFlagsMask: 0
        )
        guard let component = AudioComponentFindNext(nil, &description) else {
            throw AudioRecorderError.inputUnavailable
        }
        var instance: AudioUnit?
        guard AudioComponentInstanceNew(component, &instance) == noErr, let unit = instance else {
            throw AudioRecorderError.inputUnavailable
        }

        do {
            var enableInput: UInt32 = 1
            try Self.set(unit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Input, Self.inputBus, &enableInput)
            var disableOutput: UInt32 = 0
            try Self.set(unit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Output, Self.outputBus, &disableOutput)

            var device = deviceID
            do {
                try Self.set(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &device)
            } catch let AudioRecorderError.coreAudio(status) {
                throw AudioRecorderError.deviceSelectionFailed(status)
            }

            // AUHAL does not resample input, so the client side must run at
            // the device's rate. Asking for one channel takes the first one.
            var deviceFormat = AudioStreamBasicDescription()
            try Self.get(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, Self.inputBus, &deviceFormat)
            guard deviceFormat.mSampleRate > 0, deviceFormat.mChannelsPerFrame > 0,
                  let clientFormat = AVAudioFormat(
                      commonFormat: .pcmFormatFloat32,
                      sampleRate: deviceFormat.mSampleRate,
                      channels: 1,
                      interleaved: false
                  )
            else { throw AudioRecorderError.inputUnavailable }
            var clientDescription = clientFormat.streamDescription.pointee
            try Self.set(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, Self.inputBus, &clientDescription)

            var maxFrames: UInt32 = 0
            try Self.get(unit, kAudioUnitProperty_MaximumFramesPerSlice, kAudioUnitScope_Global, 0, &maxFrames)
            guard let buffer = AVAudioPCMBuffer(
                pcmFormat: clientFormat,
                frameCapacity: max(maxFrames, 4096)
            ) else { throw AudioRecorderError.formatUnavailable }

            self.unit = unit
            self.buffer = buffer
            self.converter = converter
            self.sink = sink
        } catch {
            AudioComponentInstanceDispose(unit)
            throw error
        }
    }

    deinit {
        stop()
        AudioComponentInstanceDispose(unit)
    }

    func start() throws {
        // The unit is torn down in `stop()` (via AudioOutputUnitStop, which
        // waits for the I/O thread) before this object can be released.
        var callback = AURenderCallbackStruct(
            inputProc: { refCon, flags, timeStamp, bus, frames, _ in
                Unmanaged<InputCaptureSession>.fromOpaque(refCon)
                    .takeUnretainedValue()
                    .render(flags: flags, timeStamp: timeStamp, bus: bus, frames: frames)
            },
            inputProcRefCon: Unmanaged.passUnretained(self).toOpaque()
        )
        try Self.set(unit, kAudioOutputUnitProperty_SetInputCallback, kAudioUnitScope_Global, 0, &callback)

        var status = AudioUnitInitialize(unit)
        guard status == noErr else { throw AudioRecorderError.startFailed(status) }
        status = AudioOutputUnitStart(unit)
        guard status == noErr else {
            AudioUnitUninitialize(unit)
            throw AudioRecorderError.startFailed(status)
        }
        isRunning = true
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        AudioOutputUnitStop(unit)
        AudioUnitUninitialize(unit)
    }

    private func render(
        flags: UnsafeMutablePointer<AudioUnitRenderActionFlags>,
        timeStamp: UnsafePointer<AudioTimeStamp>,
        bus: UInt32,
        frames: UInt32
    ) -> OSStatus {
        guard frames <= buffer.frameCapacity,
              let channel = buffer.floatChannelData?[0]
        else { return kAudioUnitErr_TooManyFramesToProcess }

        // AUHAL rejects AVAudioPCMBuffer's own list with -50, so render into
        // a plain list that points at the same storage.
        var bufferList = AudioBufferList(
            mNumberBuffers: 1,
            mBuffers: AudioBuffer(
                mNumberChannels: 1,
                mDataByteSize: frames * UInt32(MemoryLayout<Float>.size),
                mData: UnsafeMutableRawPointer(channel)
            )
        )
        let status = AudioUnitRender(unit, flags, timeStamp, bus, frames, &bufferList)
        guard status == noErr else { return status }
        buffer.frameLength = frames

        if let output = converter.convert(buffer),
           output.frameLength > 0,
           let channel = output.floatChannelData?[0] {
            sink.append(UnsafeBufferPointer(start: channel, count: Int(output.frameLength)))
        }
        return noErr
    }

    private static func set<T: BitwiseCopyable>(
        _ unit: AudioUnit,
        _ property: AudioUnitPropertyID,
        _ scope: AudioUnitScope,
        _ element: AudioUnitElement,
        _ value: inout T
    ) throws {
        let status = AudioUnitSetProperty(unit, property, scope, element, &value, UInt32(MemoryLayout<T>.size))
        guard status == noErr else { throw AudioRecorderError.coreAudio(status) }
    }

    private static func get<T: BitwiseCopyable>(
        _ unit: AudioUnit,
        _ property: AudioUnitPropertyID,
        _ scope: AudioUnitScope,
        _ element: AudioUnitElement,
        _ value: inout T
    ) throws {
        var size = UInt32(MemoryLayout<T>.size)
        let status = AudioUnitGetProperty(unit, property, scope, element, &value, &size)
        guard status == noErr else { throw AudioRecorderError.coreAudio(status) }
    }
}

/// Converts the actual format delivered by the input tap. A route change can
/// alter that format between recordings, so the converter is rebuilt whenever
/// the callback's format differs from the cached one.
private nonisolated final class AudioBufferConverter: @unchecked Sendable {
    private let targetFormat: AVAudioFormat
    private var converter: AVAudioConverter?

    init(targetFormat: AVAudioFormat) {
        self.targetFormat = targetFormat
    }

    func convert(_ input: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        let inputFormat = input.format
        if converter?.inputFormat.isEqual(inputFormat) != true {
            converter = AVAudioConverter(from: inputFormat, to: targetFormat)
            converter?.reset()
        }
        guard let converter else { return nil }

        let ratio = targetFormat.sampleRate / inputFormat.sampleRate
        let capacity = AVAudioFrameCount(ceil(Double(input.frameLength) * ratio)) + 1024
        guard let output = AVAudioPCMBuffer(
            pcmFormat: targetFormat,
            frameCapacity: capacity
        ) else { return nil }

        let converterInput = ConverterInput(buffer: input)
        var conversionError: NSError?
        let status = converter.convert(to: output, error: &conversionError) { _, statusOut in
            converterInput.next(status: statusOut)
        }
        return status == .error ? nil : output
    }
}

/// Supplies one tap buffer to AVAudioConverter. Its input block is declared
/// `@Sendable` even though the converter calls it synchronously and serially.
private nonisolated final class ConverterInput: @unchecked Sendable {
    private let buffer: AVAudioPCMBuffer
    private var consumed = false

    init(buffer: AVAudioPCMBuffer) {
        self.buffer = buffer
    }

    func next(status: UnsafeMutablePointer<AVAudioConverterInputStatus>) -> AVAudioBuffer? {
        guard !consumed else {
            status.pointee = .noDataNow
            return nil
        }
        consumed = true
        status.pointee = .haveData
        return buffer
    }
}

nonisolated enum AudioRecorderError: LocalizedError {
    case noInputDevice
    case inputUnavailable
    case deviceSelectionFailed(OSStatus)
    case formatUnavailable
    case startFailed(OSStatus)
    case coreAudio(OSStatus)
    case tooShort

    var errorDescription: String? {
        switch self {
        case .noInputDevice:
            "No microphone is available."
        case .inputUnavailable:
            "The selected microphone is not ready."
        case let .deviceSelectionFailed(status):
            "Could not select the microphone (Core Audio error \(status))."
        case .formatUnavailable:
            "Could not set up 16 kHz audio conversion."
        case let .startFailed(status):
            "The microphone failed to start (Core Audio error \(status))."
        case let .coreAudio(status):
            "Could not configure the microphone (Core Audio error \(status))."
        case .tooShort:
            "That was too short to transcribe."
        }
    }
}

/// Lock-guarded sample accumulator. The audio tap runs on a realtime thread, so
/// it must not touch main-actor state.
private nonisolated final class SampleSink: @unchecked Sendable {
    private let lock = NSLock()
    private var samples: [Float] = []
    private var currentLevel: Float = 0

    private static let maxSamples = Int(AudioRecorder.sampleRate * AudioRecorder.maximumDuration)

    var level: Float {
        lock.withLock { currentLevel }
    }

    var count: Int {
        lock.withLock { samples.count }
    }

    func append(_ incoming: UnsafeBufferPointer<Float>) {
        var sumOfSquares: Float = 0
        for value in incoming {
            sumOfSquares += value * value
        }
        let rms = incoming.isEmpty ? 0 : (sumOfSquares / Float(incoming.count)).squareRoot()

        lock.withLock {
            if samples.count < Self.maxSamples {
                samples.append(contentsOf: incoming)
            }
            // Smooth the meter so it reads like a level, not a waveform.
            currentLevel = max(rms, currentLevel * 0.75)
        }
    }

    func drain() -> [Float] {
        lock.withLock {
            let result = samples
            samples = []
            currentLevel = 0
            return result
        }
    }

    func reset() {
        lock.withLock {
            samples = []
            currentLevel = 0
        }
    }
}
