import Dispatch
import Foundation
import SentinelCore
import whisper

public enum WhisperError: LocalizedError {
    case modelNotFound(URL)
    case modelLoadFailed(URL)
    case inferenceFailed(Int32)
    case unloaded

    public var errorDescription: String? {
        switch self {
        case .modelNotFound(let url): "No se encuentra el modelo Whisper en \(url.path)"
        case .modelLoadFailed(let url): "No se pudo cargar el modelo Whisper \(url.lastPathComponent)"
        case .inferenceFailed(let code): "Whisper falló al transcribir (código \(code))"
        case .unloaded: "El modelo Whisper ya se ha liberado"
        }
    }
}

/// Speech-to-text with whisper.cpp (Metal on Apple Silicon).
///
/// Inference blocks for around a second, so the actor runs on its own serial queue instead of
/// tying up a thread of Swift's cooperative pool. One request at a time.
///
/// Call `unload()` before the process exits: ggml's Metal backend aborts at exit if a model is
/// still loaded.
public actor WhisperTranscriber: TranscriptionEngine {
    /// Decoding settings. Defaults are the values validated with the test fixtures.
    public struct Options: Sendable, Equatable {
        /// 1 = greedy; more = beam search.
        public var beamSize = 5
        /// Ignore text decoded earlier in the same request when decoding the next window.
        public var noContext = true
        public var suppressNonSpeechTokens = true
        /// Shrink the encoder window to the audio length. About 2x faster, but with
        /// large-v3-turbo it made Whisper repeat sentences in 3 of our 4 fixtures, whatever
        /// the margin, single-segment or timestamp settings. Off until that is solved.
        public var fitAudioContext = false
        /// Extra encoder positions (50 per second) beyond the audio when fitting the context.
        public var audioContextMargin = 64
        public var threadCount = 4

        public init() {}
    }

    private var context: OpaquePointer?
    private let options: Options
    private let queue = DispatchSerialQueue(label: "MeetingSentinel.whisper", qos: .userInitiated)

    public nonisolated var unownedExecutor: UnownedSerialExecutor {
        queue.asUnownedSerialExecutor()
    }

    /// Loads the model. Blocking (a few hundred ms): call it off the main thread.
    public init(modelURL: URL, options: Options = Options()) throws {
        guard FileManager.default.fileExists(atPath: modelURL.path) else {
            throw WhisperError.modelNotFound(modelURL)
        }
        Self.silenceLibraryLogs()
        var params = whisper_context_default_params()
        params.use_gpu = true
        params.flash_attn = true
        guard let context = whisper_init_from_file_with_params(modelURL.path, params) else {
            throw WhisperError.modelLoadFailed(modelURL)
        }
        self.context = context
        self.options = options
    }

    /// Frees the model (about 900 MB). Further requests throw `WhisperError.unloaded`.
    public func unload() {
        guard let context else { return }
        whisper_free(context)
        self.context = nil
    }

    /// Safety net only: runs on the actor's queue, but may not finish before the process exits.
    isolated deinit {
        unload()
    }

    public func transcribe(_ request: TranscriptionRequest) throws -> TranscriptionResult {
        guard let context else { throw WhisperError.unloaded }
        let started = ContinuousClock.now
        var params = whisper_full_default_params(options.beamSize > 1 ? WHISPER_SAMPLING_BEAM_SEARCH : WHISPER_SAMPLING_GREEDY)
        params.beam_search.beam_size = Int32(options.beamSize)
        params.n_threads = Int32(options.threadCount)
        params.print_progress = false
        params.print_realtime = false
        params.print_special = false
        params.print_timestamps = false
        params.no_context = options.noContext
        params.suppress_nst = options.suppressNonSpeechTokens
        params.audio_ctx = options.fitAudioContext ? Int32(WhisperAudioContext.size(forSampleCount: request.samples.count, margin: options.audioContextMargin)) : 0

        let status: Int32 = request.language.rawValue.withCString { language in
            params.language = language
            return Self.withOptionalCString(request.prompt) { prompt in
                params.initial_prompt = prompt
                return request.samples.withUnsafeBufferPointer { samples in
                    whisper_full(context, params, samples.baseAddress, Int32(samples.count))
                }
            }
        }
        guard status == 0 else { throw WhisperError.inferenceFailed(status) }

        let segments = (0..<whisper_full_n_segments(context)).map { index in
            RecognizedSegment(
                text: String(cString: whisper_full_get_segment_text(context, index)).trimmingCharacters(in: .whitespacesAndNewlines),
                start: Double(whisper_full_get_segment_t0(context, index)) / 100,
                end: Double(whisper_full_get_segment_t1(context, index)) / 100,
                noSpeechProbability: whisper_full_get_segment_no_speech_prob(context, index)
            )
        }
        let language = String(cString: whisper_lang_str(whisper_full_lang_id(context)))
        return TranscriptionResult(segments: segments, language: language, processingDuration: ContinuousClock.now - started)
    }

    private static func withOptionalCString<R>(_ string: String?, _ body: (UnsafePointer<CChar>?) -> R) -> R {
        guard let string, !string.isEmpty else { return body(nil) }
        return string.withCString { body($0) }
    }

    /// whisper.cpp and ggml print diagnostics to stderr; the app logs its own events instead.
    private static func silenceLibraryLogs() {
        whisper_log_set({ _, _, _ in }, nil)
    }
}
