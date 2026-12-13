import Combine
import Foundation

/// What this build offers. The free App Store version translates with Apple's frameworks only:
/// the OpenAI engine needs the user's own API key and, for App Review, an explicit consent screen.
/// Before turning it on again, restore the audio entry in PrivacyInfo.xcprivacy and update PRIVACY.md.
enum AppFeatures {
    static let cloudTranslation = false
}

enum EngineKind: String, CaseIterable, Identifiable, Codable {
    case realtime
    case offline

    var id: String { rawValue }

    var badge: String {
        switch self {
        case .realtime: return "AI Realtime"
        case .offline: return "Офлайн"
        }
    }
}

enum MicMode: String, CaseIterable, Identifiable, Codable {
    /// Microphone of the iPhone, translation in the AirPods (A2DP). Default.
    case table
    /// Microphone and output on the AirPods, with voice processing (echo cancellation).
    case pocket

    var id: String { rawValue }
}

enum ContextHint: String, CaseIterable, Identifiable, Codable {
    case general
    case medical
    case official

    var id: String { rawValue }

    var promptAddition: String {
        switch self {
        case .general:
            return "Context: everyday conversation."
        case .medical:
            return """
            Context: a medical appointment (doctor, hospital, pharmacy). Translate symptoms, diagnoses, \
            drug names, dosages and numbers with maximum precision. Never soften or omit anything.
            """
        case .official:
            return """
            Context: a German public authority (Jobcenter, Behörde, documents). Use correct Ukrainian \
            equivalents for official terms, keep the German term in the text for names of forms and benefits, \
            and translate dates, deadlines, amounts and reference numbers exactly.
            """
        }
    }

    /// Words that help the recognizers with domain vocabulary.
    func keywords(for language: SourceLanguage) -> [String] {
        language == .german ? germanKeywords : englishKeywords
    }

    private var englishKeywords: [String] {
        switch self {
        case .general:
            return []
        case .medical:
            return ["referral", "prescription", "health insurance", "sick note", "blood pressure"]
        case .official:
            return ["residence permit", "registration", "appeal", "deadline", "benefit"]
        }
    }

    var germanKeywords: [String] {
        switch self {
        case .general:
            return []
        case .medical:
            return ["Überweisung", "Krankenkasse", "Rezept", "Befund", "Krankschreibung", "Blutdruck"]
        case .official:
            return ["Jobcenter", "Bürgergeld", "Aufenthaltstitel", "Bescheid", "Widerspruch", "Anmeldung"]
        }
    }
}

@MainActor
final class AppSettings: ObservableObject {
    static let defaultRealtimeModel = "gpt-realtime-2.1"
    static let speedRange: ClosedRange<Double> = 0.85...1.3

    private enum Key {
        static let engine = "engine"
        static let micMode = "micMode"
        static let context = "contextHint"
        static let speed = "playbackSpeed"
        static let model = "realtimeModel"
        static let autoFallback = "autoFallback"
        static let autoStart = "autoStartOnAirPods"
        static let onboarding = "didOnboard"
        static let language = "sourceLanguage"
    }

    private let defaults: UserDefaults

    @Published var engine: EngineKind { didSet { defaults.set(engine.rawValue, forKey: Key.engine) } }
    @Published var language: SourceLanguage { didSet { defaults.set(language.rawValue, forKey: Key.language) } }
    @Published var micMode: MicMode { didSet { defaults.set(micMode.rawValue, forKey: Key.micMode) } }
    @Published var context: ContextHint { didSet { defaults.set(context.rawValue, forKey: Key.context) } }
    @Published var playbackSpeed: Double { didSet { defaults.set(playbackSpeed, forKey: Key.speed) } }
    /// Editable because OpenAI retires realtime models regularly.
    @Published var realtimeModel: String { didSet { defaults.set(realtimeModel, forKey: Key.model) } }
    @Published var autoFallbackToOffline: Bool { didSet { defaults.set(autoFallbackToOffline, forKey: Key.autoFallback) } }
    @Published var autoStartOnAirPods: Bool { didSet { defaults.set(autoStartOnAirPods, forKey: Key.autoStart) } }
    @Published var didOnboard: Bool { didSet { defaults.set(didOnboard, forKey: Key.onboarding) } }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let storedEngine = defaults.string(forKey: Key.engine).flatMap(EngineKind.init(rawValue:)) ?? .realtime
        engine = AppFeatures.cloudTranslation ? storedEngine : .offline
        language = defaults.string(forKey: Key.language).flatMap(SourceLanguage.init(rawValue:)) ?? .german
        micMode = defaults.string(forKey: Key.micMode).flatMap(MicMode.init(rawValue:)) ?? .table
        context = defaults.string(forKey: Key.context).flatMap(ContextHint.init(rawValue:)) ?? .general
        let storedSpeed = defaults.object(forKey: Key.speed) as? Double ?? 1.0
        playbackSpeed = min(max(storedSpeed, Self.speedRange.lowerBound), Self.speedRange.upperBound)
        realtimeModel = defaults.string(forKey: Key.model) ?? Self.defaultRealtimeModel
        autoFallbackToOffline = defaults.object(forKey: Key.autoFallback) as? Bool ?? true
        autoStartOnAirPods = defaults.bool(forKey: Key.autoStart)
        didOnboard = defaults.bool(forKey: Key.onboarding)
    }

    var effectiveRealtimeModel: String {
        let trimmed = realtimeModel.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? Self.defaultRealtimeModel : trimmed
    }
}
