import AVFoundation

/// Renders `AVSpeechSynthesizer` output into buffers, so offline speech goes through the same
/// gapless queue, speed control and waveform as the online voice.
@MainActor
final class SpeechRenderer {
    private let synthesizer = AVSpeechSynthesizer()

    func render(_ text: String, language: String, onBuffer: @escaping (AVAudioPCMBuffer) -> Void) async throws {
        guard let voice = AVSpeechSynthesisVoice(language: language) else {
            throw InterpreterError.missingVoice
        }
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice

        let produced = Locked(false)
        let pending = Locked<CheckedContinuation<Void, Never>?>(nil)
        let finish: () -> Void = {
            let continuation = pending.withLock { stored -> CheckedContinuation<Void, Never>? in
                defer { stored = nil }
                return stored
            }
            continuation?.resume()
        }

        // Safety net: some system voices never deliver the final empty buffer.
        let timeout = Task {
            try? await Task.sleep(nanoseconds: UInt64(8 + text.count / 8) * 1_000_000_000)
            if !Task.isCancelled { finish() }
        }
        defer { timeout.cancel() }

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            pending.withLock { $0 = continuation }
            synthesizer.write(utterance, toBufferCallback: Self.collector(
                produced: produced, finish: finish, onBuffer: onBuffer
            ))
        }

        // If the voice cannot be rendered to buffers, speak it directly instead.
        if !produced.withLock({ $0 }) {
            let fallback = AVSpeechUtterance(string: text)
            fallback.voice = voice
            synthesizer.speak(fallback)
        }
    }

    func stop() {
        synthesizer.stopSpeaking(at: .immediate)
    }

    /// Built outside the main actor: the synthesizer calls it on its own queue.
    private nonisolated static func collector(
        produced: Locked<Bool>,
        finish: @escaping () -> Void,
        onBuffer: @escaping (AVAudioPCMBuffer) -> Void
    ) -> AVSpeechSynthesizer.BufferCallback {
        let resampler = Resampler(sampleRate: PCM.wireSampleRate)
        return { buffer in
            guard let pcm = buffer as? AVAudioPCMBuffer, pcm.frameLength > 0 else {
                finish()
                return
            }
            guard let converted = resampler?.convert(pcm) else { return }
            produced.withLock { $0 = true }
            DispatchQueue.main.async { onBuffer(converted) }
        }
    }
}
