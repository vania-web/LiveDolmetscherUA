import Foundation

/// Subset of the OpenAI Realtime (GA) server events used by the app.
struct RealtimeServerEvent: Decodable {
    struct APIError: Decodable {
        let type: String?
        let code: String?
        let message: String?
        let eventId: String?
    }

    struct StatusDetails: Decodable {
        let error: APIError?
    }

    struct Response: Decodable {
        let id: String?
        let status: String?
        let metadata: [String: String]?
        let statusDetails: StatusDetails?
    }

    let type: String
    let itemId: String?
    let responseId: String?
    let delta: String?
    let transcript: String?
    let error: APIError?
    let response: Response?

    static func decode(_ data: Data) -> RealtimeServerEvent? {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try? decoder.decode(RealtimeServerEvent.self, from: data)
    }
}

/// Builders for the client events.
enum RealtimeClientMessage {
    static let silenceDurationMs = 450
    static let sessionEventID = "session-config"

    static let interpreterPrompt = """
    You are a professional simultaneous interpreter translating spoken German (de-DE) into natural, \
    accurate Ukrainian (uk-UA). Immediately translate everything you hear into Ukrainian audio and text. \
    Never answer questions, never explain, never add conversational filler, and never respond in German. \
    Output ONLY the Ukrainian translation.
    """

    static let replyPrompt = """
    You are a professional interpreter. The audio is the user speaking Ukrainian (it may contain some \
    Russian or German words) to a German speaker. Translate it into natural, polite German (de-DE), using \
    the formal "Sie" unless the speaker clearly addresses a child or a friend. Speak ONLY the German \
    translation: no answers, no explanations, no filler.
    """

    static func instructions(context: ContextHint) -> String {
        interpreterPrompt + "\n" + context.promptAddition
    }

    static func sessionUpdate(model: String, context: ContextHint, micMode: MicMode) -> [String: Any] {
        var transcription: [String: Any] = ["model": "gpt-transcribe", "languages": ["de"]]
        if !context.germanKeywords.isEmpty {
            transcription["keywords"] = context.germanKeywords
        }
        let format: [String: Any] = ["type": "audio/pcm", "rate": Int(PCM.wireSampleRate)]
        var session: [String: Any] = [
            "type": "realtime",
            "instructions": instructions(context: context),
            "output_modalities": ["audio"],
            "audio": [
                "input": [
                    "format": format,
                    "noise_reduction": ["type": micMode == .table ? "far_field" : "near_field"],
                    "transcription": transcription,
                    "turn_detection": [
                        "type": "server_vad",
                        "threshold": 0.5,
                        "prefix_padding_ms": 300,
                        "silence_duration_ms": silenceDurationMs,
                        // The app requests each translation itself, so that new speech
                        // never cancels a translation that is still being spoken.
                        "create_response": false,
                        "interrupt_response": false
                    ] as [String: Any]
                ] as [String: Any],
                "output": ["format": format, "voice": "marin"] as [String: Any]
            ] as [String: Any]
        ]
        if model.hasPrefix("gpt-realtime-2") {
            session["reasoning"] = ["effort": "low"]
        }
        return ["type": "session.update", "event_id": sessionEventID, "session": session]
    }

    static func audioAppend(_ pcm16: Data) -> [String: Any] {
        ["type": "input_audio_buffer.append", "audio": pcm16.base64EncodedString()]
    }

    static var commit: [String: Any] {
        ["type": "input_audio_buffer.commit", "event_id": "commit"]
    }

    /// Translates exactly one committed turn, outside the default conversation.
    static func translateTurn(itemID: String, context: ContextHint, previous: [String]) -> [String: Any] {
        var text = instructions(context: context)
        if !previous.isEmpty {
            text += "\nEarlier translations, for terminology only, do not repeat them: "
                + previous.joined(separator: " / ")
        }
        return [
            "type": "response.create",
            "event_id": "turn-\(itemID)",
            "response": [
                "conversation": "none",
                "output_modalities": ["audio"],
                "metadata": ["turn": itemID],
                "instructions": text,
                "input": [["type": "item_reference", "id": itemID]]
            ] as [String: Any]
        ]
    }

    /// Used if the server rejects the item reference above.
    static func translateLatest(itemID: String) -> [String: Any] {
        [
            "type": "response.create",
            "event_id": "latest-\(itemID)",
            "response": ["metadata": ["turn": itemID]]
        ]
    }

    static func translateReply(pcm16: Data, replyID: String) -> [String: Any] {
        let content: [[String: Any]] = [["type": "input_audio", "audio": pcm16.base64EncodedString()]]
        return [
            "type": "response.create",
            "event_id": replyID,
            "response": [
                "conversation": "none",
                "output_modalities": ["audio"],
                "metadata": ["reply": replyID],
                "instructions": replyPrompt,
                "input": [["type": "message", "role": "user", "content": content] as [String: Any]]
            ] as [String: Any]
        ]
    }

    static func json(_ object: [String: Any]) -> String? {
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object)
        else { return nil }
        return String(data: data, encoding: .utf8)
    }
}
