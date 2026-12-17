import Foundation
import Observation
import OSLog
import SentinelCore

/// Checks every transcript line against the user's rules and, if enabled, the on-device
/// model; raises alerts and hands them to the notifier.
///
/// Rules are instant. The model takes about a second per line and runs one line at a time;
/// lines that waited too long are skipped, since a late alert is no use in a live meeting.
@MainActor
@Observable
final class DetectionController {
    enum SemanticState: Equatable {
        case off
        case ready
        case unavailable(String)
    }

    /// Alerts of the current (or last) session, newest last.
    private(set) var alerts: [Detection] = []
    private(set) var semanticState: SemanticState = .off
    private(set) var settingsIssue: String?
    /// Keywords whose spoken variants are being generated right now.
    private(set) var generatingVariants: Set<UUID> = []

    var settings: SentinelSettings {
        didSet {
            guard settings != oldValue else { return }
            matcher = KeywordMatcher(rules: settings.rules)
            transcription.retentionDays = settings.transcriptRetentionDays
            refreshSemanticState()
            do {
                try store.save(settings)
                settingsIssue = nil
            } catch {
                settingsIssue = "No se pudieron guardar los ajustes: \(error.localizedDescription)"
            }
        }
    }

    private unowned let transcription: TranscriptionController
    private let store: SettingsStore
    private let analyzer: any SemanticAnalyzer
    private let variantGenerator: any TermVariantGenerator
    private let liveTranscriber: any LiveTranscriber
    private var liveTracker = LiveKeywordTracker()
    private var reconciler = AlertReconciler()
    private var liveFeed: AsyncStream<[Float]>.Continuation?
    private var liveTask: Task<Void, Never>?
    /// Fast keyword spotting (Apple's streaming recognizer) is running.
    private(set) var liveSpottingActive = false
    private let semanticAvailability: @Sendable () -> SemanticAvailability
    private let notifier: AlertNotifier
    private let logger = Logger(subsystem: "dev.meetingsentinel", category: "detection")
    private var matcher: KeywordMatcher
    private var cooldown = AlertCooldown()
    private var queue: AsyncStream<(TranscriptEntry, ContinuousClock.Instant)>.Continuation?
    private var worker: Task<Void, Never>?

    private static let contextLines = 2
    /// Lines shorter than this carry too little meaning for the model.
    private static let minimumWordsForModel = 4
    private static let maxModelWait: Duration = .seconds(15)
    private static let maxAlerts = 500

    init(
        transcription: TranscriptionController,
        store: SettingsStore,
        analyzer: any SemanticAnalyzer,
        variantGenerator: any TermVariantGenerator,
        liveTranscriber: any LiveTranscriber,
        semanticAvailability: @escaping @Sendable () -> SemanticAvailability,
        notifier: AlertNotifier
    ) {
        self.transcription = transcription
        self.store = store
        self.analyzer = analyzer
        self.variantGenerator = variantGenerator
        self.liveTranscriber = liveTranscriber
        self.semanticAvailability = semanticAvailability
        self.notifier = notifier
        let settings = store.load()
        self.settings = settings
        matcher = KeywordMatcher(rules: settings.rules)
        transcription.retentionDays = settings.transcriptRetentionDays
        refreshSemanticState()

        transcription.onSessionStart = { [weak self] in self?.startSession() }
        transcription.onNewLine = { [weak self] entry in self?.check(entry) }
        transcription.onSessionEnd = { [weak self] in self?.stopLiveSpotting() }
        transcription.onSpeechSamples = { [weak self] samples in self?.liveFeed?.yield(samples) }
        transcription.alertsProvider = { [weak self] in self?.alerts ?? [] }
        startWorker()
    }

    func refreshSemanticState() {
        guard !settings.activeSemanticCategories.isEmpty else {
            semanticState = .off
            return
        }
        switch semanticAvailability() {
        case .available: semanticState = .ready
        case .unavailable(let reason): semanticState = .unavailable(reason)
        }
    }

    // MARK: - Keywords

    /// The on-device model can suggest spellings (independent of the analysis switch).
    var canGenerateVariants: Bool { semanticAvailability() == .available }

    /// Adds a keyword (or re-enables an existing one) and asks the model for its variants.
    /// Takes effect at once, also during a session.
    func addKeyword(_ text: String) {
        let term = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return }
        let key = Self.key(term)
        if let index = settings.rules.firstIndex(where: { $0.terms.contains { Self.key($0) == key } }) {
            settings.rules[index].isEnabled = true
            return
        }
        let rule = WatchRule(name: term, terms: [term], level: .important)
        settings.rules.insert(rule, at: 0)
        generateVariants(for: rule.id)
    }

    func removeKeyword(_ id: UUID) {
        settings.rules.removeAll { $0.id == id }
    }

    func generateVariants(for id: UUID) {
        guard canGenerateVariants, !generatingVariants.contains(id),
              let terms = settings.rules.first(where: { $0.id == id })?.terms, !terms.isEmpty else { return }
        generatingVariants.insert(id)
        let generator = variantGenerator
        Task {
            var suggestions: [String] = []
            for term in terms {
                do {
                    suggestions += try await generator.variants(for: term)
                } catch {
                    logger.error("Variant generation failed: \(error.localizedDescription, privacy: .public)")
                }
            }
            generatingVariants.remove(id)
            guard let index = settings.rules.firstIndex(where: { $0.id == id }) else { return }
            settings.rules[index].variants = TermVariants.clean(suggestions, for: settings.rules[index].terms)
        }
    }

    private static func key(_ term: String) -> String {
        KeywordMatcher.normalizedKey(term)
    }

    func detections(for lineID: UUID) -> [Detection] {
        alerts.filter { $0.lineID == lineID }
    }

    func clearAlerts() {
        alerts.removeAll()
        transcription.noteSessionChanged()
    }

    // MARK: - Pipeline

    private func startSession() {
        alerts.removeAll()
        cooldown.reset()
        reconciler.reset()
        liveTracker.reset()
        refreshSemanticState()
        startLiveSpotting()
        // Drop lines still queued from the previous session.
        startWorker()
    }

    private func check(_ entry: TranscriptEntry) {
        let speaker = transcription.speakerName(for: entry)
        let rulesByID = Dictionary(uniqueKeysWithValues: settings.rules.map { ($0.id, $0) })
        // Every occurrence alerts, unless the fast path already announced it.
        for match in matcher.allMatches(in: entry.text) {
            guard let rule = rulesByID[match.ruleID] else { continue }
            if reconciler.coveredByFast(rule.id, at: .now) { continue }
            raise(Detection(source: .rule(rule.id), title: rule.name, detail: "«\(match.matchedText)»", level: rule.level,
                            lineID: entry.id, lineText: entry.text, speaker: speaker, date: .now), cooldown: false)
        }
        if semanticState == .ready, entry.text.split(separator: " ").count >= Self.minimumWordsForModel {
            queue?.yield((entry, .now))
        }
    }

    private func startWorker() {
        queue?.finish()
        worker?.cancel()
        let (stream, continuation) = AsyncStream.makeStream(of: (TranscriptEntry, ContinuousClock.Instant).self, bufferingPolicy: .bufferingNewest(8))
        queue = continuation
        worker = Task { [weak self] in
            for await (entry, queuedAt) in stream {
                guard !Task.isCancelled else { return }
                guard ContinuousClock.now - queuedAt < Self.maxModelWait else { continue }
                await self?.analyze(entry)
            }
        }
    }

    private func analyze(_ entry: TranscriptEntry) async {
        let levels = settings.activeSemanticCategories
        guard !levels.isEmpty else { return }
        let context = SemanticContext(
            userNames: settings.userNames,
            previous: transcription.lines(before: entry.id, count: Self.contextLines)
                .map { .init(speaker: transcription.speakerName(for: $0), text: $0.text) },
            line: .init(speaker: transcription.speakerName(for: entry), text: entry.text),
            categories: Set(levels.keys)
        )
        let start = ContinuousClock.now
        do {
            let findings = try await analyzer.analyze(context)
            logger.info("Semantic analysis in \((ContinuousClock.now - start).formatted(.units(allowed: [.milliseconds])), privacy: .public): \(findings.map(\.category.rawValue).joined(separator: ","), privacy: .public)")
            for finding in findings {
                guard let level = levels[finding.category] else { continue }
                raise(Detection(source: .semantic(finding.category), title: finding.category.displayName,
                                detail: finding.reason.isEmpty ? finding.category.displayName : finding.reason, level: level,
                                lineID: entry.id, lineText: entry.text, speaker: transcription.speakerName(for: entry), date: .now))
            }
        } catch {
            // Guardrail refusals and similar affect one line only.
            logger.error("Semantic analysis failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: - Fast keyword spotting

    /// Apple's streaming recognizer hears words about a second after they are said, while
    /// whisper waits for the end of the phrase (up to ~15 s). Used only for keywords.
    private func startLiveSpotting() {
        stopLiveSpotting()
        let (stream, continuation) = AsyncStream.makeStream(of: [Float].self, bufferingPolicy: .bufferingNewest(100))
        liveFeed = continuation
        let live = liveTranscriber
        let language = transcription.language
        liveTask = Task { [weak self] in
            do {
                let hypotheses = try await live.start(language: language)
                self?.liveSpottingActive = true
                let feeding = Task { for await chunk in stream { await live.append(chunk) } }
                for await hypothesis in hypotheses { self?.spot(hypothesis) }
                feeding.cancel()
            } catch {
                self?.logger.error("Live keyword spotting unavailable: \(error.localizedDescription, privacy: .public)")
            }
            self?.liveSpottingActive = false
        }
    }

    private func stopLiveSpotting() {
        liveFeed?.finish()
        liveFeed = nil
        let live = liveTranscriber
        Task { await live.finish() }
        liveTask = nil
    }

    private func spot(_ hypothesis: LiveHypothesis) {
        let rulesByID = Dictionary(uniqueKeysWithValues: settings.rules.map { ($0.id, $0) })
        for match in liveTracker.newOccurrences(in: hypothesis, matcher: matcher) {
            guard let rule = rulesByID[match.ruleID] else { continue }
            reconciler.recordFast(rule.id, at: .now)
            logger.notice("Fast keyword hit \(rule.id, privacy: .public)")
            raise(Detection(source: .rule(rule.id), title: rule.name, detail: "«\(match.matchedText)»", level: rule.level,
                            lineID: UUID(), lineText: String(hypothesis.text.suffix(200)), speaker: nil, date: .now), cooldown: false)
        }
    }

    // MARK: - Alerts

    private func raise(_ detection: Detection, cooldown applyCooldown: Bool = true) {
        if applyCooldown {
            guard cooldown.allow(detection.dedupeKey, at: detection.date, interval: settings.cooldownSeconds) else { return }
        }
        alerts.append(detection)
        if alerts.count > Self.maxAlerts { alerts.removeFirst(alerts.count - Self.maxAlerts) }
        logger.notice("Alert \(detection.dedupeKey, privacy: .public) level \(detection.level.rawValue, privacy: .public)")
        transcription.noteSessionChanged()
        if settings.notificationsEnabled {
            notifier.notify(detection, alarmSound: settings.alarmSoundEnabled,
                            insistent: detection.level >= settings.insistentAlarmLevel)
        }
    }
}
