import AVFoundation

/// Sample format helpers. The wire format is 24 kHz mono PCM16; the audio engine uses Float32.
enum PCM {
    static let wireSampleRate: Double = 24_000

    static func floatFormat(sampleRate: Double) -> AVAudioFormat? {
        AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1)
    }

    /// Copies the first channel. Voice processing can deliver several input channels.
    static func monoCopy(of buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        let frames = Int(buffer.frameLength)
        guard frames > 0,
              let source = buffer.floatChannelData,
              let format = floatFormat(sampleRate: buffer.format.sampleRate),
              let copy = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: buffer.frameLength),
              let target = copy.floatChannelData
        else { return nil }
        let stride = buffer.stride
        for frame in 0..<frames {
            target[0][frame] = source[0][frame * stride]
        }
        copy.frameLength = buffer.frameLength
        return copy
    }

    static func pcm16Data(from buffer: AVAudioPCMBuffer) -> Data {
        guard let channels = buffer.floatChannelData else { return Data() }
        let frames = Int(buffer.frameLength)
        var samples = [Int16](repeating: 0, count: frames)
        for frame in 0..<frames {
            let clamped = max(-1, min(1, channels[0][frame]))
            samples[frame] = Int16(clamped * Float(Int16.max)).littleEndian
        }
        return samples.withUnsafeBufferPointer { Data(buffer: $0) }
    }

    static func buffer(fromPCM16 data: Data, sampleRate: Double = wireSampleRate) -> AVAudioPCMBuffer? {
        let frames = data.count / MemoryLayout<Int16>.size
        guard frames > 0,
              let format = floatFormat(sampleRate: sampleRate),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)),
              let channels = buffer.floatChannelData
        else { return nil }
        data.withUnsafeBytes { raw in
            for frame in 0..<frames {
                let sample = Int16(littleEndian: raw.loadUnaligned(fromByteOffset: frame * 2, as: Int16.self))
                channels[0][frame] = Float(sample) / Float(Int16.max)
            }
        }
        buffer.frameLength = AVAudioFrameCount(frames)
        return buffer
    }

    /// Why a push-to-talk recording cannot be recognized, or nil if it holds sound.
    static func recordingProblem(_ buffers: [AVAudioPCMBuffer]) -> InterpreterError? {
        let seconds = buffers.reduce(0.0) { $0 + Double($1.frameLength) / $1.format.sampleRate }
        guard seconds >= 0.4 else { return .replyTooShort }
        guard buffers.contains(where: { level(of: $0) > 0.08 }) else { return .replySilent }
        return nil
    }

    /// Loudness mapped to 0...1 for the waveform.
    static func level(of buffer: AVAudioPCMBuffer) -> Float {
        let frames = Int(buffer.frameLength)
        guard frames > 0, let channels = buffer.floatChannelData else { return 0 }
        var sum: Float = 0
        for frame in 0..<frames {
            let sample = channels[0][frame * buffer.stride]
            sum += sample * sample
        }
        let rms = (sum / Float(frames)).squareRoot()
        let decibels = 20 * log10(max(rms, 1e-7))
        return max(0, min(1, (decibels + 55) / 55))
    }
}

/// Streaming sample-rate converter. Use one instance per audio stream and thread.
final class Resampler {
    private let outputFormat: AVAudioFormat
    private var converter: AVAudioConverter?

    init?(sampleRate: Double) {
        guard let format = PCM.floatFormat(sampleRate: sampleRate) else { return nil }
        outputFormat = format
    }

    func convert(_ input: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        // Always returns a buffer the caller may keep, even if the source is reused.
        if input.format.commonFormat == .pcmFormatFloat32,
           input.format.sampleRate == outputFormat.sampleRate,
           input.format.channelCount == 1 {
            return PCM.monoCopy(of: input)
        }
        if converter == nil || converter?.inputFormat != input.format {
            converter = AVAudioConverter(from: input.format, to: outputFormat)
        }
        guard let converter else { return nil }
        let ratio = outputFormat.sampleRate / input.format.sampleRate
        let capacity = AVAudioFrameCount(Double(input.frameLength) * ratio) + 64
        guard let output = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: capacity) else { return nil }

        var consumed = false
        var error: NSError?
        converter.convert(to: output, error: &error) { _, status in
            if consumed {
                status.pointee = .noDataNow
                return nil
            }
            consumed = true
            status.pointee = .haveData
            return input
        }
        return error == nil && output.frameLength > 0 ? output : nil
    }
}
