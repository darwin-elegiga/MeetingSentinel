import AVFoundation
import Foundation
import SentinelCore
import Testing
@testable import DiarizationEngine

/// Regression baseline on synthetic voices (Fixtures/audio/conversation-varied): Sortformer
/// told apart 3 of 4 voices (it merged the two male voices). Skipped if models are missing.
@Suite(.enabled(if: FileManager.default.fileExists(atPath: DiarizationModelDirectory.url.appending(path: "sortformer").path), "Sortformer models not downloaded"))
struct SortformerSpeakerDiarizerTests {
    @Test func labelsTurnsConsistentlyWhenStreamedInBlocks() async throws {
        let folder = URL(filePath: #filePath).deletingLastPathComponent()
            .appending(path: "../../../../Fixtures/audio/conversation-varied").standardized
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "wav" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        var stream = [Float](repeating: 0, count: 16_000)
        var turns: [(person: Substring, range: Range<Int64>)] = []
        for file in files {
            let audio = try AVAudioFile(forReading: file)
            let buffer = try #require(AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: AVAudioFrameCount(audio.length)))
            try audio.read(into: buffer)
            let start = Int64(stream.count)
            stream += UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength))
            turns.append((file.deletingPathExtension().lastPathComponent.split(separator: "_")[1], start..<Int64(stream.count)))
            stream += [Float](repeating: 0, count: 6_400)
        }

        let diarizer = try await SortformerSpeakerDiarizer.load()
        var timeline = SpeakerTimeline()
        for start in stride(from: 0, to: stream.count, by: 3_200) {
            timeline.add(try await diarizer.process(Array(stream[start..<min(start + 3_200, stream.count)])))
        }
        timeline.add(try await diarizer.finish())
        await diarizer.unload()

        let labels = turns.map { (person: $0.person, speaker: timeline.speaker(from: $0.range.lowerBound, to: $0.range.upperBound)) }
        print("SPEAKERS", labels.map { "\($0.person)→\($0.speaker.map(String.init) ?? "—")" }.joined(separator: " "))
        let byPerson = Dictionary(grouping: labels, by: \.person).mapValues { Set($0.map(\.speaker)) }
        // Every turn gets a label, each person always the same one…
        #expect(labels.allSatisfy { $0.speaker != nil })
        #expect(byPerson.values.allSatisfy { $0.count == 1 })
        // …and at least three different voices are told apart.
        #expect(Set(byPerson.values.compactMap { $0.first ?? nil }).count >= 3)
    }
}
