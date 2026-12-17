import Foundation
import Observation
import OSLog
import SentinelCore

/// Turns captured audio into transcript lines while a capture session runs.
///
/// Every 200 ms it drains the capture buffer, resamples to 16 kHz and cuts utterances at
/// pauses; a single worker transcribes them in order and, if asked, translates each line.
/// The same stream feeds speaker separation. Models load when listening starts and are
/// released when it stops.
@MainActor
@Observable
final class TranscriptionController {
    enum ModelState: Equatable {
        case unloaded
        case loading
        case ready
        case failed(String)
    }

    private(set) var modelState: ModelState = .unloaded
    private(set) var entries: [TranscriptEntry] = []
    /// From the end of an utterance to its line appearing on screen.
    private(set) var lastLatency: Duration?
    private(set) var queuedUtterances = 0
    private(set) var droppedAudio = false
    private(set) var translationIssue: String?
    /// True while the last utterances of a stopped session are still being transcribed.
    private(set) var isFinishing = false
    private(set) var historyIssue: String?

    var language: TranscriptionLanguage {
        didSet { defaults.set(language.rawValue, forKey: Keys.language) }
    }
    var translationTarget: TranslationTarget {
        didSet {
            defaults.set(translationTarget.rawValue, forKey: Keys.translation)
            translationIssue = nil
        }
    }

    let speakers: SpeakerTracker

    /// A new line is on screen (alerts are checked here).
    var onNewLine: ((TranscriptEntry) -> Void)?
    /// A new listening session begins.
    var onSessionStart: (() -> Void)?
    /// Listening stopped (pending lines may still be transcribing).
    var onSessionEnd: (() -> Void)?
    /// Every chunk of 16 kHz audio, as it arrives (fast keyword spotting listens here).
    var onSpeechSamples: (([Float]) -> Void)?
    /// Alerts to keep with the saved session.
    var alertsProvider: (() -> [Detection])?
    /// Saved sessions older than this are deleted when a new one starts.
    var retentionDays = 30

    private let loadEngine: @Sendable () async throws -> any TranscriptionEngine
    private let translator: any TranslationService
    private let history: any TranscriptHistoryStore
    private let defaults: UserDefaults
    private let logger = Logger(subsystem: "dev.meetingsentinel", category: "transcription")

    private var engine: (any TranscriptionEngine)?
    private var engineLoad: Task<any TranscriptionEngine, Error>?
    private var buffer: SampleRingBuffer?
    private var resampler: SpeechResampler?
    private var segmenter = UtteranceSegmenter()
    private var clock = SampleClock()
    private var feedTask: Task<Void, Never>?
    private var workerTask: Task<Void, Never>?
    private var utterances: AsyncStream<(Utterance, ContinuousClock.Instant)>.Continuation?
    private var record: TranscriptSessionRecord?
    /// The current session, or the last one after stopping: what "Export" writes out.
    private var exportBase: TranscriptSessionRecord?
    private var saveTask: Task<Void, Never>?

    private static let feedInterval: Duration = .milliseconds(200)
    /// Several hours of meeting; older lines leave the screen but stay in the saved session.
    private static let maxEntries = 5_000
    private static let saveDelay: Duration = .seconds(1)

    private enum Keys {
        static let language = "transcription.language"
        static let translation = "transcription.translationTarget"
    }

    init(
        loadEngine: @escaping @Sendable () async throws -> any TranscriptionEngine,
        translator: any TranslationService,
        speakers: SpeakerTracker,
        history: any TranscriptHistoryStore,
        defaults: UserDefaults = .standard
    ) {
        self.loadEngine = loadEngine
        self.speakers = speakers
        self.translator = translator
        self.history = history
        self.defaults = defaults
        language = defaults.string(forKey: Keys.language).flatMap(TranscriptionLanguage.init) ?? .automatic
        translationTarget = defaults.string(forKey: Keys.translation).flatMap(TranslationTarget.init) ?? .off
        speakers.onResolve = { [weak self] id, partSpeakers in
            guard let self, let index = entries.firstIndex(where: { $0.id == id }) else { return }
            entries[index].assignSpeakers(partSpeakers)
            logger.info("Line attributed: \(partSpeakers.map { $0.map(String.init) ?? "-" }.joined(separator: ","), privacy: .public)")
            scheduleSave()
        }
        speakers.onNamesChanged = { [weak self] in self?.scheduleSave() }
    }

    // MARK: - Session

    func start(buffer: SampleRingBuffer, inputSampleRate: Double, sourceName: String) {
        stopTasks()
        guard let resampler = SpeechResampler(inputSampleRate: inputSampleRate) else {
            modelState = .failed("Frecuencia de muestreo no admitida: \(Int(inputSampleRate)) Hz")
            return
        }
        self.buffer = buffer
        self.resampler = resampler
        segmenter = UtteranceSegmenter()
        clock.reset()
        clock.anchor(sample: 0, at: .now)
        entries.removeAll()
        lastLatency = nil
        droppedAudio = false
        translationIssue = nil
        historyIssue = nil
        record = TranscriptSessionRecord(startedAt: .now, source: sourceName)
        exportBase = record
        let history = history
        let cutoff = Date.now.addingTimeInterval(-Double(retentionDays) * 86_400)
        Task.detached { try? await history.purge(startedBefore: cutoff) }
        onSessionStart?()
        ensureEngine()
        Task { _ = await readyEngine() }  // reflect "ready" as soon as the model loads
        speakers.start()

        let (stream, continuation) = AsyncStream.makeStream(of: (Utterance, ContinuousClock.Instant).self)
        utterances = continuation
        workerTask = Task { [weak self] in
            for await (utterance, endedAt) in stream {
                await self?.transcribe(utterance, endedAt: endedAt)
            }
        }
        feedTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.feedInterval)
                self?.feed()
            }
        }
    }

    /// Transcribes what was said up to the pause.
    func pause() {
        feed()
        if let utterance = segmenter.flush() { enqueue(utterance) }
    }

    func resume() {
        clock.anchor(sample: segmenter.totalSamples, at: .now)
    }

    /// Finishes pending work, then releases the model.
    func stop() async {
        isFinishing = true
        defer { isFinishing = false }
        feedTask?.cancel()
        feedTask = nil
        feed()
        onSessionEnd?()
        if let utterance = segmenter.flush() { enqueue(utterance) }
        utterances?.finish()
        utterances = nil
        await workerTask?.value
        workerTask = nil
        buffer = nil
        resampler = nil
        await speakers.finish()
        await closeRecord()
        await unloadEngine()
    }

    /// Releases the models and saves the session; call before the app quits.
    func shutdown() async {
        stopTasks()
        await speakers.finish()
        await closeRecord()
        await unloadEngine()
    }

    // MARK: - Pipeline

    private func feed() {
        guard let buffer, let resampler else { return }
        let raw = buffer.drain()
        if buffer.droppedSamples > 0, !droppedAudio {
            droppedAudio = true
            logger.error("Speech buffer overflowed; audio was dropped")
        }
        guard !raw.isEmpty else { return }
        let samples = resampler.resample(raw)
        speakers.feed(samples)
        onSpeechSamples?(samples)
        for utterance in segmenter.append(samples) {
            enqueue(utterance)
        }
    }

    private func enqueue(_ utterance: Utterance) {
        guard let utterances else { return }
        queuedUtterances += 1
        utterances.yield((utterance, .now))
    }

    private func transcribe(_ utterance: Utterance, endedAt: ContinuousClock.Instant) async {
        defer { queuedUtterances -= 1 }
        guard let engine = await readyEngine() else { return }
        do {
            let result = try await engine.transcribe(TranscriptionRequest(samples: utterance.samples, language: language))
            let kept = result.segments.filter { TranscriptFilter.shouldKeep($0, utteranceDuration: utterance.duration) }
            let text = TranscriptFilter.removingRepeatedSentences(kept.map(\.text).joined(separator: " "))
            logger.info("Utterance \(utterance.duration, format: .fixed(precision: 1), privacy: .public)s → \(result.language, privacy: .public) in \(result.processingDuration.formatted(.units(allowed: [.milliseconds])), privacy: .public), \(kept.count)/\(result.segments.count) segments kept")
            guard !text.isEmpty else { return }

            let parts = kept.compactMap { segment -> TranscriptPart? in
                let partText = TranscriptFilter.removingRepeatedSentences(segment.text.trimmingCharacters(in: .whitespaces))
                guard !partText.isEmpty else { return nil }
                let start = utterance.startSample + Int64(segment.start * SpeechAudio.sampleRate)
                let end = min(utterance.startSample + Int64(segment.end * SpeechAudio.sampleRate),
                              utterance.startSample + Int64(utterance.samples.count))
                return TranscriptPart(text: partText, startSample: start, endSample: max(end, start + 1))
            }
            let entry = TranscriptEntry(
                spokenAt: clock.date(forSample: utterance.startSample) ?? .now,
                text: text,
                language: result.language,
                parts: parts
            )
            entries.append(entry)
            if entries.count > Self.maxEntries { entries.removeFirst(entries.count - Self.maxEntries) }
            lastLatency = ContinuousClock.now - endedAt
            scheduleSave()
            onNewLine?(entry)
            speakers.attribute(entry.id, parts: parts.map { $0.startSample..<$0.endSample })

            if translationTarget.needsTranslation(from: result.language) {
                let target = translationTarget.rawValue
                Task { await translate(entry, to: target) }
            }
        } catch {
            logger.error("Transcription failed: \(error.localizedDescription, privacy: .public)")
            modelState = .failed(error.localizedDescription)
        }
    }

    private func translate(_ entry: TranscriptEntry, to target: String) async {
        do {
            let translated = try await translator.translate(entry.text, from: entry.language, to: target)
            guard let index = entries.firstIndex(where: { $0.id == entry.id }) else { return }
            entries[index].translation = translated
            scheduleSave()
        } catch {
            translationIssue = error.localizedDescription
            logger.error("Translation failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: - History

    /// The session as shown on screen, with current speaker names.
    var sessionForExport: TranscriptSessionRecord? {
        guard var base = exportBase, !entries.isEmpty else { return nil }
        base.lines = TranscriptSessionRecord.lines(from: entries, names: speakers.names)
        base.alerts = alertsProvider?()
        return base
    }

    var historyFolder: URL { history.directory }

    /// Lines shown before this one, oldest first.
    func lines(before id: UUID, count: Int) -> [TranscriptEntry] {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return [] }
        return Array(entries[max(0, index - count)..<index])
    }

    func speakerName(for entry: TranscriptEntry) -> String? {
        entry.speaker.map(speakers.names.name(for:))
    }

    /// Something saved with the session changed (e.g. a new alert).
    func noteSessionChanged() {
        scheduleSave()
    }

    private func scheduleSave() {
        guard record != nil else { return }
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: Self.saveDelay)
            guard !Task.isCancelled else { return }
            await self?.persist()
        }
    }

    private func persist() async {
        guard var record else { return }
        record.lines = TranscriptSessionRecord.lines(from: entries, names: speakers.names)
        record.alerts = alertsProvider?()
        self.record = record
        do {
            try await history.save(record)
        } catch {
            historyIssue = "No se pudo guardar la transcripción: \(error.localizedDescription)"
            logger.error("Saving transcript failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func closeRecord() async {
        saveTask?.cancel()
        saveTask = nil
        guard record != nil else { return }
        record?.endedAt = .now
        exportBase?.endedAt = record?.endedAt
        await persist()
        record = nil
    }

    // MARK: - Model

    private func ensureEngine() {
        guard engine == nil, engineLoad == nil else { return }
        modelState = .loading
        let load = loadEngine
        engineLoad = Task.detached(priority: .userInitiated) { try await load() }
    }

    private func readyEngine() async -> (any TranscriptionEngine)? {
        if let engine { return engine }
        guard let engineLoad else { return nil }
        do {
            let loaded = try await engineLoad.value
            engine = loaded
            self.engineLoad = nil
            modelState = .ready
            return loaded
        } catch {
            self.engineLoad = nil
            modelState = .failed(error.localizedDescription)
            logger.error("Model load failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    private func unloadEngine() async {
        if let engineLoad {
            // A load still in progress must finish before it can be released.
            self.engineLoad = nil
            if let loaded = try? await engineLoad.value { await loaded.unload() }
        }
        if let engine {
            self.engine = nil
            await engine.unload()
        }
        modelState = .unloaded
    }

    private func stopTasks() {
        feedTask?.cancel()
        feedTask = nil
        utterances?.finish()
        utterances = nil
        workerTask?.cancel()
        workerTask = nil
    }
}
