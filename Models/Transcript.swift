import Foundation

/// Language of the person the user talks to. The other side is always Ukrainian.
enum SourceLanguage: String, CaseIterable, Identifiable, Codable {
    case german
    case english

    var id: String { rawValue }

    /// Used for speech recognition and for speaking the reply.
    var localeIdentifier: String { self == .german ? "de-DE" : "en-US" }
    var code: String { self == .german ? "de" : "en" }
    var tag: String { self == .german ? "DE" : "EN" }
}

enum TranslationDirection: String, Codable {
    /// The interlocutor's speech, translated to Ukrainian.
    case germanToUkrainian
    case englishToUkrainian
    /// The user's push-to-talk reply, translated for the interlocutor.
    case ukrainianToGerman
    case ukrainianToEnglish

    static func listening(_ language: SourceLanguage) -> TranslationDirection {
        language == .german ? .germanToUkrainian : .englishToUkrainian
    }

    static func reply(_ language: SourceLanguage) -> TranslationDirection {
        language == .german ? .ukrainianToGerman : .ukrainianToEnglish
    }

    var isReply: Bool { self == .ukrainianToGerman || self == .ukrainianToEnglish }

    var language: SourceLanguage {
        self == .germanToUkrainian || self == .ukrainianToGerman ? .german : .english
    }

    var sourceTag: String { isReply ? "UA" : language.tag }
    var targetTag: String { isReply ? language.tag : "UA" }
}

struct TranscriptEntry: Identifiable, Codable, Equatable {
    let id: String
    var date: Date
    var direction: TranslationDirection
    var source: String
    var translation: String

    var isEmpty: Bool {
        source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && translation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

struct InterpreterSession: Identifiable, Codable, Equatable {
    var id = UUID()
    var startedAt = Date()
    var engine: EngineKind
    var context: ContextHint
    var entries: [TranscriptEntry] = []

    var preview: String {
        entries.first(where: { !$0.translation.isEmpty })?.translation ?? entries.first?.source ?? ""
    }

    func matches(_ query: String) -> Bool {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return true }
        return entries.contains {
            $0.source.localizedCaseInsensitiveContains(needle)
                || $0.translation.localizedCaseInsensitiveContains(needle)
        }
    }

    var exportText: String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        let header = "LiveDolmetscher UA — \(formatter.string(from: startedAt))"
        let body = entries.map { entry in
            "\(entry.direction.sourceTag): \(entry.source)\n\(entry.direction.targetTag): \(entry.translation)"
        }
        return ([header] + body).joined(separator: "\n\n")
    }
}

/// Merges streaming source and translation fragments, which arrive independently and in any order.
struct TranscriptAssembler {
    private(set) var entries: [TranscriptEntry] = []

    mutating func updateSource(
        id: String, direction: TranslationDirection, text: String, append: Bool, date: Date = Date()
    ) {
        let index = indexOfEntry(id: id, direction: direction, date: date)
        entries[index].source = append ? entries[index].source + text : text
    }

    mutating func updateTranslation(
        id: String, direction: TranslationDirection, text: String, append: Bool, date: Date = Date()
    ) {
        let index = indexOfEntry(id: id, direction: direction, date: date)
        entries[index].translation = append ? entries[index].translation + text : text
    }

    /// Creates the row as soon as speech is committed, so rows keep the order of speaking.
    mutating func reserve(id: String, direction: TranslationDirection, date: Date = Date()) {
        _ = indexOfEntry(id: id, direction: direction, date: date)
    }

    mutating func reset() {
        entries.removeAll()
    }

    var nonEmptyEntries: [TranscriptEntry] { entries.filter { !$0.isEmpty } }

    private mutating func indexOfEntry(id: String, direction: TranslationDirection, date: Date) -> Int {
        if let index = entries.lastIndex(where: { $0.id == id }) { return index }
        entries.append(TranscriptEntry(id: id, date: date, direction: direction, source: "", translation: ""))
        return entries.count - 1
    }
}
