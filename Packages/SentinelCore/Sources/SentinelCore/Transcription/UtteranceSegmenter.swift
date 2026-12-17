import Foundation

/// A stretch of speech, cut at a pause, ready to transcribe.
public struct Utterance: Sendable, Equatable {
    /// 16 kHz mono samples.
    public let samples: [Float]
    /// Index of the first sample in the session's 16 kHz timeline.
    public let startSample: Int64

    public var duration: TimeInterval { Double(samples.count) / SpeechAudio.sampleRate }
}

/// Splits a continuous 16 kHz stream into utterances with an energy-based voice detector.
///
/// Each utterance is transcribed once. Cuts happen at pauses; when someone talks longer than
/// `maxUtterance`, the cut goes at the quietest moment of the last `cutSearchWindow` seconds,
/// so words are rarely split and no overlap (with its duplicate text) is needed.
public struct UtteranceSegmenter: Sendable {
    public struct Configuration: Sendable {
        public var frameDuration: TimeInterval = 0.03
        public var minSpeech: TimeInterval = 0.4
        public var endSilence: TimeInterval = 0.6
        public var maxUtterance: TimeInterval = 12
        public var cutSearchWindow: TimeInterval = 2
        public var preRoll: TimeInterval = 0.2
        /// A frame is speech when it is this far above the tracked noise floor…
        public var thresholdAboveNoiseDB: Float = 10
        /// …and never below this absolute level.
        public var minimumSpeechDBFS: Float = -55

        public init() {}
    }

    private let config: Configuration
    private let frameLength: Int
    private var pending: [Float] = []
    private var preRoll: [Float] = []
    private var current: [Float] = []
    private var currentFrameEnergies: [Float] = []
    private var currentStart: Int64 = 0
    private var inSpeech = false
    private var speechFrames = 0
    private var silentRun = 0
    private var noiseFloorDB: Float = -70
    /// Samples received so far (the session's 16 kHz timeline).
    public private(set) var totalSamples: Int64 = 0

    public init(configuration: Configuration = Configuration()) {
        config = configuration
        frameLength = Int(configuration.frameDuration * SpeechAudio.sampleRate)
    }

    public mutating func append(_ samples: [Float]) -> [Utterance] {
        pending.append(contentsOf: samples)
        var output: [Utterance] = []
        var offset = 0
        while pending.count - offset >= frameLength {
            let frame = Array(pending[offset..<offset + frameLength])
            offset += frameLength
            if let utterance = process(frame: frame) { output.append(utterance) }
        }
        pending.removeFirst(offset)
        return output
    }

    /// Ends the current utterance (on pause or stop) if it holds enough speech.
    public mutating func flush() -> Utterance? {
        defer { resetToIdle() }
        guard inSpeech, Double(speechFrames) * config.frameDuration >= config.minSpeech else { return nil }
        return Utterance(samples: current, startSample: currentStart)
    }

    // MARK: - Frames

    private mutating func process(frame: [Float]) -> Utterance? {
        let frameStart = totalSamples
        totalSamples += Int64(frame.count)
        let energy = Self.energyDB(frame)
        let isSpeech = energy > max(noiseFloorDB + config.thresholdAboveNoiseDB, config.minimumSpeechDBFS)
        if !isSpeech { trackNoise(energy) }

        guard inSpeech else {
            if isSpeech {
                inSpeech = true
                current = preRoll + frame
                currentFrameEnergies = Array(repeating: energy, count: preRoll.count / frameLength) + [energy]
                currentStart = frameStart - Int64(preRoll.count)
                speechFrames = 1
                silentRun = 0
                preRoll.removeAll(keepingCapacity: true)
            } else {
                preRoll.append(contentsOf: frame)
                // Whole frames only, so frame energies stay aligned with sample offsets.
                let maxPreRoll = Int(config.preRoll / config.frameDuration) * frameLength
                if preRoll.count > maxPreRoll { preRoll.removeFirst(preRoll.count - maxPreRoll) }
            }
            return nil
        }

        current.append(contentsOf: frame)
        currentFrameEnergies.append(energy)
        if isSpeech {
            speechFrames += 1
            silentRun = 0
        } else {
            silentRun += 1
        }

        if Double(silentRun) * config.frameDuration >= config.endSilence {
            return flush()
        }
        if Double(current.count) / SpeechAudio.sampleRate >= config.maxUtterance {
            return cutAtQuietestFrame()
        }
        return nil
    }

    private mutating func cutAtQuietestFrame() -> Utterance {
        let searchFrames = min(Int(config.cutSearchWindow / config.frameDuration), currentFrameEnergies.count - 1)
        let firstCandidate = currentFrameEnergies.count - searchFrames
        let quietest = (firstCandidate..<currentFrameEnergies.count).min { currentFrameEnergies[$0] < currentFrameEnergies[$1] } ?? currentFrameEnergies.count
        let cutSample = min(quietest * frameLength, current.count)

        let utterance = Utterance(samples: Array(current[..<cutSample]), startSample: currentStart)
        current = Array(current[cutSample...])
        currentFrameEnergies = Array(currentFrameEnergies[min(quietest, currentFrameEnergies.count)...])
        currentStart += Int64(cutSample)
        speechFrames = currentFrameEnergies.count
        return utterance
    }

    private mutating func resetToIdle() {
        inSpeech = false
        current.removeAll(keepingCapacity: true)
        currentFrameEnergies.removeAll(keepingCapacity: true)
        speechFrames = 0
        silentRun = 0
    }

    private mutating func trackNoise(_ energy: Float) {
        // Falls fast, rises slowly: speech bursts barely move it, a noisier room does over seconds.
        noiseFloorDB = energy < noiseFloorDB ? energy : noiseFloorDB * 0.98 + energy * 0.02
    }

    static func energyDB(_ frame: [Float]) -> Float {
        guard !frame.isEmpty else { return AudioLevel.floorDBFS }
        let meanSquare = frame.reduce(Float(0)) { $0 + $1 * $1 } / Float(frame.count)
        guard meanSquare > 0 else { return AudioLevel.floorDBFS }
        return max(10 * log10(meanSquare), AudioLevel.floorDBFS)
    }
}
