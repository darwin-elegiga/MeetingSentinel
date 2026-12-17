import Foundation

/// Loudness of a block of audio, in decibels relative to full scale (dBFS).
public struct AudioLevel: Sendable, Equatable {
    /// Lowest level we report. Anything quieter (including digital silence) is clamped here.
    public static let floorDBFS: Float = -120
    public static let silence = AudioLevel(rmsDBFS: floorDBFS, peakDBFS: floorDBFS)

    public let rmsDBFS: Float
    public let peakDBFS: Float

    public init(rmsDBFS: Float, peakDBFS: Float) {
        self.rmsDBFS = max(rmsDBFS, Self.floorDBFS)
        self.peakDBFS = max(peakDBFS, Self.floorDBFS)
    }

    public init(meanSquare: Float, peakAmplitude: Float) {
        self.init(
            rmsDBFS: Self.decibels(amplitude: meanSquare.squareRoot()),
            peakDBFS: Self.decibels(amplitude: peakAmplitude)
        )
    }

    /// True when the block was digital silence (every sample at or below the floor).
    public var isSilent: Bool { peakDBFS <= Self.floorDBFS }

    /// RMS level mapped to 0...1 for a meter whose scale starts at `meterFloorDBFS`.
    public func normalizedRMS(meterFloorDBFS: Float = -60) -> Double {
        Self.normalize(rmsDBFS, meterFloorDBFS: meterFloorDBFS)
    }

    /// Peak level mapped to 0...1 for a meter whose scale starts at `meterFloorDBFS`.
    public func normalizedPeak(meterFloorDBFS: Float = -60) -> Double {
        Self.normalize(peakDBFS, meterFloorDBFS: meterFloorDBFS)
    }

    static func decibels(amplitude: Float) -> Float {
        guard amplitude > 0 else { return floorDBFS }
        return 20 * log10(amplitude)
    }

    private static func normalize(_ dbfs: Float, meterFloorDBFS: Float) -> Double {
        guard meterFloorDBFS < 0 else { return 0 }
        let fraction = (dbfs - meterFloorDBFS) / -meterFloorDBFS
        return Double(min(max(fraction, 0), 1))
    }
}
