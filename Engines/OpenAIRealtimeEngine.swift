import AVFoundation

/// Engine A: simultaneous interpreting over the OpenAI Realtime API (WebSocket).
@MainActor
final class OpenAIRealtimeEngine: LiveInterpreterProtocol {
    struct Configuration {
        var apiKey: String
        var model: String
        var context: ContextHint
        var micMode: MicMode
    }

    private enum ResponseKind {
        case turn(String)
        case reply(String)

        var entryID: String {
            switch self {
            case .turn(let id), .reply(let id): return id
            }
        }

        var direction: TranslationDirection {
            switch self {
            case .turn: return .germanToUkrainian
            case .reply: return .ukrainianToGerman
            }
        }
    }

    var onEvent: ((InterpreterEvent) -> Void)?

    var captureHandler: (AVAudioPCMBuffer) -> Void {
        let sink = uplink
        return { sink.append($0) }
    }

    private let configuration: Configuration
    private let urlSession = URLSession(configuration: .ephemeral)
    private let uplink = AudioUplink()

    private var socket: URLSessionWebSocketTask?
    private var receiveTask: Task<Void, Never>?
    private var pingTask: Task<Void, Never>?
    private var reconnectTask: Task<Void, Never>?
    private var watchdogTask: Task<Void, Never>?
    private var generation = 0
    private var isRunning = false
    private var isConfigured = false
    private var lastPong = Date()

    private var policy = ReconnectPolicy()
    private var turns = TurnQueue()
    private var responses: [String: ResponseKind] = [:]
    private var speechStoppedAt: [String: Date] = [:]
    private var isSpeechActive = false
    private var recentTranslations: [String] = []
    private var pendingReplyID: String?
    private var replyWatchdog: Task<Void, Never>?

    init(configuration: Configuration) {
        self.configuration = configuration
    }

    // MARK: - LiveInterpreterProtocol

    func start() throws {
        guard !configuration.apiKey.isEmpty else { throw InterpreterError.missingAPIKey }
        isRunning = true
        onEvent?(.state(.connecting))
        connect()
    }

    func stop() {
        isRunning = false
        reconnectTask?.cancel()
        replyWatchdog?.cancel()
        closeSocket()
        urlSession.invalidateAndCancel()
    }

    func finishCurrentPhrase() {
        guard isSpeechActive, isConfigured else { return }
        isSpeechActive = false
        uplink.flush()
        send(RealtimeClientMessage.commit)
    }

    func translateReply(_ recording: [AVAudioPCMBuffer]) {
        let resampler = Resampler(sampleRate: PCM.wireSampleRate)
        var pcm = Data()
        for buffer in recording {
            if let converted = resampler?.convert(buffer) {
                pcm.append(PCM.pcm16Data(from: converted))
            }
        }
        // Less than 0.3 s cannot contain a sentence.
        guard pcm.count > Int(PCM.wireSampleRate * 0.3) * 2 else {
            onEvent?(.failure(.emptyReply, isFatal: false))
            onEvent?(.replyFinished)
            return
        }
        guard isConfigured else {
            onEvent?(.failure(.network, isFatal: false))
            onEvent?(.replyFinished)
            return
        }
        let replyID = "reply-\(UUID().uuidString.prefix(12))"
        pendingReplyID = replyID
        onEvent?(.entryStarted(id: replyID, direction: .ukrainianToGerman))
        send(RealtimeClientMessage.translateReply(pcm16: pcm, replyID: replyID))
        transcribeReply(pcm, replyID: replyID)

        replyWatchdog?.cancel()
        replyWatchdog = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 25_000_000_000)
            guard !Task.isCancelled else { return }
            self?.finishReply(replyID, error: .network)
        }
    }

    // MARK: - Connection

    private func connect() {
        guard isRunning else { return }
        var components = URLComponents(string: "wss://api.openai.com/v1/realtime")
        components?.queryItems = [URLQueryItem(name: "model", value: configuration.model)]
        guard let url = components?.url else {
            onEvent?(.failure(.modelUnavailable, isFatal: true))
            return
        }
        var request = URLRequest(url: url)
        request.setValue("Bearer \(configuration.apiKey)", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 15

        generation += 1
        let currentGeneration = generation
        let socket = urlSession.webSocketTask(with: request)
        socket.maximumMessageSize = 16 * 1024 * 1024
        self.socket = socket
        socket.resume()

        send(RealtimeClientMessage.sessionUpdate(
            model: configuration.model, context: configuration.context, micMode: configuration.micMode
        ))

        receiveTask = Task { [weak self] in
            do {
                while !Task.isCancelled {
                    let message = try await socket.receive()
                    guard let self, currentGeneration == self.generation else { return }
                    self.handle(message)
                }
            } catch {
                guard let self, currentGeneration == self.generation else { return }
                self.connectionLost(socket)
            }
        }
        startPinging(socket, generation: currentGeneration)
    }

    private func startPinging(_ socket: URLSessionWebSocketTask, generation currentGeneration: Int) {
        lastPong = Date()
        pingTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 8_000_000_000)
                guard !Task.isCancelled, let self, currentGeneration == self.generation else { return }
                // A dead cellular link can leave `receive()` hanging for minutes.
                if Date().timeIntervalSince(self.lastPong) > 25 {
                    self.connectionLost(socket)
                    return
                }
                socket.sendPing { [weak self] error in
                    guard error == nil else { return }
                    Task { @MainActor in self?.lastPong = Date() }
                }
            }
        }
    }

    private func closeSocket() {
        generation += 1
        isConfigured = false
        uplink.disconnect()
        receiveTask?.cancel()
        pingTask?.cancel()
        watchdogTask?.cancel()
        socket?.cancel(with: .goingAway, reason: nil)
        socket = nil
        turns.reset()
        responses.removeAll()
        speechStoppedAt.removeAll()
        isSpeechActive = false
    }

    private func connectionLost(_ lost: URLSessionWebSocketTask) {
        guard isRunning else { return }
        let status = (lost.response as? HTTPURLResponse)?.statusCode
        closeSocket()
        if let replyID = pendingReplyID {
            finishReply(replyID, error: .network)
        }
        switch status {
        case 401, 403:
            fail(.invalidAPIKey)
        case 404:
            fail(.modelUnavailable)
        default:
            let delay = policy.nextDelay()
            onEvent?(.state(.reconnecting(attempt: policy.attempt)))
            if policy.attempt >= 3 {
                onEvent?(.failure(.network, isFatal: false))
            }
            reconnectTask?.cancel()
            reconnectTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                guard !Task.isCancelled else { return }
                self?.connect()
            }
        }
    }

    private func fail(_ error: InterpreterError) {
        isRunning = false
        closeSocket()
        onEvent?(.failure(error, isFatal: true))
    }

    private func send(_ object: [String: Any]) {
        guard let socket, let text = RealtimeClientMessage.json(object) else { return }
        // A failed send surfaces as a receive error, which triggers the reconnect.
        socket.send(.string(text)) { _ in }
    }

    // MARK: - Server events

    private func handle(_ message: URLSessionWebSocketTask.Message) {
        let data: Data
        switch message {
        case .string(let text): data = Data(text.utf8)
        case .data(let payload): data = payload
        @unknown default: return
        }
        guard let event = RealtimeServerEvent.decode(data) else { return }

        switch event.type {
        case "session.updated":
            isConfigured = true
            policy.reset()
            if let socket { uplink.connect(socket) }
            onEvent?(.state(.ready))
        case "input_audio_buffer.speech_started":
            isSpeechActive = true
        case "input_audio_buffer.speech_stopped":
            isSpeechActive = false
            if let id = event.itemId { speechStoppedAt[id] = Date() }
        case "input_audio_buffer.committed":
            guard let id = event.itemId else { return }
            isSpeechActive = false
            onEvent?(.entryStarted(id: id, direction: .germanToUkrainian))
            turns.enqueue(id)
            translateNextTurn()
        case "conversation.item.input_audio_transcription.delta":
            if let id = event.itemId, let delta = event.delta {
                onEvent?(.source(id: id, direction: .germanToUkrainian, text: delta, append: true))
            }
        case "conversation.item.input_audio_transcription.completed":
            if let id = event.itemId, let transcript = event.transcript {
                onEvent?(.source(id: id, direction: .germanToUkrainian, text: transcript, append: false))
            }
        case "response.created":
            guard let responseID = event.response?.id, let metadata = event.response?.metadata else { return }
            if let turn = metadata["turn"] {
                responses[responseID] = .turn(turn)
            } else if let reply = metadata["reply"] {
                responses[responseID] = .reply(reply)
            }
        case "response.output_audio.delta":
            handleAudio(event)
        case "response.output_audio_transcript.delta":
            if let kind = kind(of: event), let delta = event.delta {
                onEvent?(.translation(id: kind.entryID, direction: kind.direction, text: delta, append: true))
            }
        case "response.output_audio_transcript.done":
            if let kind = kind(of: event), let transcript = event.transcript {
                onEvent?(.translation(id: kind.entryID, direction: kind.direction, text: transcript, append: false))
                if case .turn = kind {
                    recentTranslations = Array((recentTranslations + [transcript]).suffix(3))
                }
            }
        case "response.done":
            handleResponseDone(event)
        case "error":
            handleError(event.error)
        default:
            break
        }
    }

    private func kind(of event: RealtimeServerEvent) -> ResponseKind? {
        event.responseId.flatMap { responses[$0] }
    }

    private func handleAudio(_ event: RealtimeServerEvent) {
        guard let kind = kind(of: event),
              let delta = event.delta,
              let data = Data(base64Encoded: delta),
              let buffer = PCM.buffer(fromPCM16: data)
        else { return }
        switch kind {
        case .turn(let id):
            if let stopped = speechStoppedAt.removeValue(forKey: id) {
                // Speech really ended one VAD silence window before the server said so.
                let milliseconds = Int(Date().timeIntervalSince(stopped) * 1000)
                    + RealtimeClientMessage.silenceDurationMs
                onEvent?(.latency(milliseconds: milliseconds))
            }
            onEvent?(.audio(buffer))
        case .reply:
            onEvent?(.replyAudio(buffer))
        }
    }

    private func handleResponseDone(_ event: RealtimeServerEvent) {
        guard let responseID = event.response?.id, let kind = responses.removeValue(forKey: responseID) else { return }
        if event.response?.status == "failed" {
            let error = event.response?.statusDetails?.error
            if error?.code == "insufficient_quota" {
                fail(.quotaExceeded)
                return
            }
            onEvent?(.failure(.server(error?.message ?? error?.code ?? "failed"), isFatal: false))
        }
        onEvent?(.entryCompleted(id: kind.entryID))
        switch kind {
        case .turn(let id):
            turns.complete(id)
            translateNextTurn()
        case .reply(let id):
            finishReply(id, error: nil)
        }
    }

    private func handleError(_ error: RealtimeServerEvent.APIError?) {
        switch error?.code {
        case "invalid_api_key": fail(.invalidAPIKey); return
        case "insufficient_quota": fail(.quotaExceeded); return
        case "model_not_found": fail(.modelUnavailable); return
        default: break
        }
        let eventID = error?.eventId ?? ""
        let message = error?.message ?? error?.code ?? "unknown"

        if eventID == RealtimeClientMessage.sessionEventID {
            fail(.server(message))
        } else if eventID.hasPrefix("turn-") {
            let id = String(eventID.dropFirst("turn-".count))
            send(RealtimeClientMessage.translateLatest(itemID: id))
        } else if eventID.hasPrefix("latest-") {
            turns.complete(String(eventID.dropFirst("latest-".count)))
            translateNextTurn()
        } else if eventID.hasPrefix("reply-") {
            finishReply(eventID, error: .server(message))
        } else {
            NSLog("Realtime API error: \(message)")
        }
    }

    private func translateNextTurn() {
        guard isConfigured, let id = turns.startNext() else { return }
        send(RealtimeClientMessage.translateTurn(
            itemID: id, context: configuration.context, previous: recentTranslations
        ))
        // Never let one lost response block all following phrases.
        watchdogTask?.cancel()
        watchdogTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 30_000_000_000)
            guard !Task.isCancelled, let self, self.turns.active == id else { return }
            self.turns.complete(id)
            self.translateNextTurn()
        }
    }

    // MARK: - Reply

    private func finishReply(_ replyID: String, error: InterpreterError?) {
        guard pendingReplyID == replyID else { return }
        pendingReplyID = nil
        replyWatchdog?.cancel()
        if let error { onEvent?(.failure(error, isFatal: false)) }
        onEvent?(.replyFinished)
    }

    /// The Ukrainian wording is only needed for the transcript, so failures are ignored.
    private func transcribeReply(_ pcm: Data, replyID: String) {
        let apiKey = configuration.apiKey
        Task { [weak self] in
            guard let text = await OpenAIREST.transcribe(pcm16: pcm, apiKey: apiKey) else { return }
            self?.onEvent?(.source(id: replyID, direction: .ukrainianToGerman, text: text, append: false))
        }
    }
}
