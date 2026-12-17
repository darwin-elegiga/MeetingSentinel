import Foundation

/// Audio handed to speech recognition: 16 kHz mono Float32, as Whisper expects.
public enum SpeechAudio {
    public static let sampleRate: Double = 16_000
}

public enum TranscriptionLanguage: String, Sendable, CaseIterable, Codable {
    case automatic = "auto"
    case spanish = "es"
    case english = "en"
}

public struct TranscriptionRequest: Sendable {
    /// 16 kHz mono samples.
    public let samples: [Float]
    public let language: TranscriptionLanguage
    /// Vocabulary hint (names, ticket IDs) to bias recognition. Optional.
    public let prompt: String?

    public init(samples: [Float], language: TranscriptionLanguage, prompt: String? = nil) {
        self.samples = samples
        self.language = language
        self.prompt = prompt
    }
}

public struct RecognizedSegment: Sendable, Equatable {
    public let text: String
    /// Seconds from the start of the request audio.
    public let start: TimeInterval
    public let end: TimeInterval
    public let noSpeechProbability: Float

    public init(text: String, start: TimeInterval, end: TimeInterval, noSpeechProbability: Float) {
        self.text = text
        self.start = start
        self.end = end
        self.noSpeechProbability = noSpeechProbability
    }
}

public struct TranscriptionResult: Sendable, Equatable {
    public let segments: [RecognizedSegment]
    /// ISO 639-1 code, detected or forced.
    public let language: String
    public let processingDuration: Duration

    public init(segments: [RecognizedSegment], language: String, processingDuration: Duration) {
        self.segments = segments
        self.language = language
        self.processingDuration = processingDuration
    }
}

public protocol TranscriptionEngine: Sendable {
    func transcribe(_ request: TranscriptionRequest) async throws -> TranscriptionResult
    /// Releases the model. Must be awaited before the process exits.
    func unload() async
}

/// One line of the live transcript.
/// A piece of a line as recognized (one whisper segment), placed in the session's 16 kHz
/// sample timeline so it can be matched with speaker turns.
public struct TranscriptPart: Sendable, Equatable {
    public let text: String
    public let startSample: Int64
    public let endSample: Int64
    /// Diarizer slot, once known.
    public var speaker: Int?

    public init(text: String, startSample: Int64, endSample: Int64, speaker: Int? = nil) {
        self.text = text
        self.startSample = startSample
        self.endSample = endSample
        self.speaker = speaker
    }
}

/// Consecutive text by one voice inside a line.
public struct SpeakerRun: Sendable, Equatable {
    public let speaker: Int?
    public let text: String
}

public struct TranscriptEntry: Sendable, Identifiable, Equatable {
    public let id: UUID
    public let spokenAt: Date
    public let text: String
    public let language: String
    public var translation: String?
    /// Voice that spoke most of the line, once known. Nil while pending or when no voice dominates.
    public var speaker: Int?
    /// The line split as recognized. A 10-second line in a lively conversation often holds
    /// more than one voice; parts let each stretch carry its own speaker.
    public var parts: [TranscriptPart]

    public init(id: UUID = UUID(), spokenAt: Date, text: String, language: String, translation: String? = nil, speaker: Int? = nil, parts: [TranscriptPart] = []) {
        self.id = id
        self.spokenAt = spokenAt
        self.text = text
        self.language = language
        self.translation = translation
        self.speaker = speaker
        self.parts = parts
    }

    /// Sets each part's speaker and the line's dominant one (by duration).
    public mutating func assignSpeakers(_ speakers: [Int?]) {
        guard speakers.count == parts.count else { return }
        var duration: [Int: Int64] = [:]
        for index in parts.indices {
            parts[index].speaker = speakers[index]
            if let speaker = speakers[index] {
                duration[speaker, default: 0] += parts[index].endSample - parts[index].startSample
            }
        }
        speaker = duration.max { $0.value < $1.value }?.key
    }

    /// The line grouped by voice. A part with no speaker stays with the previous run
    /// (it is usually a short fragment of the same turn). One run if nothing is known.
    public var speakerRuns: [SpeakerRun] {
        guard parts.contains(where: { $0.speaker != nil }) else { return [SpeakerRun(speaker: speaker, text: text)] }
        var runs: [(speaker: Int?, texts: [String])] = []
        for part in parts {
            if let last = runs.last, part.speaker == nil || part.speaker == last.speaker {
                runs[runs.count - 1].texts.append(part.text)
            } else if part.speaker == nil {
                runs.append((nil, [part.text]))
            } else if runs.count == 1, runs[0].speaker == nil {
                runs[0] = (part.speaker, runs[0].texts + [part.text])  // leading fragment joins the first voice
            } else {
                runs.append((part.speaker, [part.text]))
            }
        }
        return runs.map { SpeakerRun(speaker: $0.speaker, text: $0.texts.joined(separator: " ")) }
    }
}

/// Whisper's encoder covers 30 s with 1500 positions. Shrinking the context to the audio we
/// actually have cuts encoder time roughly in proportion (measured: 1.24 s → 0.61 s for 12.6 s
/// of speech on an M4), but with large-v3-turbo it made Whisper repeat sentences, so the
/// engine keeps it off by default.
public enum WhisperAudioContext {
    public static let full = 1_500
    static let positionsPerSecond = 50.0

    public static func size(forSampleCount count: Int, margin: Int = 64, minimum: Int = 256) -> Int {
        let seconds = Double(count) / SpeechAudio.sampleRate
        let needed = Int((seconds * positionsPerSecond).rounded(.up)) + margin
        return min(full, max(minimum, needed))
    }
}
