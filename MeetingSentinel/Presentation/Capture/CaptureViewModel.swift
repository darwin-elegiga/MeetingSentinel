import Foundation
import Observation
import OSLog
import SentinelCore

@MainActor
@Observable
final class CaptureViewModel {
    private(set) var state: CaptureState = .idle
    /// Smoothed level for the meter: rises instantly, falls gradually.
    private(set) var level: AudioLevel = .silence
    private(set) var targetActivity: TargetActivity = .notRunning
    private(set) var framesReceived: UInt64 = 0
    private(set) var formatDescription: String?
    /// Chrome reports sound but only zeros arrive: usually the audio-capture permission was denied.
    private(set) var receivingOnlySilence = false
    var muteTargetOutput = false

    var targetName: String { source.target.displayName }
    let transcription: TranscriptionController

    private let source: any AudioCaptureSource
    private let processProvider: @Sendable () -> [AudioProcess]
    private var pollTask: Task<Void, Never>?
    private var activeSince: Date?
    private var accumulatedDuration: TimeInterval = 0
    private var silentWhilePlayingTicks = 0
    private var heardAudioThisSession = false
    private let logger = Logger(subsystem: "dev.meetingsentinel", category: "ui")

    private static let tick: Duration = .milliseconds(50)
    private static let ticksPerActivityCheck = 20
    /// 20 s with Chrome "playing" and not one non-zero sample since the session began.
    /// Calls send digital silence while nobody talks, so silence after real audio is normal.
    private static let silentTicksBeforeWarning = 400
    private static let meterFallPerTickDB: Float = 1.5

    init(
        source: any AudioCaptureSource,
        transcription: TranscriptionController,
        processProvider: @escaping @Sendable () -> [AudioProcess]
    ) {
        self.source = source
        self.transcription = transcription
        self.processProvider = processProvider
    }

    // MARK: - Lifecycle

    func startMonitoring() {
        guard pollTask == nil else { return }
        refreshActivity()
        pollTask = Task { [weak self] in
            var tick = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.tick)
                guard let self else { return }
                tick += 1
                if tick % Self.ticksPerActivityCheck == 0 { self.refreshActivity() }
                self.updateLevel()
            }
        }
    }

    func stopMonitoring() {
        pollTask?.cancel()
        pollTask = nil
    }

    // MARK: - Controls

    /// Set synchronously on stop, so a new session cannot start before the last one is finished.
    private var finishing: Task<Void, Never>?
    var canStart: Bool { state.canStart && finishing == nil }

    func start() {
        guard canStart else { return }
        do {
            try source.start(options: CaptureOptions(muteTargetOutput: muteTargetOutput))
            formatDescription = source.formatDescription
            framesReceived = 0
            accumulatedDuration = 0
            activeSince = .now
            silentWhilePlayingTicks = 0
            heardAudioThisSession = false
            receivingOnlySilence = false
            state = .capturing
            if let sampleRate = source.sampleRate {
                transcription.start(buffer: source.speechSamples, inputSampleRate: sampleRate, sourceName: source.target.displayName)
            }
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    func pause() {
        guard state.canPause else { return }
        do {
            try source.pause()
            transcription.pause()
            closeActiveInterval()
            state = .paused
        } catch {
            fail(with: error)
        }
    }

    func resume() {
        guard state.canResume else { return }
        do {
            try source.resume()
            transcription.resume()
            activeSince = .now
            state = .capturing
        } catch {
            fail(with: error)
        }
    }

    func stop() {
        guard state.canStop else { return }
        source.stop()
        closeActiveInterval()
        level = .silence
        receivingOnlySilence = false
        state = .idle
        // Already-captured speech is still transcribed, then the model is released.
        finishTranscription()
    }

    /// Stops everything and releases the model; awaited before the app quits.
    func shutdown() async {
        await finishing?.value
        if state.canStop {
            source.stop()
            state = .idle
        }
        await transcription.shutdown()
    }

    /// Time spent actually listening, excluding pauses.
    func listeningDuration(at date: Date) -> TimeInterval {
        accumulatedDuration + (activeSince.map { date.timeIntervalSince($0) } ?? 0)
    }

    // MARK: - Polling

    private func refreshActivity() {
        targetActivity = source.target.activity(in: processProvider())
    }

    private func updateLevel() {
        let reading = source.levels.drain()
        framesReceived = reading.totalFrames

        let incoming = state == .capturing ? (reading.level ?? .silence) : .silence
        level = AudioLevel(
            rmsDBFS: max(incoming.rmsDBFS, level.rmsDBFS - Self.meterFallPerTickDB),
            peakDBFS: max(incoming.peakDBFS, level.peakDBFS - Self.meterFallPerTickDB)
        )

        if reading.level.map({ !$0.isSilent }) == true {
            heardAudioThisSession = true
        }
        guard state == .capturing, !heardAudioThisSession, targetActivity == .playingAudio, reading.level != nil else {
            silentWhilePlayingTicks = 0
            if heardAudioThisSession, receivingOnlySilence { receivingOnlySilence = false }
            return
        }
        silentWhilePlayingTicks = incoming.isSilent ? silentWhilePlayingTicks + 1 : 0
        let warn = silentWhilePlayingTicks >= Self.silentTicksBeforeWarning
        if warn != receivingOnlySilence {
            receivingOnlySilence = warn
            if warn { logger.notice("Target is playing but the tap only delivers silence") }
        }
    }

    private func finishTranscription() {
        finishing = Task {
            await transcription.stop()
            finishing = nil
        }
    }

    private func closeActiveInterval() {
        if let activeSince { accumulatedDuration += Date.now.timeIntervalSince(activeSince) }
        activeSince = nil
    }

    private func fail(with error: Error) {
        source.stop()
        finishTranscription()
        closeActiveInterval()
        state = .failed(error.localizedDescription)
    }
}
