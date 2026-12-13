import Foundation

/// The two plain HTTPS calls the app makes besides the WebSocket.
enum OpenAIREST {
    /// Verifies the key and the model without spending audio minutes. Returns nil on success.
    static func testConnection(apiKey: String, model: String) async -> InterpreterError? {
        guard !apiKey.isEmpty else { return .missingAPIKey }
        guard let base = URL(string: "https://api.openai.com/v1/models") else { return .network }
        var request = URLRequest(url: base.appendingPathComponent(model))
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 15
        do {
            let (_, response) = try await URLSession.shared.data(for: request)
            guard let status = (response as? HTTPURLResponse)?.statusCode else { return .network }
            switch status {
            case 200: return nil
            case 401, 403: return .invalidAPIKey
            case 404: return .modelUnavailable
            case 429: return .quotaExceeded
            default: return .server("HTTP \(status)")
            }
        } catch {
            return .network
        }
    }

    static func transcribe(pcm16: Data, apiKey: String) async -> String? {
        guard let url = URL(string: "https://api.openai.com/v1/audio/transcriptions") else { return nil }
        let boundary = "Boundary-\(UUID().uuidString)"
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")

        var body = Data()
        func append(_ text: String) { body.append(Data(text.utf8)) }
        append("--\(boundary)\r\nContent-Disposition: form-data; name=\"model\"\r\n\r\ngpt-transcribe\r\n")
        append("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"reply.wav\"\r\n")
        append("Content-Type: audio/wav\r\n\r\n")
        body.append(wav(pcm16: pcm16))
        append("\r\n--\(boundary)--\r\n")
        request.httpBody = body

        struct Transcription: Decodable { let text: String }
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let result = try? JSONDecoder().decode(Transcription.self, from: data)
        else { return nil }
        return result.text
    }

    /// Wraps mono PCM16 in a WAV header.
    static func wav(pcm16: Data, sampleRate: Int = Int(PCM.wireSampleRate)) -> Data {
        var data = Data()
        func text(_ value: String) { data.append(Data(value.utf8)) }
        func uint32(_ value: Int) {
            withUnsafeBytes(of: UInt32(value).littleEndian) { data.append(contentsOf: $0) }
        }
        func uint16(_ value: Int) {
            withUnsafeBytes(of: UInt16(value).littleEndian) { data.append(contentsOf: $0) }
        }
        text("RIFF"); uint32(36 + pcm16.count); text("WAVE")
        text("fmt "); uint32(16); uint16(1); uint16(1)
        uint32(sampleRate); uint32(sampleRate * 2); uint16(2); uint16(16)
        text("data"); uint32(pcm16.count)
        data.append(pcm16)
        return data
    }
}
