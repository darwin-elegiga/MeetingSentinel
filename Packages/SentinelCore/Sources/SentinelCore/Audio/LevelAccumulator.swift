import Accelerate
import Synchronization

/// What the UI reads from a `LevelAccumulator`.
public struct LevelReading: Sendable, Equatable {
    /// Level of the audio received since the previous drain, or nil if nothing arrived.
    public let level: AudioLevel?
    /// Frames received since the accumulator was created or last reset.
    public let totalFrames: UInt64
}

/// Collects level statistics on the real-time audio thread and hands them to the UI.
///
/// `add(samples:)` and `addFrames(_:)` run on the Core Audio IO thread: they do not allocate
/// and hold the lock only for a few arithmetic operations. The UI drains at its own pace.
public final class LevelAccumulator: Sendable {
    private struct State {
        var sumOfSquares: Double = 0
        var sampleCount: Int = 0
        var peak: Float = 0
        var totalFrames: UInt64 = 0
    }

    private let state = Mutex(State())

    public init() {}

    public func add(samples: UnsafeBufferPointer<Float>) {
        guard let base = samples.baseAddress, !samples.isEmpty else { return }
        let count = vDSP_Length(samples.count)
        var sumOfSquares: Float = 0
        var peak: Float = 0
        vDSP_svesq(base, 1, &sumOfSquares, count)
        vDSP_maxmgv(base, 1, &peak, count)
        state.withLock { state in
            state.sumOfSquares += Double(sumOfSquares)
            state.sampleCount += samples.count
            state.peak = max(state.peak, peak)
        }
    }

    public func addFrames(_ frames: Int) {
        guard frames > 0 else { return }
        state.withLock { $0.totalFrames &+= UInt64(frames) }
    }

    /// Returns the level since the last drain and starts a new measurement window.
    public func drain() -> LevelReading {
        state.withLock { state in
            defer {
                state.sumOfSquares = 0
                state.sampleCount = 0
                state.peak = 0
            }
            guard state.sampleCount > 0 else {
                return LevelReading(level: nil, totalFrames: state.totalFrames)
            }
            let meanSquare = Float(state.sumOfSquares / Double(state.sampleCount))
            return LevelReading(
                level: AudioLevel(meanSquare: meanSquare, peakAmplitude: state.peak),
                totalFrames: state.totalFrames
            )
        }
    }

    public func reset() {
        state.withLock { $0 = State() }
    }
}
