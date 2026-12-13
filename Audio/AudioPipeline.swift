import AVFoundation

enum AudioProfile: Equatable {
    /// Continuous listening to German.
    case listening(MicMode)
    /// Push-to-talk: the user speaks Ukrainian into the same microphone as for listening.
    /// In table mode this keeps the route, so recording starts without a Bluetooth switch.
    case replyCapture(MicMode)
    /// The German reply is played aloud through the iPhone speaker.
    case replySpeaker
}

enum AudioPipelineError: LocalizedError {
    case noInput
    case noFormat

    var errorDescription: String? { Strings.errorAudio }
}

private struct CaptureState {
    var handler: ((AVAudioPCMBuffer) -> Void)?
    var isEnabled = true
    /// Half duplex: ignore the microphone while audio comes out of a loudspeaker.
    var mutesWhilePlaying = false
}

/// Owns the `AVAudioSession` configuration and the `AVAudioEngine` graph.
@MainActor
final class AudioPipeline {
    let levels = AudioLevels()
    let playback = PlaybackQueue()

    private(set) var profile: AudioProfile?
    private var engine: AVAudioEngine?
    private var timePitch: AVAudioUnitTimePitch?
    private var configurationObserver: NSObjectProtocol?
    private let capture = Locked(CaptureState())

    var playbackSpeed: Float = 1 {
        didSet { timePitch?.rate = playbackSpeed }
    }

    /// Receives mono Float32 buffers on the audio thread.
    func setCaptureHandler(_ handler: ((AVAudioPCMBuffer) -> Void)?) {
        capture.withLock { $0.handler = handler }
    }

    func setCaptureEnabled(_ enabled: Bool) {
        capture.withLock { $0.isEnabled = enabled }
    }

    static func requestMicrophonePermission() async -> Bool {
        await AVAudioApplication.requestRecordPermission()
    }

    func activate(_ profile: AudioProfile) throws {
        teardownEngine()
        do {
            try configureSession(for: profile)
            try buildEngine(for: profile)
            self.profile = profile
        } catch {
            teardownEngine()
            self.profile = nil
            throw error
        }
    }

    /// Rebuilds the graph after a route or configuration change.
    func restart() throws {
        guard let profile else { return }
        try activate(profile)
    }

    /// Stops the engine but keeps the current profile, for phone calls and other interruptions.
    func suspend() {
        teardownEngine()
    }

    func deactivate() {
        teardownEngine()
        playback.flush()
        profile = nil
        levels.reset()
        let session = AVAudioSession.sharedInstance()
        try? session.overrideOutputAudioPort(AVAudioSession.PortOverride.none)
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
    }

    // MARK: - Session

    private func configureSession(for profile: AudioProfile) throws {
        let session = AVAudioSession.sharedInstance()
        switch profile {
        case .listening(.table), .replyCapture(.table):
            // A2DP only: the iPhone microphone is used and the AirPods keep full quality.
            try session.setCategory(.playAndRecord, mode: .default, options: [.allowBluetoothA2DP, .defaultToSpeaker])
        case .listening(.pocket):
            try session.setCategory(
                .playAndRecord, mode: .voiceChat,
                options: [.allowBluetooth, .allowBluetoothA2DP, .defaultToSpeaker]
            )
        case .replyCapture(.pocket):
            try session.setCategory(
                .playAndRecord, mode: .default,
                options: [.allowBluetooth, .allowBluetoothA2DP, .defaultToSpeaker]
            )
        case .replySpeaker:
            // No Bluetooth options, so the other person hears the iPhone itself.
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
        }
        try? session.setAllowHapticsAndSystemSoundsDuringRecording(true)
        try? session.setPreferredIOBufferDuration(0.02)
        try session.setActive(true)

        if profile == .replySpeaker {
            try session.overrideOutputAudioPort(.speaker)
        } else {
            try? session.overrideOutputAudioPort(AVAudioSession.PortOverride.none)
            selectInput(for: profile, session: session)
        }
    }

    private func selectInput(for profile: AudioProfile, session: AVAudioSession) {
        let inputs = session.availableInputs ?? []
        let preferred: AVAudioSessionPortDescription?
        if profile == .listening(.table) || profile == .replyCapture(.table) {
            preferred = inputs.first { $0.portType == .builtInMic }
        } else {
            preferred = inputs.first { $0.portType == .bluetoothHFP || $0.portType == .bluetoothLE }
        }
        try? session.setPreferredInput(preferred)
    }

    // MARK: - Engine

    private func buildEngine(for profile: AudioProfile) throws {
        let engine = AVAudioEngine()
        let needsInput = profile != .replySpeaker

        // Must be switched while the engine is stopped and before the input format is read.
        if profile == .listening(.pocket) {
            try engine.inputNode.setVoiceProcessingEnabled(true)
        }

        let player = AVAudioPlayerNode()
        let timePitch = AVAudioUnitTimePitch()
        timePitch.rate = playbackSpeed
        engine.attach(player)
        engine.attach(timePitch)
        guard let format = PCM.floatFormat(sampleRate: PCM.wireSampleRate) else {
            throw AudioPipelineError.noFormat
        }
        engine.connect(player, to: timePitch, format: format)
        engine.connect(timePitch, to: engine.mainMixerNode, format: format)

        if needsInput {
            let inputFormat = engine.inputNode.outputFormat(forBus: 0)
            guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0 else {
                throw AudioPipelineError.noInput
            }
            let outputs = AVAudioSession.sharedInstance().currentRoute.outputs
            let usesLoudspeaker = outputs.contains { $0.portType == .builtInSpeaker }
            capture.withLock { $0.mutesWhilePlaying = usesLoudspeaker && profile == .listening(.table) }
            engine.inputNode.installTap(
                onBus: 0, bufferSize: 1024, format: nil,
                block: Self.inputTap(capture: capture, levels: levels, playback: playback)
            )
        }
        engine.mainMixerNode.installTap(onBus: 0, bufferSize: 1024, format: nil, block: Self.outputTap(levels: levels))

        engine.prepare()
        try engine.start()
        self.engine = engine
        self.timePitch = timePitch
        playback.attach(player)

        configurationObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self, let current = self.engine, !current.isRunning else { return }
                try? self.restart()
            }
        }
    }

    private func teardownEngine() {
        if let configurationObserver {
            NotificationCenter.default.removeObserver(configurationObserver)
        }
        configurationObserver = nil
        playback.detach()
        if let engine {
            if profile != .replySpeaker {
                engine.inputNode.removeTap(onBus: 0)
            }
            engine.mainMixerNode.removeTap(onBus: 0)
            engine.stop()
        }
        engine = nil
        timePitch = nil
    }

    // The tap blocks run on the audio thread, so they are built outside the main actor.

    private nonisolated static func inputTap(
        capture: Locked<CaptureState>, levels: AudioLevels, playback: PlaybackQueue
    ) -> AVAudioNodeTapBlock {
        { buffer, _ in
            let state = capture.withLock { $0 }
            guard state.isEnabled, !(state.mutesWhilePlaying && playback.isBusy) else {
                levels.pushInput(0)
                return
            }
            levels.pushInput(PCM.level(of: buffer))
            if let handler = state.handler, let mono = PCM.monoCopy(of: buffer) {
                handler(mono)
            }
        }
    }

    private nonisolated static func outputTap(levels: AudioLevels) -> AVAudioNodeTapBlock {
        { buffer, _ in
            levels.pushOutput(PCM.level(of: buffer))
        }
    }
}
