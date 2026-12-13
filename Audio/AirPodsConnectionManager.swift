import AVFoundation
import Combine
import MediaPlayer

struct AudioRoute: Equatable {
    var deviceName = ""
    var isBluetooth = false
    var isAirPods = false
    var hasHeadphones = false
    var usesHeadsetMic = false

    static func current() -> AudioRoute {
        from(AVAudioSession.sharedInstance().currentRoute)
    }

    static func from(_ description: AVAudioSessionRouteDescription) -> AudioRoute {
        let bluetooth: Set<AVAudioSession.Port> = [.bluetoothA2DP, .bluetoothHFP, .bluetoothLE]
        let wired: Set<AVAudioSession.Port> = [.headphones, .usbAudio]
        let output = description.outputs.first
        var route = AudioRoute()
        route.deviceName = output?.portName ?? ""
        route.isBluetooth = output.map { bluetooth.contains($0.portType) } ?? false
        route.isAirPods = route.isBluetooth && route.deviceName.localizedCaseInsensitiveContains("airpods")
        route.hasHeadphones = route.isBluetooth || (output.map { wired.contains($0.portType) } ?? false)
        route.usesHeadsetMic = description.inputs.contains { bluetooth.contains($0.portType) }
        return route
    }
}

enum ConnectionEvent: Equatable {
    case headphonesConnected
    case headphonesDisconnected
    case interruptionBegan
    case interruptionEnded(shouldResume: Bool)
    case mediaServicesReset
    /// AirPods stem press or Lock Screen controls.
    case togglePlayPause
    case play
    case pause
}

/// Watches AirPods and other Bluetooth devices, and receives the AirPods stem controls.
@MainActor
final class AirPodsConnectionManager: ObservableObject {
    @Published private(set) var route = AudioRoute()

    var onEvent: ((ConnectionEvent) -> Void)?
    /// Set while the app itself forces the iPhone speaker, so the status card does not flicker.
    var isRouteOverridden = false {
        didSet { if !isRouteOverridden { refresh() } }
    }

    private var cancellables = Set<AnyCancellable>()
    private var commandTargets: [(MPRemoteCommand, Any)] = []

    init() {
        // Declaring the category (without activating it) lets Bluetooth devices show up in the route.
        try? AVAudioSession.sharedInstance().setCategory(
            .playAndRecord, mode: .default, options: [.allowBluetoothA2DP, .defaultToSpeaker]
        )
        refresh()
        observe(AVAudioSession.routeChangeNotification) { $0.handleRouteChange($1) }
        observe(AVAudioSession.interruptionNotification) { $0.handleInterruption($1) }
        observe(AVAudioSession.mediaServicesWereResetNotification) { manager, _ in
            manager.onEvent?(.mediaServicesReset)
        }
        // In the AirPods microphone mode a stem press arrives as "mute" instead of "pause".
        observe(AVAudioApplication.inputMuteStateChangeNotification) { manager, notification in
            guard let muted = notification.userInfo?[AVAudioApplication.muteStateKey] as? Bool else { return }
            manager.onEvent?(muted ? .pause : .play)
        }
    }

    func refresh() {
        guard !isRouteOverridden else { return }
        route = AudioRoute.current()
    }

    // MARK: - Remote controls and Lock Screen

    func activateRemoteControls() {
        guard commandTargets.isEmpty else { return }
        let center = MPRemoteCommandCenter.shared()
        register(center.togglePlayPauseCommand, event: .togglePlayPause)
        register(center.playCommand, event: .play)
        register(center.pauseCommand, event: .pause)
    }

    func deactivateRemoteControls() {
        for (command, target) in commandTargets {
            command.removeTarget(target)
            command.isEnabled = false
        }
        commandTargets.removeAll()
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        MPNowPlayingInfoCenter.default().playbackState = .stopped
    }

    func updateNowPlaying(isPaused: Bool) {
        let center = MPNowPlayingInfoCenter.default()
        center.nowPlayingInfo = [
            MPMediaItemPropertyTitle: isPaused ? Strings.nowPlayingPaused : Strings.nowPlayingListening,
            MPMediaItemPropertyArtist: "LiveDolmetscher UA",
            MPNowPlayingInfoPropertyIsLiveStream: true,
            MPNowPlayingInfoPropertyPlaybackRate: isPaused ? 0.0 : 1.0
        ]
        center.playbackState = isPaused ? .paused : .playing
    }

    // MARK: - Private

    private func register(_ command: MPRemoteCommand, event: ConnectionEvent) {
        command.isEnabled = true
        let target = command.addTarget { [weak self] _ in
            Task { @MainActor in self?.onEvent?(event) }
            return .success
        }
        commandTargets.append((command, target))
    }

    private func observe(
        _ name: Notification.Name,
        handler: @escaping @MainActor (AirPodsConnectionManager, Notification) -> Void
    ) {
        NotificationCenter.default.publisher(for: name)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] notification in
                Task { @MainActor in
                    guard let self else { return }
                    handler(self, notification)
                }
            }
            .store(in: &cancellables)
    }

    private func handleRouteChange(_ notification: Notification) {
        refresh()
        guard let raw = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
              let reason = AVAudioSession.RouteChangeReason(rawValue: raw)
        else { return }
        // Only physical changes count; category changes made by the app are ignored.
        switch reason {
        case .newDeviceAvailable:
            if AudioRoute.current().hasHeadphones { onEvent?(.headphonesConnected) }
        case .oldDeviceUnavailable:
            let previous = notification.userInfo?[AVAudioSessionRouteChangePreviousRouteKey]
                as? AVAudioSessionRouteDescription
            let hadHeadphones = previous.map { AudioRoute.from($0).hasHeadphones } ?? false
            if hadHeadphones, !AudioRoute.current().hasHeadphones { onEvent?(.headphonesDisconnected) }
        default:
            break
        }
    }

    private func handleInterruption(_ notification: Notification) {
        guard let raw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw)
        else { return }
        switch type {
        case .began:
            onEvent?(.interruptionBegan)
        case .ended:
            let options = notification.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            let shouldResume = AVAudioSession.InterruptionOptions(rawValue: options).contains(.shouldResume)
            onEvent?(.interruptionEnded(shouldResume: shouldResume))
        @unknown default:
            break
        }
    }
}
