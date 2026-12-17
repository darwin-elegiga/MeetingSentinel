import AVFoundation

/// Converts captured mono audio (usually 48 kHz) to the 16 kHz Whisper expects.
///
/// Stateful: feed consecutive blocks of one stream and the filter carries over between them,
/// so block edges add no clicks. Not thread-safe; use it from one place.
public final class SpeechResampler {
    private let converter: AVAudioConverter
    private let inputFormat: AVAudioFormat
    private let outputFormat: AVAudioFormat
    private let ratio: Double

    public init?(inputSampleRate: Double) {
        guard inputSampleRate > 0,
              let input = AVAudioFormat(standardFormatWithSampleRate: inputSampleRate, channels: 1),
              let output = AVAudioFormat(standardFormatWithSampleRate: SpeechAudio.sampleRate, channels: 1),
              let converter = AVAudioConverter(from: input, to: output)
        else { return nil }
        converter.sampleRateConverterQuality = AVAudioQuality.high.rawValue
        self.converter = converter
        inputFormat = input
        outputFormat = output
        ratio = SpeechAudio.sampleRate / inputSampleRate
    }

    public func resample(_ samples: [Float]) -> [Float] {
        guard !samples.isEmpty,
              let input = AVAudioPCMBuffer(pcmFormat: inputFormat, frameCapacity: AVAudioFrameCount(samples.count)),
              let output = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: AVAudioFrameCount(Double(samples.count) * ratio) + 64),
              let inputChannel = input.floatChannelData?[0]
        else { return [] }
        samples.withUnsafeBufferPointer { inputChannel.update(from: $0.baseAddress!, count: samples.count) }
        input.frameLength = AVAudioFrameCount(samples.count)

        var delivered = false
        var error: NSError?
        converter.convert(to: output, error: &error) { _, status in
            if delivered {
                // More input will come later: keep the converter's state instead of ending the stream.
                status.pointee = .noDataNow
                return nil
            }
            delivered = true
            status.pointee = .haveData
            return input
        }
        guard error == nil, let outputChannel = output.floatChannelData?[0] else { return [] }
        return Array(UnsafeBufferPointer(start: outputChannel, count: Int(output.frameLength)))
    }
}
