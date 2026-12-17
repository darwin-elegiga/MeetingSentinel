import FluidAudio
import Foundation
import SentinelCore

/// Speaker diarization with FluidAudio's streaming Sortformer (Core ML, on device).
///
/// Chosen after comparing Sortformer, LS-EEND and pyannote on our synthetic conversations:
/// Sortformer told apart the most voices. It handles at most 4 speakers; more get merged.
/// With synthetic voices every engine mostly separated by gender, so treat labels as a hint.
public actor SortformerSpeakerDiarizer: SpeakerDiarizer {
    private var diarizer: SortformerDiarizer?
    private var reported: Set<UUID> = []

    private init(diarizer: SortformerDiarizer) {
        self.diarizer = diarizer
    }

    /// Loads the models, downloading them (~234 MB) the first time.
    public static func load() async throws -> SortformerSpeakerDiarizer {
        let models = try await SortformerModels.loadFromHuggingFace(config: .default, cacheDirectory: DiarizationModelDirectory.url)
        let diarizer = SortformerDiarizer(config: .default)
        diarizer.initialize(models: models)
        return SortformerSpeakerDiarizer(diarizer: diarizer)
    }

    public func process(_ samples: [Float]) throws -> [SpeakerTurn] {
        guard let diarizer, !samples.isEmpty else { return [] }
        _ = try diarizer.process(samples: samples, sourceSampleRate: nil)
        return newFinalizedTurns(of: diarizer)
    }

    public func finish() throws -> [SpeakerTurn] {
        guard let diarizer else { return [] }
        diarizer.timeline.finalize()
        return newFinalizedTurns(of: diarizer)
    }

    public func unload() {
        diarizer = nil
        reported.removeAll()
    }

    /// Finalized segments not handed out yet, in the 16 kHz sample timeline.
    private func newFinalizedTurns(of diarizer: SortformerDiarizer) -> [SpeakerTurn] {
        let fresh = diarizer.timeline.speakers.values
            .flatMap(\.finalizedSegments)
            .filter { !reported.contains($0.id) }
        reported.formUnion(fresh.map(\.id))
        return fresh
            .map { SpeakerTurn(speaker: $0.speakerIndex, startSample: Self.sample($0.startTime), endSample: Self.sample($0.endTime)) }
            .sorted { $0.startSample < $1.startSample }
    }

    private static func sample(_ seconds: Float) -> Int64 {
        Int64((Double(seconds) * SpeechAudio.sampleRate).rounded())
    }
}
