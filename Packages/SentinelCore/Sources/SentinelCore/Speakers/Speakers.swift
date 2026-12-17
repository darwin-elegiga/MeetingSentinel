import Foundation

/// A stretch of audio attributed to one voice, in the session's 16 kHz sample timeline.
public struct SpeakerTurn: Sendable, Equatable {
    /// Zero-based slot the diarizer assigned to this voice. Stable within one session.
    public let speaker: Int
    public let startSample: Int64
    public let endSample: Int64

    public init(speaker: Int, startSample: Int64, endSample: Int64) {
        self.speaker = speaker
        self.startSample = startSample
        self.endSample = endSample
    }
}

/// Tells voices apart (not who they are). Fed the same 16 kHz stream as transcription.
public protocol SpeakerDiarizer: Sendable {
    /// Adds audio; returns turns that became final.
    func process(_ samples: [Float]) async throws -> [SpeakerTurn]
    /// Ends the stream; returns the remaining turns.
    func finish() async throws -> [SpeakerTurn]
    /// Releases the models.
    func unload() async
}

/// Collects finalized turns and answers "who spoke this utterance?".
public struct SpeakerTimeline: Sendable {
    private var turns: [SpeakerTurn] = []
    /// Everything before this sample has been diarized.
    public private(set) var finalizedUpTo: Int64 = 0

    /// Fraction of the utterance one voice must cover to be credited with it.
    static let minimumCoverage = 0.4

    public init() {}

    public mutating func add(_ newTurns: [SpeakerTurn]) {
        turns.append(contentsOf: newTurns)
        if let end = newTurns.map(\.endSample).max() { finalizedUpTo = max(finalizedUpTo, end) }
    }

    /// Marks the whole stream as diarized (after `finish`).
    public mutating func markFinalized(upTo sample: Int64) {
        finalizedUpTo = max(finalizedUpTo, sample)
    }

    /// The voice that covers most of the range, if it covers enough of it.
    /// Nil when nobody does: overlapping talk, or audio the diarizer has not finalized yet.
    public func speaker(from start: Int64, to end: Int64) -> Int? {
        guard end > start else { return nil }
        var overlap: [Int: Int64] = [:]
        for turn in turns where turn.endSample > start && turn.startSample < end {
            overlap[turn.speaker, default: 0] += min(end, turn.endSample) - max(start, turn.startSample)
        }
        guard let best = overlap.max(by: { $0.value < $1.value }) else { return nil }
        return Double(best.value) / Double(end - start) >= Self.minimumCoverage ? best.key : nil
    }

    /// True once the diarizer has passed the end of the range: waiting longer will not help.
    public func isSettled(upTo end: Int64) -> Bool {
        finalizedUpTo >= end
    }

    public mutating func reset() {
        turns.removeAll()
        finalizedUpTo = 0
    }
}

/// Labels shown for each voice. Names typed by the user last only for the current meeting:
/// no voiceprints are stored between sessions.
public struct SpeakerNames: Sendable, Equatable {
    private var custom: [Int: String] = [:]

    public init() {}

    public func name(for speaker: Int) -> String {
        custom[speaker] ?? "Hablante \(speaker + 1)"
    }

    public mutating func rename(_ speaker: Int, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        custom[speaker] = trimmed.isEmpty ? nil : trimmed
    }

    public mutating func reset() {
        custom.removeAll()
    }
}
