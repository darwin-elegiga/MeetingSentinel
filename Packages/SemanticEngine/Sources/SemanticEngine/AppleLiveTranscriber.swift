import AVFoundation
import Foundation
import SentinelCore
import Speech

/// Streaming speech recognition with Apple's on-device SpeechTranscriber, used only to spot
/// keywords within a second or two of being said. Whisper, slower but more accurate, still
/// writes the transcript. Audio stays on the Mac.
public actor AppleLiveTranscriber: LiveTranscriber {
    private var analyzer: SpeechAnalyzer?
    private var input: AsyncStream<AnalyzerInput>.Continuation?
    private var resultsTask: Task<Void, Never>?
    private var format: AVAudioFormat?
    private var converter: AVAudioConverter?
    private let sourceFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: SpeechAudio.sampleRate, channels: 1, interleaved: false)!

    public init() {}

    public enum LiveTranscriberError: LocalizedError {
        case unsupportedLanguage
        public var errorDescription: String? { "El reconocimiento de voz de Apple no admite este idioma en este Mac." }
    }

    public func start(language: TranscriptionLanguage) async throws -> AsyncStream<LiveHypothesis> {
        await finish()
        let wanted = Locale(identifier: language == .english ? "en-US" : "es-ES")
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: wanted) else { throw LiveTranscriberError.unsupportedLanguage }
        let transcriber = SpeechTranscriber(locale: locale, preset: .progressiveTranscription)
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            try await request.downloadAndInstall()
        }
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber])
        let (inputSequence, inputBuilder) = AsyncStream.makeStream(of: AnalyzerInput.self)
        try await analyzer.start(inputSequence: inputSequence)

        let (hypotheses, output) = AsyncStream.makeStream(of: LiveHypothesis.self, bufferingPolicy: .bufferingNewest(32))
        resultsTask = Task {
            do {
                for try await result in transcriber.results {
                    output.yield(LiveHypothesis(text: String(result.text.characters), isFinal: result.isFinal))
                }
            } catch {}
            output.finish()
        }
        self.analyzer = analyzer
        self.input = inputBuilder
        self.format = format
        if let format, format != sourceFormat { converter = AVAudioConverter(from: sourceFormat, to: format) } else { converter = nil }
        return hypotheses
    }

    public func append(_ samples: [Float]) {
        guard let input, !samples.isEmpty,
              let buffer = AVAudioPCMBuffer(pcmFormat: sourceFormat, frameCapacity: AVAudioFrameCount(samples.count)) else { return }
        buffer.frameLength = buffer.frameCapacity
        samples.withUnsafeBufferPointer { buffer.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
        guard let converter, let format else {
            input.yield(AnalyzerInput(buffer: buffer))
            return
        }
        let capacity = AVAudioFrameCount(Double(samples.count) * format.sampleRate / sourceFormat.sampleRate) + 64
        guard let converted = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return }
        var consumed = false
        _ = converter.convert(to: converted, error: nil) { _, status in
            if consumed { status.pointee = .noDataNow; return nil }
            consumed = true
            status.pointee = .haveData
            return buffer
        }
        if converted.frameLength > 0 { input.yield(AnalyzerInput(buffer: converted)) }
    }

    public func finish() async {
        input?.finish()
        input = nil
        if let analyzer { try? await analyzer.finalizeAndFinishThroughEndOfInput() }
        analyzer = nil
        await resultsTask?.value
        resultsTask = nil
        converter = nil
    }
}
