import Foundation
import Testing
@testable import SentinelCore

struct SpeechResamplerTests {
    private func sine(frequency: Float, sampleRate: Double, seconds: Double) -> [Float] {
        (0..<Int(sampleRate * seconds)).map { 0.5 * sin(2 * .pi * frequency * Float($0) / Float(sampleRate)) }
    }

    @Test func convertsFortyEightKilohertzToSixteenInBlocks() throws {
        let resampler = try #require(SpeechResampler(inputSampleRate: 48_000))
        let input = sine(frequency: 440, sampleRate: 48_000, seconds: 2)
        // Feed 100 ms blocks, as the live pipeline does.
        let output = stride(from: 0, to: input.count, by: 4_800).flatMap {
            resampler.resample(Array(input[$0..<min($0 + 4_800, input.count)]))
        }

        // The high-quality filter holds back ~14 ms (measured 226 samples) for the next block.
        #expect(output.count <= 32_000 && 32_000 - output.count < 400)
        // Same tone, same loudness: RMS of a 0.5 sine is about 0.354.
        let steady = output.dropFirst(1_000)
        let rms = (steady.reduce(0) { $0 + $1 * $1 } / Float(steady.count)).squareRoot()
        #expect(abs(rms - 0.3536) < 0.01)
    }

    @Test func passesThroughSixteenKilohertz() throws {
        let resampler = try #require(SpeechResampler(inputSampleRate: 16_000))
        let output = resampler.resample(sine(frequency: 440, sampleRate: 16_000, seconds: 1))
        #expect(abs(output.count - 16_000) < 100)
    }

    @Test func rejectsInvalidRate() {
        #expect(SpeechResampler(inputSampleRate: 0) == nil)
    }
}
