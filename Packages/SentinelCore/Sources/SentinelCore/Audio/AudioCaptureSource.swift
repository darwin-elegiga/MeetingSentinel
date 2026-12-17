/// Lifecycle of a capture session, as shown to the user.
public enum CaptureState: Sendable, Equatable {
    case idle
    case capturing
    case paused
    case failed(String)

    public var canStart: Bool {
        switch self {
        case .idle, .failed: true
        case .capturing, .paused: false
        }
    }

    public var canPause: Bool { self == .capturing }
    public var canResume: Bool { self == .paused }
    public var canStop: Bool { self == .capturing || self == .paused }

    /// True while a capture session exists, paused or not: the listening indicator stays visible.
    public var isSessionActive: Bool { canStop }
}

public struct CaptureOptions: Sendable, Equatable {
    /// Silence the target's own playback while we capture it. Off by default:
    /// with a browser it mutes every tab, including the meeting itself.
    public var muteTargetOutput: Bool

    public init(muteTargetOutput: Bool = false) {
        self.muteTargetOutput = muteTargetOutput
    }
}

/// Something that captures the audio of one application and measures it.
@MainActor
public protocol AudioCaptureSource: AnyObject {
    var target: CaptureTarget { get }
    /// Filled from the audio thread; drained by the UI.
    var levels: LevelAccumulator { get }
    /// Mono audio for speech recognition, filled from the audio thread.
    var speechSamples: SampleRingBuffer { get }
    /// Sample rate of `speechSamples`, known once capture has started.
    var sampleRate: Double? { get }
    /// Human-readable format of the captured stream, once capture has started.
    var formatDescription: String? { get }

    func start(options: CaptureOptions) throws
    func pause() throws
    func resume() throws
    func stop()
}
