import Foundation
import Testing
@testable import SentinelCore

/// Synthetic 16 kHz audio: tone bursts stand in for speech, zeros or low noise for pauses.
private enum Signal {
    static let rate = Int(SpeechAudio.sampleRate)

    static func tone(_ seconds: Double, amplitude: Float = 0.3) -> [Float] {
        (0..<Int(seconds * Double(rate))).map { amplitude * sin(2 * .pi * 220 * Float($0) / Float(rate)) }
    }

    static func silence(_ seconds: Double) -> [Float] {
        [Float](repeating: 0, count: Int(seconds * Double(rate)))
    }

    /// Feeds audio in 100 ms blocks, like the live pipeline does.
    static func feed(_ samples: [Float], into segmenter: inout UtteranceSegmenter) -> [Utterance] {
        stride(from: 0, to: samples.count, by: 1_600).flatMap { start in
            segmenter.append(Array(samples[start..<min(start + 1_600, samples.count)]))
        }
    }
}

struct UtteranceSegmenterTests {
    @Test func silenceProducesNothing() {
        var segmenter = UtteranceSegmenter()
        #expect(Signal.feed(Signal.silence(5), into: &segmenter).isEmpty)
        #expect(segmenter.flush() == nil)
    }

    @Test func speechFollowedByPauseIsOneUtterance() throws {
        var segmenter = UtteranceSegmenter()
        let audio = Signal.silence(1) + Signal.tone(2) + Signal.silence(1)
        let utterances = Signal.feed(audio, into: &segmenter)

        let utterance = try #require(utterances.first)
        #expect(utterances.count == 1)
        // Starts shortly before the speech (pre-roll) and covers all of it.
        #expect(utterance.startSample <= Int64(Signal.rate))
        #expect(utterance.startSample >= Int64(Double(Signal.rate) * 0.75))
        #expect(utterance.duration >= 2)
    }

    @Test func twoPhrasesSeparatedByAPauseAreTwoUtterances() {
        var segmenter = UtteranceSegmenter()
        let audio = Signal.tone(1.5) + Signal.silence(1) + Signal.tone(1.5) + Signal.silence(1)
        #expect(Signal.feed(audio, into: &segmenter).count == 2)
    }

    @Test func shortPauseInsidePhraseDoesNotSplitIt() {
        var segmenter = UtteranceSegmenter()
        let audio = Signal.tone(1) + Signal.silence(0.3) + Signal.tone(1) + Signal.silence(1)
        #expect(Signal.feed(audio, into: &segmenter).count == 1)
    }

    @Test func clickShorterThanMinimumSpeechIsIgnored() {
        var segmenter = UtteranceSegmenter()
        let audio = Signal.silence(0.5) + Signal.tone(0.1) + Signal.silence(1)
        #expect(Signal.feed(audio, into: &segmenter).isEmpty)
    }

    @Test func longSpeechIsCutAtTheQuietestMomentWithoutLosingAudio() throws {
        var segmenter = UtteranceSegmenter()
        // 11 s of speech, a quiet dip (not a full pause), then 5 s more.
        let audio = Signal.tone(11) + Signal.tone(0.3, amplitude: 0.02) + Signal.tone(5) + Signal.silence(1)
        let utterances = Signal.feed(audio, into: &segmenter)

        #expect(utterances.count == 2)
        let first = try #require(utterances.first)
        let second = try #require(utterances.last)
        #expect(first.duration <= 12.01)
        // The cut lands inside the quiet dip (11.0–11.3 s)…
        let cut = Double(first.samples.count + Int(first.startSample)) / SpeechAudio.sampleRate
        #expect(cut >= 10.9 && cut <= 11.35)
        // …and the second utterance starts exactly where the first ended.
        #expect(second.startSample == first.startSample + Int64(first.samples.count))
    }

    @Test func flushReturnsSpeechInProgress() throws {
        var segmenter = UtteranceSegmenter()
        _ = Signal.feed(Signal.tone(1.5), into: &segmenter)
        let flushed = segmenter.flush()
        let utterance = try #require(flushed)
        #expect(utterance.duration >= 1.4)
        #expect(segmenter.flush() == nil)
    }

    @Test func timelineCountsWholeFramesOnly() {
        var segmenter = UtteranceSegmenter()
        // 2 s = 32 000 samples = 66 frames of 480 plus 320 samples waiting for the next block.
        _ = Signal.feed(Signal.silence(2), into: &segmenter)
        #expect(segmenter.totalSamples == 66 * 480)
    }
}

struct SampleRingBufferTests {
    @Test func downmixesInterleavedStereo() {
        let buffer = SampleRingBuffer(capacity: 8)
        let stereo: [Float] = [1, 0, 0.5, 0.5, -1, 1]
        stereo.withUnsafeBufferPointer { buffer.write(interleaved: $0, channels: 2) }
        #expect(buffer.drain() == [0.5, 0.5, 0])
        #expect(buffer.drain().isEmpty)
    }

    @Test func overflowDropsOldestSamples() {
        let buffer = SampleRingBuffer(capacity: 3)
        let mono: [Float] = [1, 2, 3, 4, 5]
        mono.withUnsafeBufferPointer { buffer.write(interleaved: $0, channels: 1) }
        #expect(buffer.drain() == [3, 4, 5])
        #expect(buffer.droppedSamples == 2)
    }

    @Test func keepsOrderAcrossWrapAround() {
        let buffer = SampleRingBuffer(capacity: 4)
        [Float](arrayLiteral: 1, 2, 3).withUnsafeBufferPointer { buffer.write(interleaved: $0, channels: 1) }
        _ = buffer.drain()
        [Float](arrayLiteral: 4, 5, 6).withUnsafeBufferPointer { buffer.write(interleaved: $0, channels: 1) }
        #expect(buffer.drain() == [4, 5, 6])
    }
}

struct TranscriptFilterTests {
    private func segment(_ text: String, noSpeech: Float = 0.1) -> RecognizedSegment {
        RecognizedSegment(text: text, start: 0, end: 1, noSpeechProbability: noSpeech)
    }

    @Test(arguments: [" Gracias.", "Subtítulos realizados por la comunidad de Amara.org", " Thank you.", "[MÚSICA]", "(risas)", "♪♪", "   "])
    func dropsTypicalHallucinationsInShortUtterances(text: String) {
        #expect(!TranscriptFilter.shouldKeep(segment(text), utteranceDuration: 1.5))
    }

    @Test func keepsRealSentences() {
        #expect(TranscriptFilter.shouldKeep(segment("Marta, can you take ownership of this?"), utteranceDuration: 1.5))
    }

    @Test func keepsThanksInsideLongSpeech() {
        #expect(TranscriptFilter.shouldKeep(segment("Gracias."), utteranceDuration: 8))
    }

    @Test func dropsSegmentsWhisperMarksAsNoSpeech() {
        #expect(!TranscriptFilter.shouldKeep(segment("Hello there", noSpeech: 0.95), utteranceDuration: 5))
    }

    @Test func removesSentenceThatRepeatsTheEndOfThePreviousOne() {
        let text = "Marta, can you take it? Also, we need someone to investigate the issue. We need someone to investigate the issue."
        #expect(TranscriptFilter.removingRepeatedSentences(text) == "Marta, can you take it? Also, we need someone to investigate the issue.")
    }

    @Test func removesExactRepeatsAndKeepsDistinctSentences() {
        #expect(TranscriptFilter.removingRepeatedSentences("No action required. No action required.") == "No action required.")
        #expect(TranscriptFilter.removingRepeatedSentences("Sí. ¿Puedes revisarlo? Sí.") == "Sí. ¿Puedes revisarlo? Sí.")
        #expect(TranscriptFilter.removingRepeatedSentences("Sin punto final") == "Sin punto final")
    }

    @Test func doesNotSplitOrRewriteNumbers() {
        let text = "Sobre el ticket 429.260, el despliegue será a las 10.30. Versión 2.1.0 lista."
        #expect(TranscriptFilter.removingRepeatedSentences(text) == text)
    }

    @Test func normalizationFoldsCaseAccentsAndPunctuation() {
        #expect(TranscriptFilter.normalize("  ¡Sí, PRODUCCIÓN!  ") == "si produccion")
    }
}

struct WhisperAudioContextTests {
    @Test func scalesWithAudioLengthWithinLimits() {
        #expect(WhisperAudioContext.size(forSampleCount: 16_000 * 12) == 600 + 64)
        #expect(WhisperAudioContext.size(forSampleCount: 16_000) == 256)
        #expect(WhisperAudioContext.size(forSampleCount: 16_000 * 40) == 1_500)
    }
}

struct SampleClockTests {
    @Test func mapsSamplesToDatesAcrossPauses() throws {
        var clock = SampleClock()
        let start = Date(timeIntervalSince1970: 1_000)
        clock.anchor(sample: 0, at: start)
        // Paused after 10 s of audio, resumed 60 s later.
        clock.anchor(sample: 160_000, at: start.addingTimeInterval(70))

        #expect(try #require(clock.date(forSample: 80_000)) == start.addingTimeInterval(5))
        #expect(try #require(clock.date(forSample: 176_000)) == start.addingTimeInterval(71))
    }

    @Test func noAnchorsMeansNoDate() {
        #expect(SampleClock().date(forSample: 0) == nil)
    }
}

struct TranslationTargetTests {
    @Test func translatesOnlyOtherLanguages() {
        #expect(TranslationTarget.spanish.needsTranslation(from: "en"))
        #expect(!TranslationTarget.spanish.needsTranslation(from: "es"))
        #expect(!TranslationTarget.off.needsTranslation(from: "en"))
    }
}
