import AVFoundation

/// Converts microphone buffers to 24 kHz PCM16 and streams them from the audio thread.
/// While the socket is down it keeps the last few seconds and sends them after reconnecting.
final class AudioUplink: @unchecked Sendable {
    private struct State {
        var task: URLSessionWebSocketTask?
        var chunk = Data()
        var backlog: [Data] = []
        var inFlight = 0
        var resampler = Resampler(sampleRate: PCM.wireSampleRate)
    }

    private static let chunkBytes = 4_800          // 100 ms
    private static let maxBacklogChunks = 50       // 5 s
    private static let maxInFlight = 60

    private let state = Locked(State())

    func append(_ buffer: AVAudioPCMBuffer) {
        state.withLock { state in
            guard let converted = state.resampler?.convert(buffer) else { return }
            state.chunk.append(PCM.pcm16Data(from: converted))
            guard state.chunk.count >= Self.chunkBytes else { return }
            let chunk = state.chunk
            state.chunk = Data()
            if state.task == nil {
                state.backlog.append(chunk)
                if state.backlog.count > Self.maxBacklogChunks { state.backlog.removeFirst() }
            } else {
                send(chunk, state: &state)
            }
        }
    }

    /// Call once the server has applied the session configuration.
    func connect(_ task: URLSessionWebSocketTask) {
        state.withLock { state in
            state.task = task
            state.inFlight = 0
            let backlog = state.backlog
            state.backlog.removeAll()
            backlog.forEach { send($0, state: &state) }
        }
    }

    func disconnect() {
        state.withLock { $0.task = nil }
    }

    /// Sends a partly filled chunk, so the end of a phrase is not left behind.
    func flush() {
        state.withLock { state in
            guard state.task != nil, !state.chunk.isEmpty else { return }
            let chunk = state.chunk
            state.chunk = Data()
            send(chunk, state: &state)
        }
    }

    private func send(_ chunk: Data, state: inout State) {
        // Drop audio rather than queue without bound on a very slow network.
        guard let task = state.task, state.inFlight < Self.maxInFlight,
              let text = RealtimeClientMessage.json(RealtimeClientMessage.audioAppend(chunk))
        else { return }
        state.inFlight += 1
        task.send(.string(text)) { [weak self] _ in
            // Always hop off, so a synchronous completion cannot deadlock the lock.
            DispatchQueue.global().async {
                self?.state.withLock { $0.inFlight = max(0, $0.inFlight - 1) }
            }
        }
    }
}
