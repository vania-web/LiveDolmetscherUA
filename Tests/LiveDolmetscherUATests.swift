import AVFoundation
import XCTest
@testable import LiveDolmetscherUA

final class ConnectionLogicTests: XCTestCase {
    func testBackoffGrowsAndIsCapped() {
        var policy = ReconnectPolicy()
        let delays = (0..<10).map { _ in policy.nextDelay(jitter: 1) }
        XCTAssertEqual(Array(delays.prefix(4)), [0.5, 1, 2, 4])
        XCTAssertEqual(delays.last, 30)
        policy.reset()
        XCTAssertEqual(policy.nextDelay(jitter: 1), 0.5)
    }

    func testOnlyOneTurnIsTranslatedAtATime() {
        var queue = TurnQueue()
        queue.enqueue("a")
        queue.enqueue("b")
        queue.enqueue("a")
        XCTAssertEqual(queue.startNext(), "a")
        XCTAssertNil(queue.startNext())
        queue.complete("a")
        XCTAssertEqual(queue.startNext(), "b")
    }
}

final class RealtimeMessageTests: XCTestCase {
    func testDecodesServerEvent() {
        let json = #"{"type":"response.created","response":{"id":"resp_1","metadata":{"turn":"item_1"}}}"#
        let event = RealtimeServerEvent.decode(Data(json.utf8))
        XCTAssertEqual(event?.response?.id, "resp_1")
        XCTAssertEqual(event?.response?.metadata?["turn"], "item_1")
    }

    func testDecodesErrorEventID() {
        let json = #"{"type":"error","error":{"code":"x","message":"y","event_id":"turn-item_1"}}"#
        XCTAssertEqual(RealtimeServerEvent.decode(Data(json.utf8))?.error?.eventId, "turn-item_1")
    }

    func testSessionUpdateUsesFastServerVAD() throws {
        let message = RealtimeClientMessage.sessionUpdate(model: "gpt-realtime-2.1", context: .medical, micMode: .table)
        let text = try XCTUnwrap(RealtimeClientMessage.json(message))
        XCTAssertTrue(text.contains("\"server_vad\""))
        XCTAssertTrue(text.contains("\"silence_duration_ms\":450"))
        XCTAssertTrue(text.contains("uk-UA"))
    }
}

final class AudioFormatTests: XCTestCase {
    func testPCM16RoundTrip() throws {
        let samples: [Int16] = [0, 16_000, -16_000, Int16.max]
        let data = samples.withUnsafeBufferPointer { Data(buffer: $0) }
        let buffer = try XCTUnwrap(PCM.buffer(fromPCM16: data))
        XCTAssertEqual(buffer.frameLength, 4)
        let restored = PCM.pcm16Data(from: buffer)
        let values = restored.withUnsafeBytes { raw in
            (0..<4).map { raw.loadUnaligned(fromByteOffset: $0 * 2, as: Int16.self) }
        }
        for (expected, actual) in zip(samples, values) {
            XCTAssertLessThanOrEqual(abs(Int(expected) - Int(actual)), 1)
        }
    }

    func testReplyRecordingProblems() throws {
        // One second each at the 24 kHz wire rate.
        let silence = try XCTUnwrap(PCM.buffer(fromPCM16: Data(count: 48_000)))
        let samples = [Int16](repeating: 8_000, count: 24_000)
        let speech = try XCTUnwrap(PCM.buffer(fromPCM16: samples.withUnsafeBufferPointer { Data(buffer: $0) }))

        XCTAssertEqual(PCM.recordingProblem([]), .replyTooShort)
        XCTAssertEqual(PCM.recordingProblem([silence]), .replySilent)
        XCTAssertNil(PCM.recordingProblem([silence, speech]))
    }

    func testWAVHeaderSize() {
        let wav = OpenAIREST.wav(pcm16: Data(count: 100))
        XCTAssertEqual(wav.count, 144)
        XCTAssertEqual(String(data: wav.prefix(4), encoding: .utf8), "RIFF")
    }
}

final class TranscriptTests: XCTestCase {
    func testLetterLinesAreJoinedIntoParagraphs() {
        func line(_ text: String, _ y: Double) -> DocumentTextRecognizer.Line {
            DocumentTextRecognizer.Line(text: text, box: CGRect(x: 0.1, y: y, width: 0.8, height: 0.02))
        }
        let lines = [line("Ihr Aufent-", 0.900), line("haltstitel läuft", 0.875), line("Mit Grüßen", 0.800)]

        XCTAssertEqual(
            DocumentTextRecognizer.paragraphs(from: lines), ["Ihr Aufenthaltstitel läuft", "Mit Grüßen"]
        )
    }

    func testDirectionTagsFollowLanguage() {
        XCTAssertEqual(TranslationDirection.listening(.english).sourceTag, "EN")
        XCTAssertEqual(TranslationDirection.listening(.german).sourceTag, "DE")
        XCTAssertEqual(TranslationDirection.reply(.english).targetTag, "EN")
        XCTAssertEqual(TranslationDirection.reply(.german).sourceTag, "UA")
        XCTAssertTrue(TranslationDirection.reply(.english).isReply)
    }

    func testMergesStreamingFragmentsInSpeakingOrder() {
        var assembler = TranscriptAssembler()
        assembler.reserve(id: "1", direction: .germanToUkrainian)
        assembler.reserve(id: "2", direction: .germanToUkrainian)
        assembler.updateTranslation(id: "2", direction: .germanToUkrainian, text: "Два", append: true)
        assembler.updateTranslation(id: "1", direction: .germanToUkrainian, text: "Од", append: true)
        assembler.updateTranslation(id: "1", direction: .germanToUkrainian, text: "ин", append: true)
        assembler.updateSource(id: "1", direction: .germanToUkrainian, text: "Eins", append: false)
        XCTAssertEqual(assembler.entries.map(\.translation), ["Один", "Два"])
        XCTAssertEqual(assembler.entries.first?.source, "Eins")
    }

    @MainActor
    func testHistoryPersistsAndSearches() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let entry = TranscriptEntry(
            id: "1", date: Date(), direction: .germanToUkrainian, source: "Guten Tag", translation: "Добрий день"
        )
        HistoryStore(fileURL: url).upsert(
            InterpreterSession(engine: .offline, context: .general, entries: [entry])
        )
        let reloaded = HistoryStore(fileURL: url)
        XCTAssertEqual(reloaded.search("добрий").count, 1)
        XCTAssertTrue(reloaded.search("Arzt").isEmpty)
    }
}
