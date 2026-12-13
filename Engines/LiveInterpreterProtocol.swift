import AVFoundation

enum InterpreterError: Error, Equatable {
    case missingAPIKey
    case invalidAPIKey
    case modelUnavailable
    case quotaExceeded
    case network
    case server(String)
    case recognizerUnavailable
    case translationUnavailableOnThisOS
    case translationFailed
    case missingVoice
    case emptyReply
    case replyTooShort
    case replySilent
    /// Speech was recorded, but Ukrainian recognition returned nothing. Carries the reason.
    case replyNotRecognized(String)
}

enum InterpreterState: Equatable {
    case connecting
    case ready
    case reconnecting(attempt: Int)
}

enum InterpreterEvent {
    case state(InterpreterState)
    /// A new utterance was detected; reserves its place in the transcript.
    case entryStarted(id: String, direction: TranslationDirection)
    case source(id: String, direction: TranslationDirection, text: String, append: Bool)
    case translation(id: String, direction: TranslationDirection, text: String, append: Bool)
    case entryCompleted(id: String)
    /// Ukrainian speech, for the AirPods.
    case audio(AVAudioPCMBuffer)
    /// German speech of the user's reply, for the iPhone speaker.
    case replyAudio(AVAudioPCMBuffer)
    case replyFinished
    case latency(milliseconds: Int)
    case failure(InterpreterError, isFatal: Bool)
}

/// A translation engine. It receives microphone audio and reports text and speech as events.
@MainActor
protocol LiveInterpreterProtocol: AnyObject {
    var onEvent: ((InterpreterEvent) -> Void)? { get set }
    /// Sink for German microphone audio. Invoked on the audio thread with mono Float32 buffers.
    var captureHandler: (AVAudioPCMBuffer) -> Void { get }

    func start() throws
    func stop()
    /// Closes the utterance in progress, e.g. before pausing or replying.
    func finishCurrentPhrase()
    /// Translates a recorded Ukrainian reply into German speech. Ends with `.replyFinished`.
    func translateReply(_ recording: [AVAudioPCMBuffer])
}
