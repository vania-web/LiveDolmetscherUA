import Combine
import Foundation

/// Sessions saved as a single JSON file in Application Support.
@MainActor
final class HistoryStore: ObservableObject {
    @Published private(set) var sessions: [InterpreterSession] = []

    private let fileURL: URL

    init(fileURL: URL? = nil) {
        self.fileURL = fileURL ?? Self.defaultFileURL()
        load()
    }

    private static func defaultFileURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("history.json")
    }

    func upsert(_ session: InterpreterSession) {
        guard !session.entries.isEmpty else { return }
        if let index = sessions.firstIndex(where: { $0.id == session.id }) {
            sessions[index] = session
        } else {
            sessions.insert(session, at: 0)
        }
        persist()
    }

    func delete(id: UUID) {
        sessions.removeAll { $0.id == id }
        persist()
    }

    func deleteAll() {
        sessions.removeAll()
        persist()
    }

    func search(_ query: String) -> [InterpreterSession] {
        sessions.filter { $0.matches(query) }
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL) else { return }
        do {
            sessions = try JSONDecoder().decode([InterpreterSession].self, from: data)
        } catch {
            // Keep the unreadable file instead of overwriting it with an empty history.
            let backup = fileURL.appendingPathExtension("corrupt-\(Int(Date().timeIntervalSince1970))")
            try? FileManager.default.moveItem(at: fileURL, to: backup)
        }
    }

    private func persist() {
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            let data = try JSONEncoder().encode(sessions)
            // Conversations can be medical or official: encrypt at rest, still writable when locked.
            try data.write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch {
            NSLog("History save failed: \(error.localizedDescription)")
        }
    }
}
