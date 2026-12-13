import AVFoundation
import Speech

/// Engine B: on-device recognition, Apple Translation (iOS 18) and system voices.
@MainActor
final class OfflineInterpreterEngine: LiveInterpreterProtocol {
    var onEvent: ((InterpreterEvent) -> Void)?

    var captureHandler: (AVAudioPCMBuffer) -> Void {
        let box = request
        return { buffer in box.withLock { $0?.append(buffer) } }
    }

    /// Pause after the last recognized word that ends a phrase.
    private static let phraseSilence: UInt64 = 900_000_000

    private let context: ContextHint
    private let language: SourceLanguage
    private let recognizer: SFSpeechRecognizer?
    private let replyRecognizer = SFSpeechRecognizer(locale: Locale(identifier: "uk-UA"))
    private let renderer = SpeechRenderer()
    private let request = Locked<SFSpeechAudioBufferRecognitionRequest?>(nil)

    private var recognitionTask: SFSpeechRecognitionTask?
    private var silenceTask: Task<Void, Never>?
    private var outputChain: Task<Void, Never>?
    private var replyTask: Task<Void, Never>?
    private var generation = 0
    private var phraseID = UUID().uuidString
    private var phrase = ""
    private var consecutiveFailures = 0
    private var isRunning = false

    init(context: ContextHint, language: SourceLanguage) {
        self.context = context
        self.language = language
        recognizer = SFSpeechRecognizer(locale: Locale(identifier: language.localeIdentifier))
    }

    nonisolated static func requestSpeechPermission() async -> Bool {
        await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status == .authorized)
            }
        }
    }

    // MARK: - LiveInterpreterProtocol

    func start() throws {
        guard let recognizer, recognizer.isAvailable else { throw InterpreterError.recognizerUnavailable }
        isRunning = true
        beginRecognition()
        onEvent?(.state(.ready))
        if #unavailable(iOS 18.0) {
            onEvent?(.failure(.translationUnavailableOnThisOS, isFatal: false))
        }
    }

    func stop() {
        isRunning = false
        generation += 1
        silenceTask?.cancel()
        outputChain?.cancel()
        replyTask?.cancel()
        request.withLock { $0 = nil }
        recognitionTask?.cancel()
        recognitionTask = nil
        renderer.stop()
    }

    func finishCurrentPhrase() {
        if !phrase.isEmpty { commitPhrase() }
    }

    func translateReply(_ recording: [AVAudioPCMBuffer]) {
        // Two recognitions at once can cancel each other, so German waits for the reply.
        suspendRecognition()
        replyTask = Task { [weak self] in
            await self?.performReply(recording)
            self?.beginRecognition()
            self?.onEvent?(.replyFinished)
        }
    }

    // MARK: - Recognition

    private func beginRecognition() {
        guard isRunning, let recognizer else { return }
        generation += 1
        let currentGeneration = generation

        let newRequest = SFSpeechAudioBufferRecognitionRequest()
        newRequest.shouldReportPartialResults = true
        newRequest.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition
        newRequest.addsPunctuation = true
        newRequest.contextualStrings = context.keywords(for: language)
        request.withLock { $0 = newRequest }

        phraseID = UUID().uuidString
        phrase = ""
        recognitionTask = recognizer.recognitionTask(with: newRequest) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString
            let isFinal = result?.isFinal ?? false
            let failed = error != nil
            Task { @MainActor in
                self?.handleRecognition(currentGeneration, text: text, isFinal: isFinal, failed: failed)
            }
        }
    }

    private func suspendRecognition() {
        generation += 1
        silenceTask?.cancel()
        request.withLock { $0 = nil }
        recognitionTask?.cancel()
        recognitionTask = nil
    }

    private func handleRecognition(_ resultGeneration: Int, text: String?, isFinal: Bool, failed: Bool) {
        guard isRunning, resultGeneration == generation else { return }

        if let text, !text.isEmpty, text != phrase {
            consecutiveFailures = 0
            // On-device recognition may restart its text after a pause; keep the earlier sentence.
            if phrase.count > 12, text.count < phrase.count / 2 {
                translateAndSpeak(phrase, id: phraseID)
                phraseID = UUID().uuidString
            }
            if phrase.isEmpty {
                onEvent?(.entryStarted(id: phraseID, direction: .listening(language)))
            }
            phrase = text
            onEvent?(.source(id: phraseID, direction: .listening(language), text: text, append: false))
            restartSilenceTimer()
        }

        if isFinal {
            commitPhrase()
        } else if failed {
            if phrase.isEmpty {
                restartAfterFailure()
            } else {
                commitPhrase()
            }
        }
    }

    private func restartSilenceTimer() {
        silenceTask?.cancel()
        silenceTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: Self.phraseSilence)
            guard !Task.isCancelled else { return }
            self?.commitPhrase()
        }
    }

    private func commitPhrase() {
        silenceTask?.cancel()
        let text = phrase
        let id = phraseID
        request.withLock { $0?.endAudio() }
        recognitionTask?.cancel()
        beginRecognition()
        if !text.isEmpty { translateAndSpeak(text, id: id) }
    }

    /// "No speech detected" errors are normal during silence; repeated fast failures are not.
    private func restartAfterFailure() {
        consecutiveFailures += 1
        if consecutiveFailures > 20 {
            isRunning = false
            onEvent?(.failure(.recognizerUnavailable, isFatal: true))
            return
        }
        generation += 1
        let waitingGeneration = generation
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard let self, waitingGeneration == self.generation else { return }
            self.beginRecognition()
        }
    }

    // MARK: - Translation and speech

    private func translateAndSpeak(_ text: String, id: String) {
        let previous = outputChain
        let committedAt = Date()
        outputChain = Task { [weak self] in
            await previous?.value
            guard !Task.isCancelled, let self else { return }
            await self.process(text, id: id, committedAt: committedAt)
        }
    }

    private func process(_ text: String, id: String, committedAt: Date) async {
        defer { onEvent?(.entryCompleted(id: id)) }
        guard #available(iOS 18.0, *) else { return }
        do {
            let translated = try await TranslationBroker.shared.translate(text, direction: .listening(language))
            guard isRunning else { return }
            onEvent?(.translation(id: id, direction: .listening(language), text: translated, append: false))
            var isFirst = true
            try await renderer.render(translated, language: "uk-UA") { [weak self] buffer in
                guard let self, self.isRunning else { return }
                if isFirst {
                    isFirst = false
                    let milliseconds = Int(Date().timeIntervalSince(committedAt) * 1000)
                        + Int(Self.phraseSilence / 1_000_000)
                    self.onEvent?(.latency(milliseconds: milliseconds))
                }
                self.onEvent?(.audio(buffer))
            }
        } catch {
            guard isRunning else { return }
            onEvent?(.failure((error as? InterpreterError) ?? .translationFailed, isFatal: false))
        }
    }

    // MARK: - Reply

    private func performReply(_ recording: [AVAudioPCMBuffer]) async {
        let ukrainian: String
        switch await recognizeUkrainian(recording) {
        case .success(let text):
            ukrainian = text
        case .failure(let error):
            onEvent?(.failure(error, isFatal: false))
            return
        }
        let id = UUID().uuidString
        onEvent?(.source(id: id, direction: .reply(language), text: ukrainian, append: false))
        guard #available(iOS 18.0, *) else {
            onEvent?(.failure(.translationUnavailableOnThisOS, isFatal: false))
            return
        }
        do {
            let reply = try await TranslationBroker.shared.translate(ukrainian, direction: .reply(language))
            onEvent?(.translation(id: id, direction: .reply(language), text: reply, append: false))
            try await renderer.render(reply, language: language.localeIdentifier) { [weak self] buffer in
                self?.onEvent?(.replyAudio(buffer))
            }
            // Let the last buffers hop to the main queue before reporting the end.
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                DispatchQueue.main.async { continuation.resume() }
            }
        } catch {
            onEvent?(.failure((error as? InterpreterError) ?? .translationFailed, isFatal: false))
        }
    }

    /// Tries the on-device model first, then Apple's servers: iOS can report on-device
    /// support for a language whose model is not actually installed.
    private func recognizeUkrainian(_ recording: [AVAudioPCMBuffer]) async -> Result<String, InterpreterError> {
        if let problem = PCM.recordingProblem(recording) { return .failure(problem) }
        guard let replyRecognizer, replyRecognizer.isAvailable else {
            return .failure(.replyNotRecognized("служба зараз недоступна"))
        }
        let attempts = replyRecognizer.supportsOnDeviceRecognition ? [true, false] : [false]
        var reason = "порожній результат"
        for onDevice in attempts {
            guard !Task.isCancelled else { break }
            let outcome = await transcribe(recording, with: replyRecognizer, onDevice: onDevice)
            if !outcome.text.isEmpty { return .success(outcome.text) }
            if let failure = outcome.failure { reason = failure }
        }
        return .failure(.replyNotRecognized(reason))
    }

    private func transcribe(
        _ recording: [AVAudioPCMBuffer], with recognizer: SFSpeechRecognizer, onDevice: Bool
    ) async -> (text: String, failure: String?) {
        let replyRequest = SFSpeechAudioBufferRecognitionRequest()
        // Partial results are kept in case the final one comes back empty or as an error.
        replyRequest.shouldReportPartialResults = true
        replyRequest.requiresOnDeviceRecognition = onDevice
        replyRequest.addsPunctuation = true
        recording.forEach { replyRequest.append($0) }
        replyRequest.endAudio()

        let heard = Locked("")
        let pending = Locked<CheckedContinuation<String?, Never>?>(nil)
        let finish: (String?) -> Void = { failure in
            let continuation = pending.withLock { stored -> CheckedContinuation<String?, Never>? in
                defer { stored = nil }
                return stored
            }
            continuation?.resume(returning: failure)
        }
        let timeout = Task {
            try? await Task.sleep(nanoseconds: 12_000_000_000)
            if !Task.isCancelled { finish("час очікування минув") }
        }
        defer { timeout.cancel() }

        var task: SFSpeechRecognitionTask?
        let failure = await withCheckedContinuation { (continuation: CheckedContinuation<String?, Never>) in
            pending.withLock { $0 = continuation }
            task = recognizer.recognitionTask(with: replyRequest) { result, error in
                if let result {
                    let text = result.bestTranscription.formattedString
                    if !text.isEmpty { heard.withLock { $0 = text } }
                    if result.isFinal { finish(nil) }
                }
                if let error {
                    let details = error as NSError
                    finish("\(details.domain) \(details.code)")
                }
            }
        }
        task?.cancel()
        return (heard.withLock { $0 }, failure)
    }
}
