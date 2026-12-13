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
    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "de-DE"))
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

    init(context: ContextHint) {
        self.context = context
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
        replyTask = Task { [weak self] in
            await self?.performReply(recording)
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
        newRequest.contextualStrings = context.germanKeywords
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
                onEvent?(.entryStarted(id: phraseID, direction: .germanToUkrainian))
            }
            phrase = text
            onEvent?(.source(id: phraseID, direction: .germanToUkrainian, text: text, append: false))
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
            let translated = try await TranslationBroker.shared.translate(text, direction: .germanToUkrainian)
            guard isRunning else { return }
            onEvent?(.translation(id: id, direction: .germanToUkrainian, text: translated, append: false))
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
        guard let ukrainian = await recognizeUkrainian(recording), !ukrainian.isEmpty else {
            onEvent?(.failure(.emptyReply, isFatal: false))
            return
        }
        let id = UUID().uuidString
        onEvent?(.source(id: id, direction: .ukrainianToGerman, text: ukrainian, append: false))
        guard #available(iOS 18.0, *) else {
            onEvent?(.failure(.translationUnavailableOnThisOS, isFatal: false))
            return
        }
        do {
            let german = try await TranslationBroker.shared.translate(ukrainian, direction: .ukrainianToGerman)
            onEvent?(.translation(id: id, direction: .ukrainianToGerman, text: german, append: false))
            try await renderer.render(german, language: "de-DE") { [weak self] buffer in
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

    /// Ukrainian recognition may need the network if iOS has no on-device model for it.
    private func recognizeUkrainian(_ recording: [AVAudioPCMBuffer]) async -> String? {
        guard !recording.isEmpty,
              let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "uk-UA")),
              recognizer.isAvailable
        else { return nil }
        let replyRequest = SFSpeechAudioBufferRecognitionRequest()
        replyRequest.shouldReportPartialResults = false
        replyRequest.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition
        replyRequest.addsPunctuation = true
        recording.forEach { replyRequest.append($0) }
        replyRequest.endAudio()

        let pending = Locked<CheckedContinuation<String?, Never>?>(nil)
        let finish: (String?) -> Void = { text in
            let continuation = pending.withLock { stored -> CheckedContinuation<String?, Never>? in
                defer { stored = nil }
                return stored
            }
            continuation?.resume(returning: text)
        }
        let timeout = Task {
            try? await Task.sleep(nanoseconds: 15_000_000_000)
            if !Task.isCancelled { finish(nil) }
        }
        defer { timeout.cancel() }

        var task: SFSpeechRecognitionTask?
        let text = await withCheckedContinuation { (continuation: CheckedContinuation<String?, Never>) in
            pending.withLock { $0 = continuation }
            task = recognizer.recognitionTask(with: replyRequest) { result, error in
                if let result, result.isFinal {
                    finish(result.bestTranscription.formattedString)
                } else if error != nil {
                    finish(nil)
                }
            }
        }
        task?.cancel()
        return text
    }
}
