import AVFoundation

/// Thread-safe FIFO in front of an `AVAudioPlayerNode`.
/// Buffers stay queued until they have actually been heard, so an engine rebuild
/// (route change, AirPods reconnect) does not lose translated speech.
final class PlaybackQueue: @unchecked Sendable {
    private struct Item {
        let id: UInt64
        let buffer: AVAudioPCMBuffer
    }

    private let queue = DispatchQueue(label: "ua.livedolmetscher.playback")
    private var items: [Item] = []
    private var player: AVAudioPlayerNode?
    private var generation = 0
    private var nextID: UInt64 = 0
    private var drainWaiters: [CheckedContinuation<Void, Never>] = []
    private let busy = Locked(false)

    /// Safe to read from the audio thread.
    var isBusy: Bool { busy.withLock { $0 } }

    /// Call only after the engine that owns `player` has started.
    func attach(_ player: AVAudioPlayerNode) {
        queue.sync {
            self.player = player
            generation += 1
            items.forEach(schedule)
        }
    }

    func detach() {
        queue.sync {
            generation += 1
            player?.stop()
            player = nil
        }
    }

    func enqueue(_ buffer: AVAudioPCMBuffer) {
        busy.withLock { $0 = true }
        queue.async {
            self.nextID += 1
            let item = Item(id: self.nextID, buffer: buffer)
            self.items.append(item)
            self.schedule(item)
        }
    }

    func flush() {
        queue.sync {
            generation += 1
            items.removeAll()
            player?.stop()
            finishIfIdle()
        }
    }

    func waitUntilDrained() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            queue.async {
                if self.items.isEmpty {
                    continuation.resume()
                } else {
                    self.drainWaiters.append(continuation)
                }
            }
        }
    }

    // MARK: - Private (on `queue`)

    private func schedule(_ item: Item) {
        guard let player, player.engine?.isRunning == true else { return }
        let scheduledGeneration = generation
        player.scheduleBuffer(item.buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            guard let self else { return }
            self.queue.async {
                // `stop()` also fires completions; those belong to an older generation.
                guard scheduledGeneration == self.generation else { return }
                self.items.removeAll { $0.id == item.id }
                self.finishIfIdle()
            }
        }
        if !player.isPlaying {
            player.play()
        }
    }

    private func finishIfIdle() {
        guard items.isEmpty else { return }
        busy.withLock { $0 = false }
        let waiters = drainWaiters
        drainWaiters.removeAll()
        waiters.forEach { $0.resume() }
    }
}
