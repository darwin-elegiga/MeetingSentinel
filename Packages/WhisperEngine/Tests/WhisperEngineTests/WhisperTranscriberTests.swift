import AVFoundation
import Foundation
import SentinelCore
import Testing
@testable import WhisperEngine

/// Integration tests against the real model and the recorded fixtures in Fixtures/audio.
/// They are skipped when the model has not been downloaded (Scripts/download-model.sh).
private enum Fixture {
    static let modelURL = FileManager.default.homeDirectoryForCurrentUser
        .appending(path: "Library/Application Support/Meeting Sentinel/Models/ggml-large-v3-turbo-q5_0.bin")

    static var modelAvailable: Bool { FileManager.default.fileExists(atPath: modelURL.path) }

    static func audio(_ name: String) throws -> [Float] {
        let url = URL(filePath: #filePath)
            .deletingLastPathComponent()
            .appending(path: "../../../../Fixtures/audio/\(name).wav")
            .standardized
        let file = try AVAudioFile(forReading: url)
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: SpeechAudio.sampleRate, channels: 1))
        #expect(file.processingFormat.sampleRate == SpeechAudio.sampleRate)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(file.length)))
        try file.read(into: buffer)
        let channel = try #require(buffer.floatChannelData?[0])
        return Array(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
    }

    static func text(of result: TranscriptionResult) -> String {
        result.segments.map(\.text).joined(separator: " ").lowercased()
    }
}

/// Loads the model for one test and always frees it: ggml aborts at exit if a model is still loaded.
private func withTranscriber(_ body: (WhisperTranscriber) async throws -> Void) async throws {
    let transcriber = try WhisperTranscriber(modelURL: Fixture.modelURL)
    do {
        try await body(transcriber)
    } catch {
        await transcriber.unload()
        throw error
    }
    await transcriber.unload()
}

@Suite(.enabled(if: Fixture.modelAvailable, "Whisper model not downloaded"), .serialized)
struct WhisperTranscriberTests {

    @Test func transcribesEnglishWithAutomaticLanguage() async throws {
        try await withTranscriber { transcriber in
            let result = try await transcriber.transcribe(TranscriptionRequest(samples: Fixture.audio("en_meeting"), language: .automatic))
            let text = Fixture.text(of: result)

            #expect(result.language == "en")
            #expect(text.contains("production"))
            #expect(text.contains("rollback"))
            #expect(text.contains("ownership"))
            print("en_meeting: \(result.processingDuration) → \(text)")
        }
    }

    @Test func transcribesSpanishWithAutomaticLanguage() async throws {
        try await withTranscriber { transcriber in
            let result = try await transcriber.transcribe(TranscriptionRequest(samples: Fixture.audio("es_meeting"), language: .automatic))
            let text = Fixture.text(of: result)

            #expect(result.language == "es")
            #expect(text.contains("producción"))
            #expect(text.contains("bloqueo"))
            print("es_meeting: \(result.processingDuration) → \(text)")
        }
    }

    @Test func fixedLanguageIsFasterThanAutomatic() async throws {
        try await withTranscriber { transcriber in
            let samples = try Fixture.audio("es_decision")
            _ = try await transcriber.transcribe(TranscriptionRequest(samples: samples, language: .spanish)) // warm-up
            let automatic = try await transcriber.transcribe(TranscriptionRequest(samples: samples, language: .automatic))
            let fixed = try await transcriber.transcribe(TranscriptionRequest(samples: samples, language: .spanish))

            #expect(fixed.language == "es")
            #expect(Fixture.text(of: fixed).contains("revertir"))
            #expect(fixed.processingDuration < automatic.processingDuration)
            print("es_decision: automatic \(automatic.processingDuration), fixed \(fixed.processingDuration)")
        }
    }

    @Test func promptHelpsWithTicketIdentifiers() async throws {
        try await withTranscriber { transcriber in
            let result = try await transcriber.transcribe(TranscriptionRequest(
                samples: Fixture.audio("en_meeting"),
                language: .english,
                prompt: "Glossary: TCK-434763, rollback, deployment, production."
            ))
            #expect(Fixture.text(of: result).contains("tck-434763"))
        }
    }

    /// One warm model, every fixture, both language modes: no repeated sentences, and timings.
    @Test func noRepetitionsAndWarmTimings() async throws {
        try await withTranscriber { transcriber in
            let names = ["en_meeting", "en_hypothetical", "es_meeting", "es_decision"]
            _ = try await transcriber.transcribe(TranscriptionRequest(samples: Fixture.audio("es_decision"), language: .spanish))
            for name in names {
                let samples = try Fixture.audio(name)
                for language in [TranscriptionLanguage.automatic, name.hasPrefix("en") ? .english : .spanish] {
                    let result = try await transcriber.transcribe(TranscriptionRequest(samples: samples, language: language))
                    let text = result.segments.map(\.text).joined(separator: " ")
                    #expect(TranscriptFilter.removingRepeatedSentences(text) == text, "Repeated sentence in \(name): \(text)")
                    let audioSeconds = Double(samples.count) / SpeechAudio.sampleRate
                    print(String(format: "TIMING %@ %@ audio %.1fs → %@", name, language.rawValue, audioSeconds, result.processingDuration.formatted(.units(allowed: [.milliseconds]))))
                }
            }
        }
    }

    /// The live pipeline on real speech: four clips separated by pauses, fed in 100 ms blocks
    /// through the voice detector, each utterance transcribed and filtered like the app does.
    @Test func pipelineSplitsRealSpeechAtPausesAndTranscribesEachPart() async throws {
        try await withTranscriber { transcriber in
            let pause = [Float](repeating: 0, count: Int(SpeechAudio.sampleRate * 1.5))
            let names = ["en_meeting", "es_meeting", "en_hypothetical", "es_decision"]
            var stream: [Float] = pause
            for name in names { stream += try Fixture.audio(name) + pause }

            var segmenter = UtteranceSegmenter()
            var utterances: [Utterance] = []
            for start in stride(from: 0, to: stream.count, by: 1_600) {
                utterances += segmenter.append(Array(stream[start..<min(start + 1_600, stream.count)]))
            }
            if let last = segmenter.flush() { utterances.append(last) }

            var lines: [String] = []
            for utterance in utterances {
                let result = try await transcriber.transcribe(TranscriptionRequest(samples: utterance.samples, language: .automatic))
                let kept = result.segments.filter { TranscriptFilter.shouldKeep($0, utteranceDuration: utterance.duration) }
                let text = TranscriptFilter.removingRepeatedSentences(kept.map(\.text).joined(separator: " "))
                print(String(format: "UTTERANCE %.1fs–%.1fs [%@] %@", Double(utterance.startSample) / SpeechAudio.sampleRate, Double(utterance.startSample) / SpeechAudio.sampleRate + utterance.duration, result.language, text))
                if !text.isEmpty { lines.append(text.lowercased()) }
            }

            let all = lines.joined(separator: " ")
            // Nothing lost at the cuts, nothing invented in the pauses. ("alpha account": Whisper
            // writes the identifier alphaAccountId in several ways; matching it is the keyword engine's job.)
            for phrase in ["good morning", "rollback plan", "alpha account", "buenos días", "entorno de pruebas",
                           "no action required", "decidimos revertir", "el viernes"] {
                #expect(all.contains(phrase), "Missing \(phrase)")
            }
            #expect(!all.contains("gracias"))
            #expect(!all.contains("amara"))
        }
    }
}
