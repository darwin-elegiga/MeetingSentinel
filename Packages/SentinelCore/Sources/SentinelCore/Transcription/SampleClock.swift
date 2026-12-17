import Foundation

/// Maps positions in the 16 kHz sample timeline to wall-clock time.
/// Pauses stop the timeline but not the clock, so each resume adds a new anchor.
public struct SampleClock: Sendable {
    private var anchors: [(sample: Int64, date: Date)] = []

    public init() {}

    public mutating func anchor(sample: Int64, at date: Date) {
        anchors.append((sample, date))
    }

    public func date(forSample sample: Int64) -> Date? {
        guard let anchor = anchors.last(where: { $0.sample <= sample }) ?? anchors.first else { return nil }
        return anchor.date.addingTimeInterval(Double(sample - anchor.sample) / SpeechAudio.sampleRate)
    }

    public mutating func reset() {
        anchors.removeAll()
    }
}

/// Decides whether a transcript line needs translating.
public enum TranslationTarget: String, Sendable, CaseIterable, Codable {
    case off
    case spanish = "es"
    case english = "en"

    public func needsTranslation(from language: String) -> Bool {
        self != .off && language != rawValue
    }
}

public protocol TranslationService: Sendable {
    func translate(_ text: String, from source: String, to target: String) async throws -> String
}
