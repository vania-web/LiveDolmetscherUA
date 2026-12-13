import Foundation

/// Exponential backoff with jitter.
struct ReconnectPolicy {
    var baseDelay: Double = 0.5
    var maxDelay: Double = 30
    private(set) var attempt = 0

    mutating func nextDelay(jitter: Double = Double.random(in: 0.85...1.15)) -> Double {
        attempt += 1
        let exponential = baseDelay * pow(2, Double(min(attempt - 1, 16)))
        return min(exponential, maxDelay) * jitter
    }

    mutating func reset() {
        attempt = 0
    }
}

/// Committed speech turns waiting for translation. One translation is spoken at a time.
struct TurnQueue {
    private(set) var pending: [String] = []
    private(set) var active: String?

    mutating func enqueue(_ id: String) {
        guard id != active, !pending.contains(id) else { return }
        pending.append(id)
    }

    /// The next turn to request, if nothing is being translated.
    mutating func startNext() -> String? {
        guard active == nil, !pending.isEmpty else { return nil }
        active = pending.removeFirst()
        return active
    }

    mutating func complete(_ id: String) {
        if active == id { active = nil }
    }

    mutating func reset() {
        pending.removeAll()
        active = nil
    }
}
