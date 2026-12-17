import Foundation

/// A hypothesis from a streaming recognizer: the phrase heard so far, revised as audio
/// arrives (volatile) until it is final. Used only to spot keywords fast; whisper still
/// produces the transcript.
public struct LiveHypothesis: Sendable, Equatable {
    public let text: String
    public let isFinal: Bool

    public init(text: String, isFinal: Bool) {
        self.text = text
        self.isFinal = isFinal
    }
}

public protocol LiveTranscriber: Sendable {
    /// Starts recognizing 16 kHz mono audio passed to `append`.
    func start(language: TranscriptionLanguage) async throws -> AsyncStream<LiveHypothesis>
    func append(_ samples: [Float]) async
    func finish() async
}

/// Raises each keyword occurrence once while a streaming phrase is revised again and again.
///
/// A volatile hypothesis repeats the whole phrase so far; an alert fires when a rule appears
/// more times than already alerted in that phrase. A final hypothesis closes the phrase.
public struct LiveKeywordTracker: Sendable {
    private var alertedInPhrase: [UUID: Int] = [:]

    public init() {}

    /// Rules that just gained an occurrence.
    public mutating func newOccurrences(in hypothesis: LiveHypothesis, matcher: KeywordMatcher) -> [KeywordMatcher.Match] {
        var fresh: [KeywordMatcher.Match] = []
        let counts = Dictionary(grouping: matcher.allMatches(in: hypothesis.text), by: \.ruleID)
        for (ruleID, matches) in counts {
            let already = alertedInPhrase[ruleID, default: 0]
            if matches.count > already {
                fresh += matches[already...]
                alertedInPhrase[ruleID] = matches.count
            }
        }
        if hypothesis.isFinal { alertedInPhrase.removeAll() }
        return fresh
    }

    public mutating func reset() {
        alertedInPhrase.removeAll()
    }
}

/// Keeps whisper from alerting again for an occurrence the fast path already announced.
/// Whisper lags by up to ~15 s, so each fast alert covers one whisper match of the same rule
/// within that window; a whisper match with nothing to cover is something the fast path
/// missed, and alerts.
public struct AlertReconciler: Sendable {
    private var pending: [UUID: [Date]] = [:]
    public static let window: TimeInterval = 25

    public init() {}

    public mutating func recordFast(_ ruleID: UUID, at date: Date) {
        pending[ruleID, default: []].append(date)
    }

    /// True if this whisper match was already announced by the fast path.
    public mutating func coveredByFast(_ ruleID: UUID, at date: Date) -> Bool {
        var dates = pending[ruleID, default: []].filter { date.timeIntervalSince($0) < Self.window }
        defer { pending[ruleID] = dates }
        guard !dates.isEmpty else { return false }
        dates.removeFirst()
        return true
    }

    public mutating func reset() {
        pending.removeAll()
    }
}
