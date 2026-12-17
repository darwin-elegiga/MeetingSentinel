import CoreAudio
import Foundation
import OSLog
import SentinelCore

/// Captures one application's audio with a Core Audio process tap (macOS 14.2+; bundle-ID
/// restore needs macOS 26).
///
/// The tap feeds a private aggregate device; its IO block measures the audio and nothing else.
/// Audio is never written to disk.
@MainActor
final class CoreAudioTapSource: AudioCaptureSource {
    let target: CaptureTarget
    let levels = LevelAccumulator()
    /// 30 s of mono audio: enough slack if speech processing stalls for a moment.
    let speechSamples = SampleRingBuffer(capacity: 48_000 * 30)
    private(set) var sampleRate: Double?
    private(set) var formatDescription: String?

    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var ioProcID: AudioDeviceIOProcID?
    private let ioQueue = DispatchQueue(label: "MeetingSentinel.audio-io", qos: .userInteractive)
    private let logger = Logger(subsystem: "dev.meetingsentinel", category: "capture")

    init(target: CaptureTarget) {
        self.target = target
    }

    func start(options: CaptureOptions) throws {
        guard tapID == kAudioObjectUnknown else { return }
        levels.reset()
        speechSamples.reset()
        do {
            let tapDescription = makeTapDescription(options: options)
            var newTap = AudioObjectID(kAudioObjectUnknown)
            try checkCoreAudio(AudioHardwareCreateProcessTap(tapDescription, &newTap), "Crear el tap de audio")
            tapID = newTap

            let format = try CoreAudioProperty.scalar(newTap, kAudioTapPropertyFormat, as: AudioStreamBasicDescription.self)
            formatDescription = Self.describe(format)
            sampleRate = format.mSampleRate
            guard format.mFormatID == kAudioFormatLinearPCM, format.mFormatFlags & kAudioFormatFlagIsFloat != 0, format.mBitsPerChannel == 32 else {
                throw UnsupportedTapFormatError(description: formatDescription ?? "?")
            }

            var newAggregate = AudioObjectID(kAudioObjectUnknown)
            let aggregate = Self.aggregateDescription(tapUID: tapDescription.uuid.uuidString)
            try checkCoreAudio(AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &newAggregate), "Crear el dispositivo agregado")
            aggregateID = newAggregate

            var newProc: AudioDeviceIOProcID?
            try checkCoreAudio(
                AudioDeviceCreateIOProcIDWithBlock(&newProc, newAggregate, ioQueue, Self.makeIOBlock(levels: levels, speech: speechSamples)),
                "Crear el callback de audio"
            )
            ioProcID = newProc
            try checkCoreAudio(AudioDeviceStart(newAggregate, newProc), "Iniciar la captura")
            logger.info("Capture started for \(self.target.displayName, privacy: .public), format \(self.formatDescription ?? "?", privacy: .public)")
        } catch {
            logger.error("Capture start failed: \(error.localizedDescription, privacy: .public)")
            stop()
            throw error
        }
    }

    func pause() throws {
        guard aggregateID != kAudioObjectUnknown else { return }
        try checkCoreAudio(AudioDeviceStop(aggregateID, ioProcID), "Pausar la captura")
        logger.info("Capture paused")
    }

    func resume() throws {
        guard aggregateID != kAudioObjectUnknown else { return }
        try checkCoreAudio(AudioDeviceStart(aggregateID, ioProcID), "Reanudar la captura")
        logger.info("Capture resumed")
    }

    /// Tears everything down. Safe to call in any state, including after a failed start.
    func stop() {
        if aggregateID != kAudioObjectUnknown {
            if let ioProcID {
                AudioDeviceStop(aggregateID, ioProcID)
                AudioDeviceDestroyIOProcID(aggregateID, ioProcID)
            }
            AudioHardwareDestroyAggregateDevice(aggregateID)
        }
        if tapID != kAudioObjectUnknown {
            AudioHardwareDestroyProcessTap(tapID)
        }
        if tapID != kAudioObjectUnknown || aggregateID != kAudioObjectUnknown {
            logger.info("Capture stopped")
        }
        ioProcID = nil
        aggregateID = AudioObjectID(kAudioObjectUnknown)
        tapID = AudioObjectID(kAudioObjectUnknown)
        formatDescription = nil
        sampleRate = nil
    }

    // MARK: - Setup

    private func makeTapDescription(options: CaptureOptions) -> CATapDescription {
        // Running processes are tapped by object ID; bundle IDs plus process restore let the
        // tap pick Chrome up again if it restarts or spawns a new audio helper.
        let running = target.processes(in: CoreAudioProcessCatalog.allProcesses()).map(\.objectID)
        let description = CATapDescription(stereoMixdownOfProcesses: running)
        description.bundleIDs = target.bundleIDs
        description.isProcessRestoreEnabled = true
        description.name = "Meeting Sentinel – \(target.displayName)"
        description.isPrivate = true
        description.muteBehavior = options.muteTargetOutput ? .mutedWhenTapped : .unmuted
        logger.info("Tapping \(running.count) running process(es) of \(self.target.displayName, privacy: .public)")
        return description
    }

    private static func aggregateDescription(tapUID: String) -> [String: Any] {
        [
            kAudioAggregateDeviceNameKey: "Meeting Sentinel Tap",
            kAudioAggregateDeviceUIDKey: "dev.meetingsentinel.tap.\(UUID().uuidString)",
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            // Must stay off: with it on, AudioDeviceStart blocks until the target makes a sound.
            kAudioAggregateDeviceTapAutoStartKey: false,
            kAudioAggregateDeviceTapListKey: [
                [
                    kAudioSubTapUIDKey: tapUID,
                    kAudioSubTapDriftCompensationKey: true,
                ],
            ],
        ]
    }

    // MARK: - Real-time path

    /// Built outside the main actor on purpose: Core Audio calls this block on `ioQueue`,
    /// and a main-actor-isolated closure would trap there under Swift 6 isolation checks.
    nonisolated private static func makeIOBlock(levels: LevelAccumulator, speech: SampleRingBuffer) -> AudioDeviceIOBlock {
        { _, inputData, _, _, _ in
            let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inputData))
            var frames = 0
            for (index, buffer) in buffers.enumerated() {
                guard let data = buffer.mData, buffer.mDataByteSize > 0 else { continue }
                let sampleCount = Int(buffer.mDataByteSize) / MemoryLayout<Float>.size
                let samples = UnsafeBufferPointer(start: data.assumingMemoryBound(to: Float.self), count: sampleCount)
                let channels = max(Int(buffer.mNumberChannels), 1)
                levels.add(samples: samples)
                // The tap delivers one interleaved buffer (stereo mixdown). If a layout ever comes
                // split into one buffer per channel, the first channel is enough for speech.
                if index == 0 { speech.write(interleaved: samples, channels: channels) }
                frames = max(frames, sampleCount / channels)
            }
            levels.addFrames(frames)
        }
    }

    private static func describe(_ format: AudioStreamBasicDescription) -> String {
        let kind = format.mFormatFlags & kAudioFormatFlagIsFloat != 0 ? "Float\(format.mBitsPerChannel)" : "Int\(format.mBitsPerChannel)"
        let layout = format.mFormatFlags & kAudioFormatFlagIsNonInterleaved != 0 ? "no entrelazado" : "entrelazado"
        return "\(Int(format.mSampleRate)) Hz · \(format.mChannelsPerFrame) canales · \(kind) · \(layout)"
    }
}
