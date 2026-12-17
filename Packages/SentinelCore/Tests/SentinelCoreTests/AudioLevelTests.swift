import Foundation
import Testing
@testable import SentinelCore

struct AudioLevelTests {
    @Test func zeroAmplitudeIsClampedToFloor() {
        let level = AudioLevel(meanSquare: 0, peakAmplitude: 0)
        #expect(level == .silence)
        #expect(level.isSilent)
    }

    @Test func fullScaleIsZeroDecibels() {
        let level = AudioLevel(meanSquare: 1, peakAmplitude: 1)
        #expect(abs(level.rmsDBFS) < 0.001)
        #expect(abs(level.peakDBFS) < 0.001)
        #expect(!level.isSilent)
    }

    @Test func halfAmplitudeIsAboutMinusSixDecibels() {
        let level = AudioLevel(meanSquare: 0.25, peakAmplitude: 0.5)
        #expect(abs(level.rmsDBFS - -6.0206) < 0.001)
        #expect(abs(level.peakDBFS - -6.0206) < 0.001)
    }

    @Test func normalizationClampsToMeterRange() {
        #expect(AudioLevel(rmsDBFS: 0, peakDBFS: 0).normalizedRMS() == 1)
        #expect(AudioLevel(rmsDBFS: -30, peakDBFS: -30).normalizedRMS() == 0.5)
        #expect(AudioLevel(rmsDBFS: -90, peakDBFS: -90).normalizedPeak() == 0)
        #expect(AudioLevel(rmsDBFS: 6, peakDBFS: 6).normalizedPeak() == 1)
    }
}

struct LevelAccumulatorTests {
    private func sine(amplitude: Float, frequency: Float = 1_000, sampleRate: Float = 48_000, count: Int = 48_000) -> [Float] {
        (0..<count).map { amplitude * sin(2 * .pi * frequency * Float($0) / sampleRate) }
    }

    @Test func drainWithoutAudioReturnsNoLevel() {
        let accumulator = LevelAccumulator()
        #expect(accumulator.drain() == LevelReading(level: nil, totalFrames: 0))
    }

    @Test func fullScaleSineMeasuresMinusThreeDecibelsRMS() throws {
        let accumulator = LevelAccumulator()
        let samples = sine(amplitude: 1)
        samples.withUnsafeBufferPointer { accumulator.add(samples: $0) }

        let level = try #require(accumulator.drain().level)
        #expect(abs(level.rmsDBFS - -3.0103) < 0.01)
        #expect(abs(level.peakDBFS) < 0.01)
    }

    @Test func drainStartsANewWindow() throws {
        let accumulator = LevelAccumulator()
        sine(amplitude: 1).withUnsafeBufferPointer { accumulator.add(samples: $0) }
        _ = accumulator.drain()
        sine(amplitude: 0.1).withUnsafeBufferPointer { accumulator.add(samples: $0) }

        let level = try #require(accumulator.drain().level)
        #expect(abs(level.peakDBFS - -20) < 0.05)
    }

    @Test func framesAccumulateAcrossDrainsUntilReset() {
        let accumulator = LevelAccumulator()
        accumulator.addFrames(512)
        _ = accumulator.drain()
        accumulator.addFrames(512)
        #expect(accumulator.drain().totalFrames == 1_024)

        accumulator.reset()
        #expect(accumulator.drain().totalFrames == 0)
    }

    @Test func silentBufferIsReportedAsSilence() throws {
        let accumulator = LevelAccumulator()
        [Float](repeating: 0, count: 1_024).withUnsafeBufferPointer { accumulator.add(samples: $0) }
        let level = try #require(accumulator.drain().level)
        #expect(level.isSilent)
    }
}
