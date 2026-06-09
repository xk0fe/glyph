import AVFoundation
import AudioToolbox
import Foundation

@MainActor
final class AudioRecorder: NSObject, ObservableObject, AVAudioRecorderDelegate {
    @Published private(set) var isRecording = false
    private var microphoneRecorder: AVAudioRecorder?
    private var microphoneLiveChunkRecorder: MicrophoneLiveChunkRecorder?
    private var systemAudioRecorder: SystemAudioRecorder?
    private var activeRecording: ActiveRecording?

    func requestMicrophoneAccess() async -> Bool {
        await withCheckedContinuation { continuation in
            AVCaptureDevice.requestAccess(for: .audio) { granted in
                continuation.resume(returning: granted)
            }
        }
    }

    func preflightCapturePermissions() async throws {
        let granted = await requestMicrophoneAccess()
        guard granted else {
            throw LocalScribeError.microphoneDenied
        }
    }

    func start(
        recordingsDirectory: URL,
        onLiveCaptionChunk: @escaping @Sendable (LiveCaptionAudioChunk) -> Void,
        onAudioLevel: @escaping @Sendable (Double) -> Void
    ) async throws -> URL {
        try await preflightCapturePermissions()

        try FileManager.default.createDirectory(
            at: recordingsDirectory,
            withIntermediateDirectories: true
        )

        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withDashSeparatorInDate, .withColonSeparatorInTime]
        let stamp = formatter.string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let outputURL = recordingsDirectory.appendingPathComponent("meeting-\(stamp).m4a")
        let microphoneURL = recordingsDirectory.appendingPathComponent("meeting-\(stamp)-microphone.m4a")
        let systemAudioURL = recordingsDirectory.appendingPathComponent("meeting-\(stamp)-system.caf")
        let liveChunksDirectory = recordingsDirectory.appendingPathComponent("LiveChunks-\(stamp)", isDirectory: true)

        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: 44_100,
            AVNumberOfChannelsKey: 1,
            AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue
        ]

        let microphoneRecorder = try AVAudioRecorder(url: microphoneURL, settings: settings)
        microphoneRecorder.delegate = self
        microphoneRecorder.isMeteringEnabled = true
        microphoneRecorder.prepareToRecord()

        let microphoneLiveChunkRecorder = MicrophoneLiveChunkRecorder(
            liveChunksDirectory: liveChunksDirectory,
            onLiveCaptionChunk: onLiveCaptionChunk,
            onAudioLevel: onAudioLevel
        )
        let systemAudioRecorder = SystemAudioRecorder(
            outputURL: systemAudioURL,
            liveChunksDirectory: liveChunksDirectory,
            onLiveCaptionChunk: onLiveCaptionChunk,
            onAudioLevel: onAudioLevel
        )
        try microphoneLiveChunkRecorder.start()
        do {
            try await systemAudioRecorder.start()
        } catch {
            microphoneLiveChunkRecorder.stop()
            throw error
        }
        microphoneRecorder.record()

        self.microphoneRecorder = microphoneRecorder
        self.microphoneLiveChunkRecorder = microphoneLiveChunkRecorder
        self.systemAudioRecorder = systemAudioRecorder
        self.activeRecording = ActiveRecording(
            outputURL: outputURL,
            microphoneURL: microphoneURL,
            systemAudioURL: systemAudioURL
        )
        isRecording = true
        return outputURL
    }

    func stop() async throws -> URL? {
        guard let activeRecording else { return nil }

        microphoneRecorder?.stop()
        microphoneRecorder = nil
        microphoneLiveChunkRecorder?.stop()
        microphoneLiveChunkRecorder = nil

        let systemRecorder = systemAudioRecorder
        systemAudioRecorder = nil
        self.activeRecording = nil
        isRecording = false

        try await systemRecorder?.stop()
        try await AudioMixer.mix(
            microphoneURL: activeRecording.microphoneURL,
            systemAudioURL: activeRecording.systemAudioURL,
            outputURL: activeRecording.outputURL
        )
        cleanupTemporaryAudio(recording: activeRecording)
        return activeRecording.outputURL
    }

    private func cleanupTemporaryAudio(recording: ActiveRecording) {
        try? FileManager.default.removeItem(at: recording.microphoneURL)
        try? FileManager.default.removeItem(at: recording.systemAudioURL)
    }
}

private struct ActiveRecording {
    let outputURL: URL
    let microphoneURL: URL
    let systemAudioURL: URL
}

private struct SpeechChunker {
    private let sampleRate: Double
    private let startThreshold: Double
    private let endThreshold: Double
    private let minimumSpeechDuration: TimeInterval
    private let trailingSilenceDuration: TimeInterval
    private let maximumChunkDuration: TimeInterval

    private var framesInChunk: AVAudioFramePosition = 0
    private var voicedFramesInChunk: AVAudioFramePosition = 0
    private var trailingSilentFrames: AVAudioFramePosition = 0

    init(
        sampleRate: Double,
        startThreshold: Double = 0.10,
        endThreshold: Double = 0.06,
        minimumSpeechDuration: TimeInterval = 0.28,
        trailingSilenceDuration: TimeInterval = 0.85,
        maximumChunkDuration: TimeInterval = 12
    ) {
        self.sampleRate = sampleRate
        self.startThreshold = startThreshold
        self.endThreshold = endThreshold
        self.minimumSpeechDuration = minimumSpeechDuration
        self.trailingSilenceDuration = trailingSilenceDuration
        self.maximumChunkDuration = maximumChunkDuration
    }

    var shouldEmitCurrentChunk: Bool {
        voicedFramesInChunk >= frames(for: minimumSpeechDuration)
    }

    func shouldStart(level: Double) -> Bool {
        level >= startThreshold
    }

    mutating func recordBuffer(level: Double, frameLength: AVAudioFramePosition) -> Bool {
        framesInChunk += frameLength

        if level >= endThreshold {
            voicedFramesInChunk += frameLength
            trailingSilentFrames = 0
        } else {
            trailingSilentFrames += frameLength
        }

        return framesInChunk >= frames(for: maximumChunkDuration)
            || (shouldEmitCurrentChunk && trailingSilentFrames >= frames(for: trailingSilenceDuration))
    }

    mutating func reset() {
        framesInChunk = 0
        voicedFramesInChunk = 0
        trailingSilentFrames = 0
    }

    private func frames(for duration: TimeInterval) -> AVAudioFramePosition {
        AVAudioFramePosition(sampleRate * duration)
    }
}

private final class MicrophoneLiveChunkRecorder {
    private let liveChunksDirectory: URL
    private let onLiveCaptionChunk: @Sendable (LiveCaptionAudioChunk) -> Void
    private let onAudioLevel: @Sendable (Double) -> Void
    private let engine = AVAudioEngine()
    private var audioFormat: AVAudioFormat?
    private var currentChunk: LiveChunkState?
    private var currentChunkFile: AVAudioFile?
    private var speechChunker: SpeechChunker?
    private var chunkIndex = 0
    private var lastLevelUpdate = Date.distantPast

    init(
        liveChunksDirectory: URL,
        onLiveCaptionChunk: @escaping @Sendable (LiveCaptionAudioChunk) -> Void,
        onAudioLevel: @escaping @Sendable (Double) -> Void
    ) {
        self.liveChunksDirectory = liveChunksDirectory
        self.onLiveCaptionChunk = onLiveCaptionChunk
        self.onAudioLevel = onAudioLevel
    }

    func start() throws {
        let inputNode = engine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw LocalScribeError.microphoneDenied
        }

        audioFormat = format
        speechChunker = SpeechChunker(sampleRate: format.sampleRate)

        inputNode.installTap(onBus: 0, bufferSize: 4096, format: format) { [weak self] buffer, _ in
            self?.append(buffer)
        }

        engine.prepare()
        try engine.start()
    }

    func stop() {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        finishCurrentChunk()
        currentChunkFile = nil
        currentChunk = nil
        speechChunker?.reset()
    }

    private func append(_ buffer: AVAudioPCMBuffer) {
        do {
            guard let audioFormat else { return }
            let level = buffer.normalizedAudioLevel
            publishAudioLevel(from: buffer)

            if currentChunk == nil {
                guard speechChunker?.shouldStart(level: level) == true else { return }
                let chunk = makeChunk()
                currentChunk = chunk
                currentChunkFile = try AVAudioFile(
                    forWriting: chunk.microphoneURL,
                    settings: audioFormat.settings,
                    commonFormat: audioFormat.commonFormat,
                    interleaved: audioFormat.isInterleaved
                )
                speechChunker?.reset()
            }

            try currentChunkFile?.write(from: buffer)

            if speechChunker?.recordBuffer(level: level, frameLength: AVAudioFramePosition(buffer.frameLength)) == true {
                finishCurrentChunk()
            }
        } catch {
            // The audio tap cannot surface errors synchronously. The next chunk will retry.
        }
    }

    private func publishAudioLevel(from buffer: AVAudioPCMBuffer) {
        let now = Date()
        guard now.timeIntervalSince(lastLevelUpdate) >= 0.06 else { return }
        lastLevelUpdate = now
        onAudioLevel(buffer.normalizedAudioLevel)
    }

    private func makeChunk() -> LiveChunkState {
        let index = chunkIndex
        chunkIndex += 1

        return LiveChunkState(
            index: index,
            microphoneURL: liveChunksDirectory.appendingPathComponent("caption-mic-\(index).caf"),
            systemAudioURL: liveChunksDirectory.appendingPathComponent("caption-mic-\(index)-system.caf"),
            mixedURL: liveChunksDirectory.appendingPathComponent("caption-mic-\(index)-mixed.m4a")
        )
    }

    private func finishCurrentChunk() {
        guard let chunk = currentChunk else { return }
        currentChunk = nil
        currentChunkFile = nil

        guard speechChunker?.shouldEmitCurrentChunk == true else {
            chunk.cleanup()
            speechChunker?.reset()
            return
        }

        speechChunker?.reset()
        onLiveCaptionChunk(
            LiveCaptionAudioChunk(
                index: chunk.index,
                source: .microphone,
                microphoneURL: chunk.microphoneURL,
                systemAudioURL: nil,
                mixedURL: chunk.mixedURL
            )
        )
    }
}

private final class SystemAudioRecorder: @unchecked Sendable {
    private let outputURL: URL
    private let liveChunksDirectory: URL
    private let onLiveCaptionChunk: @Sendable (LiveCaptionAudioChunk) -> Void
    private let onAudioLevel: @Sendable (Double) -> Void
    private let queue = DispatchQueue(label: "dev.local.localscribe.system-audio")
    private var processTapID: AudioObjectID = .unknown
    private var aggregateDeviceID: AudioObjectID = .unknown
    private var deviceProcID: AudioDeviceIOProcID?
    private var audioFormat: AVAudioFormat?
    private var fullRecordingFile: AVAudioFile?
    private var didCaptureAudio = false
    private var currentChunk: LiveChunkState?
    private var currentChunkFile: AVAudioFile?
    private var speechChunker: SpeechChunker?
    private var chunkIndex = 0
    private var lastLevelUpdate = Date.distantPast

    init(
        outputURL: URL,
        liveChunksDirectory: URL,
        onLiveCaptionChunk: @escaping @Sendable (LiveCaptionAudioChunk) -> Void,
        onAudioLevel: @escaping @Sendable (Double) -> Void
    ) {
        self.outputURL = outputURL
        self.liveChunksDirectory = liveChunksDirectory
        self.onLiveCaptionChunk = onLiveCaptionChunk
        self.onAudioLevel = onAudioLevel
    }

    func start() async throws {
        try? FileManager.default.removeItem(at: outputURL)
        try? FileManager.default.removeItem(at: liveChunksDirectory)
        try FileManager.default.createDirectory(at: liveChunksDirectory, withIntermediateDirectories: true)

        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                do {
                    try self.startOnQueue()
                    continuation.resume()
                } catch {
                    self.cleanupOnQueue()
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    func stop() async throws {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                do {
                    try self.stopOnQueue()
                    continuation.resume()
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private func startOnQueue() throws {
        let tapDescription = CATapDescription(stereoGlobalTapButExcludeProcesses: [])
        tapDescription.uuid = UUID()
        tapDescription.name = "Glyph System Audio"
        tapDescription.isPrivate = true
        tapDescription.muteBehavior = .unmuted

        var tapID: AudioObjectID = .unknown
        var status = AudioHardwareCreateProcessTap(tapDescription, &tapID)
        guard status == noErr else {
            throw LocalScribeError.systemAudioUnavailable
        }
        processTapID = tapID

        let systemOutputID = try AudioObjectID.defaultSystemOutputDevice()
        let outputUID = try systemOutputID.readDeviceUID()
        let aggregateUID = UUID().uuidString
        let aggregateDescription: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Glyph System Audio",
            kAudioAggregateDeviceUIDKey: aggregateUID,
            kAudioAggregateDeviceMainSubDeviceKey: outputUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [
                [
                    kAudioSubDeviceUIDKey: outputUID
                ]
            ],
            kAudioAggregateDeviceTapListKey: [
                [
                    kAudioSubTapDriftCompensationKey: true,
                    kAudioSubTapUIDKey: tapDescription.uuid.uuidString
                ]
            ]
        ]

        var streamDescription = try tapID.readAudioTapStreamBasicDescription()
        guard let format = AVAudioFormat(streamDescription: &streamDescription) else {
            throw LocalScribeError.systemAudioUnavailable
        }

        let settings: [String: Any] = [
            AVFormatIDKey: streamDescription.mFormatID,
            AVSampleRateKey: format.sampleRate,
            AVNumberOfChannelsKey: format.channelCount
        ]
        fullRecordingFile = try AVAudioFile(
            forWriting: outputURL,
            settings: settings,
            commonFormat: .pcmFormatFloat32,
            interleaved: format.isInterleaved
        )
        audioFormat = format
        speechChunker = SpeechChunker(sampleRate: format.sampleRate)

        aggregateDeviceID = .unknown
        status = AudioHardwareCreateAggregateDevice(aggregateDescription as CFDictionary, &aggregateDeviceID)
        guard status == noErr else {
            throw LocalScribeError.processFailed("Could not create system audio capture device: \(status.audioStatusDescription)")
        }

        status = AudioDeviceCreateIOProcIDWithBlock(&deviceProcID, aggregateDeviceID, queue) { [weak self] _, inputData, _, _, _ in
            self?.handleAudio(inputData)
        }
        guard status == noErr else {
            throw LocalScribeError.processFailed("Could not create system audio capture callback: \(status.audioStatusDescription)")
        }

        status = AudioDeviceStart(aggregateDeviceID, deviceProcID)
        guard status == noErr else {
            throw LocalScribeError.processFailed("Could not start system audio capture: \(status.audioStatusDescription)")
        }
    }

    private func stopOnQueue() throws {
        if aggregateDeviceID.isValid {
            let stopStatus = AudioDeviceStop(aggregateDeviceID, deviceProcID)
            if stopStatus != noErr {
                throw LocalScribeError.processFailed("Could not stop system audio capture: \(stopStatus.audioStatusDescription)")
            }
        }

        finishCurrentChunk()
        fullRecordingFile = nil
        currentChunkFile = nil
        cleanupOnQueue()

        if !didCaptureAudio {
            try? FileManager.default.removeItem(at: outputURL)
        }
    }

    private func cleanupOnQueue() {
        if aggregateDeviceID.isValid {
            if let deviceProcID {
                _ = AudioDeviceDestroyIOProcID(aggregateDeviceID, deviceProcID)
            }
            _ = AudioHardwareDestroyAggregateDevice(aggregateDeviceID)
        }

        if processTapID.isValid {
            _ = AudioHardwareDestroyProcessTap(processTapID)
        }

        aggregateDeviceID = .unknown
        processTapID = .unknown
        deviceProcID = nil
        fullRecordingFile = nil
        currentChunkFile = nil
        audioFormat = nil
        currentChunk = nil
        speechChunker?.reset()
        speechChunker = nil
    }

    private func handleAudio(_ inputData: UnsafePointer<AudioBufferList>) {
        guard let audioFormat,
              let buffer = AVAudioPCMBuffer(
                pcmFormat: audioFormat,
                bufferListNoCopy: inputData,
                deallocator: nil
              ) else {
            return
        }

        do {
            try fullRecordingFile?.write(from: buffer)
            didCaptureAudio = true
            let level = buffer.normalizedAudioLevel
            publishAudioLevel(level: level)
            try appendLiveChunkBuffer(buffer, level: level)
        } catch {
            // The audio callback cannot surface errors synchronously. Stop will clean up partial output.
        }
    }

    private func publishAudioLevel(level: Double) {
        let now = Date()
        guard now.timeIntervalSince(lastLevelUpdate) >= 0.06 else { return }
        lastLevelUpdate = now
        onAudioLevel(level)
    }

    private func appendLiveChunkBuffer(_ buffer: AVAudioPCMBuffer, level: Double) throws {
        guard let audioFormat else { return }

        if currentChunk == nil {
            guard speechChunker?.shouldStart(level: level) == true else { return }
            let chunk = makeChunk()
            currentChunk = chunk
            currentChunkFile = try AVAudioFile(
                forWriting: chunk.systemAudioURL,
                settings: audioFormat.settings,
                commonFormat: .pcmFormatFloat32,
                interleaved: audioFormat.isInterleaved
            )
            speechChunker?.reset()
        }

        try currentChunkFile?.write(from: buffer)

        if speechChunker?.recordBuffer(level: level, frameLength: AVAudioFramePosition(buffer.frameLength)) == true {
            finishCurrentChunk()
        }
    }

    private func makeChunk() -> LiveChunkState {
        let index = chunkIndex
        chunkIndex += 1

        return LiveChunkState(
            index: index,
            microphoneURL: liveChunksDirectory.appendingPathComponent("caption-\(index)-microphone.m4a"),
            systemAudioURL: liveChunksDirectory.appendingPathComponent("caption-\(index)-system.caf"),
            mixedURL: liveChunksDirectory.appendingPathComponent("caption-\(index)-mixed.m4a")
        )
    }

    private func finishCurrentChunk() {
        guard let chunk = currentChunk else { return }
        currentChunk = nil
        currentChunkFile = nil

        guard speechChunker?.shouldEmitCurrentChunk == true else {
            chunk.cleanup()
            speechChunker?.reset()
            return
        }

        speechChunker?.reset()
        onLiveCaptionChunk(
            LiveCaptionAudioChunk(
                index: chunk.index,
                source: .systemAudio,
                microphoneURL: nil,
                systemAudioURL: chunk.systemAudioURL,
                mixedURL: chunk.mixedURL
            )
        )
    }
}

private final class LiveChunkState {
    let index: Int
    let microphoneURL: URL
    let systemAudioURL: URL
    let mixedURL: URL

    init(index: Int, microphoneURL: URL, systemAudioURL: URL, mixedURL: URL) {
        self.index = index
        self.microphoneURL = microphoneURL
        self.systemAudioURL = systemAudioURL
        self.mixedURL = mixedURL
    }

    func cleanup() {
        try? FileManager.default.removeItem(at: microphoneURL)
        try? FileManager.default.removeItem(at: systemAudioURL)
        try? FileManager.default.removeItem(at: mixedURL)
    }
}

enum LocalScribeError: LocalizedError {
    case microphoneDenied
    case systemAudioUnavailable
    case noActiveSession
    case scriptMissing(String)
    case processFailed(String)
    case invalidTranscript

    var errorDescription: String? {
        switch self {
        case .microphoneDenied:
            return "Microphone access was denied. Enable it in System Settings > Privacy & Security > Microphone."
        case .systemAudioUnavailable:
            return "System audio recording is not enabled for Glyph. Enable Glyph in System Settings > Privacy & Security > System Audio Recording, then quit and reopen the app."
        case .noActiveSession:
            return "Create or select a meeting first."
        case .scriptMissing(let name):
            return "Could not find \(name). Run from the project root or build the app bundle with make app."
        case .processFailed(let message):
            return message
        case .invalidTranscript:
            return "The transcription response was empty or malformed."
        }
    }
}

private extension AudioObjectID {
    static var unknown: AudioObjectID { AudioObjectID(kAudioObjectUnknown) }

    var isValid: Bool { self != .unknown }

    static func defaultSystemOutputDevice() throws -> AudioObjectID {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultSystemOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var deviceID = AudioObjectID.unknown
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &size,
            &deviceID
        )
        guard status == noErr, deviceID.isValid else {
            throw LocalScribeError.processFailed("Could not read system output device: \(status.audioStatusDescription)")
        }
        return deviceID
    }

    func readDeviceUID() throws -> String {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceUID,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var uid = "" as CFString
        var size = UInt32(MemoryLayout<CFString>.size)
        let status = AudioObjectGetPropertyData(
            self,
            &address,
            0,
            nil,
            &size,
            &uid
        )
        guard status == noErr else {
            throw LocalScribeError.processFailed("Could not read system output device UID: \(status.audioStatusDescription)")
        }
        return uid as String
    }

    func readAudioTapStreamBasicDescription() throws -> AudioStreamBasicDescription {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioTapPropertyFormat,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var description = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        let status = AudioObjectGetPropertyData(
            self,
            &address,
            0,
            nil,
            &size,
            &description
        )
        guard status == noErr else {
            throw LocalScribeError.processFailed("Could not read system audio format: \(status.audioStatusDescription)")
        }
        return description
    }
}

private extension AVAudioPCMBuffer {
    var normalizedAudioLevel: Double {
        guard frameLength > 0, let channelData = floatChannelData else { return 0 }

        let channelCount = Int(format.channelCount)
        let frameCount = Int(frameLength)
        guard channelCount > 0, frameCount > 0 else { return 0 }

        var sum: Float = 0
        var sampleCount = 0

        if format.isInterleaved {
            let samples = channelData[0]
            let totalSamples = frameCount * channelCount
            for index in 0..<totalSamples {
                let sample = samples[index]
                sum += sample * sample
            }
            sampleCount = totalSamples
        } else {
            for channel in 0..<channelCount {
                let samples = channelData[channel]
                for frame in 0..<frameCount {
                    let sample = samples[frame]
                    sum += sample * sample
                }
                sampleCount += frameCount
            }
        }

        guard sampleCount > 0 else { return 0 }
        let rms = sqrt(Double(sum) / Double(sampleCount))
        guard rms.isFinite, rms > 0 else { return 0 }

        let decibels = 20 * log10(rms)
        return min(max((decibels + 55) / 55, 0), 1)
    }
}

private extension OSStatus {
    var audioStatusDescription: String {
        if self == noErr { return "noErr" }

        let bigEndian = CFSwapInt32HostToBig(UInt32(bitPattern: self))
        let bytes: [CChar] = [
            CChar((bigEndian >> 24) & 0xff),
            CChar((bigEndian >> 16) & 0xff),
            CChar((bigEndian >> 8) & 0xff),
            CChar(bigEndian & 0xff),
            0
        ]
        let code = String(cString: bytes)
        if code.allSatisfy({ $0.isASCII && !$0.isWhitespace && !$0.isNewline }) {
            return "\(self) (\(code))"
        }
        return "\(self)"
    }
}
