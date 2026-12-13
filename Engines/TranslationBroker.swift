import Combine
import Foundation
import SwiftUI
import Translation

/// Apple's `TranslationSession` only exists inside a SwiftUI `.translationTask`.
/// This broker passes jobs from the offline engine to that view-hosted session.
@MainActor
final class TranslationBroker: ObservableObject {
    static let shared = TranslationBroker()

    struct Job: Sendable {
        let id: UUID
        /// Nil means: only download the language packs.
        let text: String?
    }

    private var continuations: [TranslationDirection: AsyncStream<Job>.Continuation] = [:]
    private var waiting: [TranslationDirection: [Job]] = [:]
    private var completions: [UUID: CheckedContinuation<String, Error>] = [:]

    func translate(_ text: String, direction: TranslationDirection) async throws -> String {
        try await submit(text, direction: direction, timeout: 20)
    }

    /// Asks iOS to download the language packs while there is still a connection.
    func prepare(_ direction: TranslationDirection) async throws {
        _ = try await submit(nil, direction: direction, timeout: 180)
    }

    /// The job stream consumed by the hosting view.
    func jobs(for direction: TranslationDirection) -> AsyncStream<Job> {
        let (stream, continuation) = AsyncStream.makeStream(of: Job.self)
        continuations[direction]?.finish()
        continuations[direction] = continuation
        waiting.removeValue(forKey: direction)?.forEach { continuation.yield($0) }
        return stream
    }

    func finish(_ id: UUID, with result: Result<String, Error>) {
        completions.removeValue(forKey: id)?.resume(with: result)
    }

    private func submit(_ text: String?, direction: TranslationDirection, timeout: UInt64) async throws -> String {
        let job = Job(id: UUID(), text: text)
        return try await withCheckedThrowingContinuation { continuation in
            completions[job.id] = continuation
            if let stream = continuations[direction] {
                stream.yield(job)
            } else {
                waiting[direction, default: []].append(job)
            }
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: timeout * 1_000_000_000)
                self?.finish(job.id, with: .failure(InterpreterError.translationFailed))
            }
        }
    }
}

@available(iOS 18.0, *)
private struct TranslationWorker: ViewModifier {
    let direction: TranslationDirection
    @State private var configuration: TranslationSession.Configuration?

    func body(content: Content) -> some View {
        content
            .translationTask(configuration) { session in
                for await job in await TranslationBroker.shared.jobs(for: direction) {
                    do {
                        if let text = job.text {
                            let response = try await session.translate(text)
                            await TranslationBroker.shared.finish(job.id, with: .success(response.targetText))
                        } else {
                            try await session.prepareTranslation()
                            await TranslationBroker.shared.finish(job.id, with: .success(""))
                        }
                    } catch {
                        await TranslationBroker.shared.finish(job.id, with: .failure(error))
                    }
                }
            }
            .onAppear {
                guard configuration == nil else { return }
                let foreign = Locale.Language(identifier: direction.language.code)
                let ukrainian = Locale.Language(identifier: "uk")
                configuration = direction.isReply
                    ? TranslationSession.Configuration(source: ukrainian, target: foreign)
                    : TranslationSession.Configuration(source: foreign, target: ukrainian)
            }
    }
}

extension View {
    /// Hosts the on-device translation sessions. Attach once, to the root view.
    @ViewBuilder
    func translationHost() -> some View {
        if #available(iOS 18.0, *) {
            // Each session needs its own view, so the others sit on empty backgrounds.
            self
                .modifier(TranslationWorker(direction: .germanToUkrainian))
                .background(Color.clear.modifier(TranslationWorker(direction: .ukrainianToGerman)))
                .background(Color.clear.modifier(TranslationWorker(direction: .englishToUkrainian)))
                .background(Color.clear.modifier(TranslationWorker(direction: .ukrainianToEnglish)))
        } else {
            self
        }
    }
}
