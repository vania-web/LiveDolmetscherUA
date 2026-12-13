import Combine
import Foundation

/// Rolling loudness history for the waveform. Kept separate so that only the
/// visualizer redraws at audio rate.
final class AudioLevels: ObservableObject, @unchecked Sendable {
    static let barCount = 48

    @Published private(set) var input = [Float](repeating: 0, count: AudioLevels.barCount)
    @Published private(set) var output = [Float](repeating: 0, count: AudioLevels.barCount)

    func pushInput(_ level: Float) {
        DispatchQueue.main.async {
            self.input = Array(self.input.dropFirst()) + [level]
        }
    }

    func pushOutput(_ level: Float) {
        DispatchQueue.main.async {
            self.output = Array(self.output.dropFirst()) + [level]
        }
    }

    func reset() {
        DispatchQueue.main.async {
            self.input = [Float](repeating: 0, count: AudioLevels.barCount)
            self.output = [Float](repeating: 0, count: AudioLevels.barCount)
        }
    }
}
