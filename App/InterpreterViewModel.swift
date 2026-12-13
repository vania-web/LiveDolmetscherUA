import AVFoundation
import Combine
import UIKit

enum InterpreterPhase: Equatable {
    case idle
    case starting
    case listening
    case paused
    case reconnecting
    case interrupted
    case replyRecording
    case replyProcessing

    var isReplying: Bool { self == .replyRecording || self == .replyProcessing }
}

enum AppAlert: Identifiable, Equatable {
    case microphoneDenied
    case speechDenied
    case message(String)

    var id: String {
        switch self {
        case .microphoneDenied: return "mic"
        case .speechDenied: return "speech"
        case .message(let text): return text
        }
    }
}

/// Connects the audio pipeline, the translation engine, AirPods events and the transcript.
@MainActor
final class InterpreterViewModel: ObservableObject {
    @Published private(set) var phase: InterpreterPhase = .idle
    @Published private(set) var entries: [TranscriptEntry] = []
    @Published private(set) var latencyMilliseconds: Int?
    @Published private(set) var activeEngine: EngineKind?
    @Published var banner: String?
    @Published var alert: AppAlert?

    let settings: AppSettings
    let history: HistoryStore
    let connection: AirPodsConnectionManager
    let audio: AudioPipeline

    private var engine: LiveInterpreterProtocol?
    private var engineReady = false
    private var assembler = TranscriptAssembler() {
        didSet { entries = assembler.entries }
    }
    private var session: InterpreterSession?
    private var phaseBeforeInterruption: InterpreterPhase = .listening
    private var phaseBeforeReply: InterpreterPhase = .listening
    private var pausedByDisconnect = false
    private var heldAudio: [AVAudioPCMBuffer] = []
    private let replyBuffers = Locked<(buffers: [AVAudioPCMBuffer], seconds: Double)>(([], 0))
    private var replyTimeout: Task<Void, Never>?
    private let replyRenderer = SpeechRenderer()
    private var cancellables = Set<AnyCancellable>()

    init() {
        settings = AppSettings()
        history = HistoryStore()
        connection = AirPodsConnectionManager()
        audio = AudioPipeline()

        connection.onEvent = { [weak self] event in self?.handle(event) }
        settings.$playbackSpeed
            .sink { [weak self] speed in self?.audio.playbackSpeed = Float(speed) }
            .store(in: &cancellables)
    }

    var isRunning: Bool { phase != .idle }

    var canReply: Bool {
        engine != nil && (phase == .listening || phase == .paused || phase.isReplying)
    }

    // MARK: - Start and stop

    func toggle() {
        haptic(.heavy)
        switch phase {
        case .idle: Task { await start() }
        case .paused: resume()
        case .interrupted: recoverAudio()
        default: stop()
        }
    }

    func start() async {
        guard phase == .idle else { return }
        phase = .starting
        banner = nil

        guard await AudioPipeline.requestMicrophonePermission() else {
            phase = .idle
            alert = .microphoneDenied
            return
        }
        // The OpenAI prompts are written for German only.
        let kind = settings.language == .german ? settings.engine : .offline
        if kind == .offline, await OfflineInterpreterEngine.requestSpeechPermission() == false {
            phase = .idle
            alert = .speechDenied
            return
        }
        // The user may have pressed Stop while a permission dialog was open.
        guard phase == .starting else { return }

        assembler.reset()
        session = InterpreterSession(engine: kind, context: settings.context)
        latencyMilliseconds = nil
        do {
            let engine = makeEngine(kind)
            attach(engine, kind: kind)
            audio.setCaptureEnabled(true)
            try audio.activate(.listening(settings.micMode))
            try engine.start()
        } catch {
            stop()
            present(error)
            return
        }
        connection.activateRemoteControls()
        connection.updateNowPlaying(isPaused: false)
        connection.refresh()
        UIApplication.shared.isIdleTimerDisabled = true
    }

    func stop() {
        replyTimeout?.cancel()
        engine?.stop()
        engine = nil
        engineReady = false
        audio.setCaptureHandler(nil)
        audio.deactivate()
        connection.deactivateRemoteControls()
        connection.isRouteOverridden = false
        heldAudio.removeAll()
        pausedByDisconnect = false
        saveSession()
        activeEngine = nil
        latencyMilliseconds = nil
        phase = .idle
        UIApplication.shared.isIdleTimerDisabled = false
    }

    // MARK: - Pause

    /// Keeps the audio session alive, so that the AirPods can resume from a locked iPhone.
    func pause() {
        guard phase == .listening || phase == .reconnecting || phase == .starting else { return }
        engine?.finishCurrentPhrase()
        audio.setCaptureEnabled(false)
        audio.playback.flush()
        phase = .paused
        connection.updateNowPlaying(isPaused: true)
        haptic(.medium)
    }

    func resume() {
        guard phase == .paused else { return }
        pausedByDisconnect = false
        try? AVAudioApplication.shared.setInputMuted(false)
        audio.setCaptureEnabled(true)
        phase = engineReady ? .listening : .reconnecting
        connection.updateNowPlaying(isPaused: false)
        haptic(.medium)
    }

    // MARK: - Reply in German

    func beginReply() {
        guard let engine, phase == .listening || phase == .paused else { return }
        phaseBeforeReply = phase
        engine.finishCurrentPhrase()
        audio.playback.flush()
        replyBuffers.withLock { $0 = ([], 0) }

        let store = replyBuffers
        audio.setCaptureHandler { buffer in
            store.withLock { recording in
                guard recording.seconds < 30 else { return }
                recording.buffers.append(buffer)
                recording.seconds += Double(buffer.frameLength) / buffer.format.sampleRate
            }
        }
        phase = .replyRecording
        connection.isRouteOverridden = true
        haptic(.rigid)
        do {
            try audio.activate(.replyCapture(settings.micMode))
            audio.setCaptureEnabled(true)
        } catch {
            present(error)
            restoreListening()
        }
    }

    func endReply() {
        guard phase == .replyRecording, let engine else { return }
        phase = .replyProcessing
        haptic(.soft)
        audio.setCaptureHandler(nil)
        let recording = replyBuffers.withLock { $0.buffers }
        do {
            try audio.activate(.replySpeaker)
        } catch {
            present(error)
            restoreListening()
            return
        }
        replyTimeout?.cancel()
        replyTimeout = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 45_000_000_000)
            guard !Task.isCancelled else { return }
            self?.restoreListening()
        }
        engine.translateReply(recording)
    }

    private func finishReplyPlayback() {
        guard phase == .replyProcessing else { return }
        replyTimeout?.cancel()
        replyTimeout = Task { [weak self] in
            // Fallback in case the player never reports that it finished.
            try? await Task.sleep(nanoseconds: 60_000_000_000)
            guard !Task.isCancelled else { return }
            self?.audio.playback.flush()
        }
        Task { [weak self] in
            await self?.audio.playback.waitUntilDrained()
            self?.restoreListening()
        }
    }

    private func restoreListening() {
        guard phase.isReplying, let engine else { return }
        replyTimeout?.cancel()
        audio.setCaptureEnabled(false)
        audio.playback.flush()
        audio.setCaptureHandler(engine.captureHandler)
        connection.isRouteOverridden = false
        do {
            try audio.activate(.listening(settings.micMode))
        } catch {
            phaseBeforeInterruption = phaseBeforeReply
            phase = .interrupted
            return
        }
        phase = phaseBeforeReply
        audio.setCaptureEnabled(phase == .listening)
        if phase == .listening {
            heldAudio.forEach(audio.playback.enqueue)
        }
        heldAudio.removeAll()
    }

    // MARK: - Typed reply

    /// Adds a typed reply to the running conversation.
    func record(typed ukrainian: String, translation: String) {
        guard isRunning else { return }
        let id = UUID().uuidString
        let direction = TranslationDirection.reply(settings.language)
        assembler.updateSource(id: id, direction: direction, text: ukrainian, append: false)
        assembler.updateTranslation(id: id, direction: direction, text: translation, append: false)
        saveSession()
    }

    /// Speaks an already translated reply through the iPhone speaker, with or without a session.
    func speak(reply text: String) {
        switch phase {
        case .listening, .paused:
            phaseBeforeReply = phase
            engine?.finishCurrentPhrase()
            audio.playback.flush()
            audio.setCaptureHandler(nil)
            connection.isRouteOverridden = true
            phase = .replyProcessing
            do {
                try audio.activate(.replySpeaker)
            } catch {
                present(error)
                restoreListening()
                return
            }
            Task { [weak self] in
                await self?.renderReply(text)
                self?.finishReplyPlayback()
            }
        case .idle:
            do {
                try audio.activate(.replySpeaker)
            } catch {
                present(error)
                return
            }
            Task { [weak self] in
                await self?.renderReply(text)
                await self?.audio.playback.waitUntilDrained()
                // Listening may have started meanwhile; then the audio session is in use.
                if self?.phase == .idle { self?.audio.deactivate() }
            }
        default:
            break
        }
    }

    private func renderReply(_ text: String) async {
        do {
            try await replyRenderer.render(text, language: settings.language.localeIdentifier) { [weak self] buffer in
                guard let self, self.phase == .idle || self.phase == .replyProcessing else { return }
                self.audio.playback.enqueue(buffer)
            }
            // Let the last buffers reach the queue before anyone waits for it to drain.
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                DispatchQueue.main.async { continuation.resume() }
            }
        } catch {
            present(error)
        }
    }

    // MARK: - App lifecycle

    func appBecameActive() {
        connection.refresh()
        if phase == .interrupted { recoverAudio() }
    }

    /// Called when headphones were already connected as the app opened.
    func autoStartIfNeeded() {
        guard settings.autoStartOnAirPods, settings.didOnboard, phase == .idle,
              connection.route.isBluetooth
        else { return }
        Task { await start() }
    }

    // MARK: - AirPods and system events

    private func handle(_ event: ConnectionEvent) {
        switch event {
        case .headphonesConnected:
            headphonesConnected()
        case .headphonesDisconnected:
            headphonesDisconnected()
        case .togglePlayPause:
            switch phase {
            case .paused: resume()
            case .interrupted: recoverAudio()
            default: pause()
            }
        case .play:
            if phase == .interrupted { recoverAudio() } else { resume() }
        case .pause:
            pause()
        case .interruptionBegan:
            guard isRunning, phase != .interrupted else { return }
            if phase.isReplying { restoreListening() }
            phaseBeforeInterruption = phase
            engine?.finishCurrentPhrase()
            audio.suspend()
            phase = .interrupted
        case .interruptionEnded(let shouldResume):
            if shouldResume { recoverAudio() }
        case .mediaServicesReset:
            if isRunning, !phase.isReplying { restartAudio() }
        }
    }

    private func headphonesConnected() {
        connection.refresh()
        if phase == .idle {
            if settings.autoStartOnAirPods, connection.route.isBluetooth,
               UIApplication.shared.applicationState == .active {
                Task { await start() }
            }
            return
        }
        guard !phase.isReplying, phase != .interrupted else { return }
        banner = nil
        restartAudio()
        if pausedByDisconnect { resume() }
    }

    private func headphonesDisconnected() {
        guard isRunning, !phase.isReplying, phase != .interrupted else { return }
        // Never blast a private conversation through the speaker when an AirPod drops out.
        if phase != .paused {
            pause()
            pausedByDisconnect = true
        }
        restartAudio()
        banner = Strings.speakerWarning
    }

    private func restartAudio(attempt: Int = 0) {
        do {
            try audio.restart()
        } catch {
            guard attempt < 2 else {
                phaseBeforeInterruption = phase
                phase = .interrupted
                return
            }
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: 500_000_000)
                guard let self, self.isRunning else { return }
                self.restartAudio(attempt: attempt + 1)
            }
        }
    }

    private func recoverAudio() {
        guard phase == .interrupted else { return }
        do {
            try audio.restart()
            phase = phaseBeforeInterruption
            audio.setCaptureEnabled(phase != .paused)
            connection.updateNowPlaying(isPaused: phase == .paused)
        } catch {
            NSLog("Audio recovery failed: \(error.localizedDescription)")
        }
    }

    // MARK: - Engine

    private func makeEngine(_ kind: EngineKind) -> LiveInterpreterProtocol {
        switch kind {
        case .realtime:
            return OpenAIRealtimeEngine(configuration: .init(
                apiKey: KeychainStore().read() ?? "",
                model: settings.effectiveRealtimeModel,
                context: settings.context,
                micMode: settings.micMode
            ))
        case .offline:
            return OfflineInterpreterEngine(context: settings.context, language: settings.language)
        }
    }

    private func attach(_ newEngine: LiveInterpreterProtocol, kind: EngineKind) {
        engine = newEngine
        engineReady = false
        activeEngine = kind
        newEngine.onEvent = { [weak self, weak newEngine] event in
            // Ignore late callbacks of an engine that was already replaced.
            guard let self, let newEngine, self.engine === newEngine else { return }
            self.handle(event)
        }
        audio.setCaptureHandler(newEngine.captureHandler)
    }

    private func handle(_ event: InterpreterEvent) {
        switch event {
        case .state(let state):
            apply(state)
        case .entryStarted(let id, let direction):
            assembler.reserve(id: id, direction: direction)
        case .source(let id, let direction, let text, let append):
            assembler.updateSource(id: id, direction: direction, text: text, append: append)
        case .translation(let id, let direction, let text, let append):
            assembler.updateTranslation(id: id, direction: direction, text: text, append: append)
        case .entryCompleted:
            saveSession()
        case .audio(let buffer):
            if phase.isReplying {
                heldAudio.append(buffer)
            } else if phase != .paused && phase != .interrupted {
                audio.playback.enqueue(buffer)
            }
        case .replyAudio(let buffer):
            if phase == .replyProcessing { audio.playback.enqueue(buffer) }
        case .replyFinished:
            saveSession()
            finishReplyPlayback()
        case .latency(let milliseconds):
            latencyMilliseconds = milliseconds
        case .failure(let error, let isFatal):
            handleFailure(error, isFatal: isFatal)
        }
    }

    private func apply(_ state: InterpreterState) {
        switch state {
        case .connecting:
            break
        case .ready:
            engineReady = true
            if phase == .starting || phase == .reconnecting {
                phase = .listening
                if banner != Strings.switchedToOffline { banner = nil }
                haptic(.light)
            }
        case .reconnecting:
            engineReady = false
            if phase == .listening || phase == .starting { phase = .reconnecting }
        }
    }

    private func handleFailure(_ error: InterpreterError, isFatal: Bool) {
        if isFatal {
            stop()
            alert = .message(Strings.message(for: error))
        } else if error == .network, activeEngine == .realtime, settings.autoFallbackToOffline, !phase.isReplying {
            Task { await switchToOffline() }
        } else {
            banner = Strings.message(for: error)
        }
    }

    /// Continues the running session with the on-device engine.
    private func switchToOffline() async {
        guard #available(iOS 18.0, *) else {
            banner = Strings.message(for: .network)
            return
        }
        guard await OfflineInterpreterEngine.requestSpeechPermission(),
              isRunning, !phase.isReplying, activeEngine == .realtime
        else { return }
        engine?.stop()
        let offline = OfflineInterpreterEngine(context: settings.context, language: settings.language)
        attach(offline, kind: .offline)
        if phase != .paused { phase = .starting }
        banner = Strings.switchedToOffline
        do {
            try offline.start()
        } catch {
            stop()
            present(error)
        }
    }

    // MARK: - Helpers

    private func saveSession() {
        guard var current = session else { return }
        current.entries = assembler.nonEmptyEntries
        session = current
        history.upsert(current)
    }

    private func present(_ error: Error) {
        if let error = error as? InterpreterError {
            alert = .message(Strings.message(for: error))
        } else {
            alert = .message("\(Strings.errorAudio): \(error.localizedDescription)")
        }
    }

    private func haptic(_ style: UIImpactFeedbackGenerator.FeedbackStyle) {
        UIImpactFeedbackGenerator(style: style).impactOccurred()
    }
}
