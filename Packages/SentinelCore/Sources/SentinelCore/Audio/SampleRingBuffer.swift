import Synchronization

/// Fixed-size mono sample queue between the real-time audio thread and speech processing.
///
/// `write` runs on the Core Audio IO thread: it downmixes in place, never allocates and holds
/// the lock only while copying. When the reader falls behind, the oldest audio is dropped.
/// Everything lives in memory only.
public final class SampleRingBuffer: Sendable {
    private struct State {
        var storage: [Float]
        var readIndex = 0
        var count = 0
        var droppedSamples = 0
    }

    private let state: Mutex<State>
    public let capacity: Int

    public init(capacity: Int) {
        precondition(capacity > 0)
        self.capacity = capacity
        state = Mutex(State(storage: [Float](repeating: 0, count: capacity)))
    }

    /// Writes interleaved audio, averaging the channels into mono.
    public func write(interleaved samples: UnsafeBufferPointer<Float>, channels: Int) {
        guard let base = samples.baseAddress, channels > 0 else { return }
        let frames = samples.count / channels
        guard frames > 0 else { return }
        let scale = 1 / Float(channels)
        state.withLock { state in
            for frame in 0..<frames {
                var sum: Float = 0
                for channel in 0..<channels { sum += base[frame * channels + channel] }
                let writeIndex = (state.readIndex + state.count) % capacity
                state.storage[writeIndex] = sum * scale
                if state.count == capacity {
                    state.readIndex = (state.readIndex + 1) % capacity
                    state.droppedSamples += 1
                } else {
                    state.count += 1
                }
            }
        }
    }

    /// Removes and returns everything buffered, oldest first.
    public func drain() -> [Float] {
        state.withLock { state in
            var output = [Float]()
            output.reserveCapacity(state.count)
            for offset in 0..<state.count {
                output.append(state.storage[(state.readIndex + offset) % capacity])
            }
            state.readIndex = 0
            state.count = 0
            return output
        }
    }

    /// Samples lost because the reader fell behind, since the last reset.
    public var droppedSamples: Int { state.withLock { $0.droppedSamples } }

    public func reset() {
        state.withLock { state in
            state.readIndex = 0
            state.count = 0
            state.droppedSamples = 0
        }
    }
}
