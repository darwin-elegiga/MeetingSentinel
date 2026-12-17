import AVFoundation
import Foundation
import SentinelCore
import Speech
import Testing
@testable import SemanticEngine

/// Streams a Spanish fixture in real time-sized chunks and measures how soon words appear.
struct AppleLiveTranscriberTests {
    @Test func spotsWordsShortlyAfterTheyAreSaid() async throws {
        let url = URL(filePath: #filePath).deletingLastPathComponent()
            .appending(path: "../../../../Fixtures/audio/es_meeting.wav").standardized
        let file = try AVAudioFile(forReading: url)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
        try file.read(into: buffer)
        let samples = Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))

        let live = AppleLiveTranscriber()
        let hypotheses = try await live.start(language: .spanish)
        let start = ContinuousClock.now
        let collector = Task {
            var seen: [(Duration, LiveHypothesis)] = []
            for await hypothesis in hypotheses { seen.append((ContinuousClock.now - start, hypothesis)) }
            return seen
        }
        // 200 ms chunks at real-time pace, like the app.
        for chunkStart in stride(from: 0, to: samples.count, by: 3_200) {
            await live.append(Array(samples[chunkStart..<min(chunkStart + 3_200, samples.count)]))
            try await Task.sleep(for: .milliseconds(200))
        }
        await live.finish()
        let seen = await collector.value
        for (time, hypothesis) in seen.prefix(40) {
            print("LIVE \(time.formatted(.units(allowed: [.milliseconds]))) \(hypothesis.isFinal ? "FINAL" : "     ") \(hypothesis.text)")
        }
        #expect(!seen.isEmpty)
        #expect(seen.contains { !$0.1.text.isEmpty })
    }
}
