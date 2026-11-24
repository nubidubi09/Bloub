import Foundation

/// Talks to Claude (Anthropic's Messages API, raw HTTP: there is no official Swift SDK), streaming the answer.
/// Facts from platform.claude.com/docs (read 23 Nov 2026): POST /v1/messages, headers x-api-key and
/// anthropic-version 2026-10-21; text arrives in content_block_delta / text_delta; token counts in message_start and
/// message_delta (cumulative); a declined request ends with stop_reason "refusal". Thinking is left at the model's
/// default (adaptive); its events are skipped. The server-side fallback beta retries a declined request on another
/// model, as Anthropic recommends (not available for Haiku).
nonisolated enum Claude {
    enum Event: Equatable {
        case text(String)
        case usage(input: Int, output: Int)
        case declined(String)
    }

    enum Failure: Error, Equatable {
        case noKey, badKey, billing, busy, network, other(String)

        /// What Bloub says, and what to do next.
        var message: String {
            switch self {
            case .noKey: "Add your Claude key in Settings (Cmd+,), then ask again."
            case .badKey: "Claude didn't accept the key. Check it in Settings (Cmd+,)."
            case .billing: "The Claude account behind the key needs credit. Top it up in Anthropic's Console."
            case .busy: "Claude is very busy right now. Try again in a moment."
            case .network: "No connection to Claude. Check the internet and try again."
            case .other(let detail): "Something went wrong: \(detail)"
            }
        }
    }

    struct Turn: Encodable {
        let role: String
        let content: String
        var images: [Data] = []     // JPEG screenshots sent with this turn
        var files: [FileBlock] = [] // files you attached (P3): images, PDFs, text
    }

    /// One attached file as Claude reads it (shapes from Claude's docs, read 24 Nov): an image block, or a document
    /// block with a base64 PDF or plain text, titled with the file's name.
    struct FileBlock: Encodable, Equatable {
        let kind: Attachment.Kind
        let name: String
        let data: Data

        var json: [String: Any] {
            switch kind {
            case .image:
                ["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": data.base64EncodedString()]]
            case .pdf:
                ["type": "document", "title": name,
                 "source": ["type": "base64", "media_type": "application/pdf", "data": data.base64EncodedString()]]
            case .text:
                ["type": "document", "title": name,
                 "source": ["type": "text", "media_type": "text/plain", "data": String(decoding: data, as: UTF8.self)]]
            }
        }
    }

    /// One turn as the request carries it: files and pictures first, then the words (Claude's docs: files before text).
    static func message(_ turn: Turn) -> [String: Any] {
        guard !turn.images.isEmpty || !turn.files.isEmpty else { return ["role": turn.role, "content": turn.content] }
        let pictures: [[String: Any]] = turn.images.map {
            ["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": $0.base64EncodedString()]]
        }
        return ["role": turn.role, "content": turn.files.map(\.json) + pictures + [["type": "text", "text": turn.content]]]
    }

    static func stream(model: AIModel, system: String, turns: [Turn], key: String) -> AsyncThrowingStream<Event, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    guard !key.isEmpty else { throw Failure.noKey }
                    var request = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
                    request.httpMethod = "POST"
                    request.setValue(key, forHTTPHeaderField: "x-api-key")
                    request.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
                    request.setValue("application/json", forHTTPHeaderField: "content-type")
                    var body: [String: Any] = [
                        "model": model.rawValue,
                        "max_tokens": 16000,
                        "system": system,
                        "messages": turns.map(message),
                        "stream": true,
                    ]
                    if model == .opus { body["output_config"] = ["effort": "medium"] } // Opus 5.5's default, said out loud
                    if model != .haiku {
                        request.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta")
                        body["fallbacks"] = "default"
                    }
                    request.httpBody = try JSONSerialization.data(withJSONObject: body)

                    let (bytes, response): (URLSession.AsyncBytes, URLResponse)
                    do {
                        (bytes, response) = try await URLSession.shared.bytes(for: request)
                    } catch {
                        throw Failure.network
                    }
                    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                    if status != 200 {
                        var text = ""
                        for try await line in bytes.lines { text += line }
                        throw failure(status: status, body: Data(text.utf8))
                    }
                    for try await line in bytes.lines {
                        guard line.hasPrefix("data:") else { continue }
                        for event in try parse(data: Data(line.dropFirst(5).utf8)) {
                            continuation.yield(event)
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// One whole answer at once, for Code mode: Claude's blocks (thinking included) come back complete, so they can be
    /// sent back unchanged in the next request, as the API requires for a task that uses tools.
    static func call(body: Data, key: String) async throws -> Data {
        guard !key.isEmpty else { throw Failure.noKey }
        var request = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 600 // a long piece of work can take minutes
        request.setValue(key, forHTTPHeaderField: "x-api-key")
        request.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta") // for "fallbacks" in the body
        request.httpBody = body
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw Failure.network
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw failure(status: status, body: data) }
        return data
    }

    /// One server-sent event's data. Unknown events and thinking are skipped.
    nonisolated static func parse(data: Data) throws -> [Event] {
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any], let type = json["type"] as? String else { return [] }
        switch type {
        case "content_block_delta":
            guard let delta = json["delta"] as? [String: Any], delta["type"] as? String == "text_delta",
                  let text = delta["text"] as? String else { return [] }
            return [.text(text)]
        case "message_start":
            let usage = (json["message"] as? [String: Any])?["usage"] as? [String: Any]
            return [.usage(input: usage?["input_tokens"] as? Int ?? 0, output: usage?["output_tokens"] as? Int ?? 0)]
        case "message_delta":
            var events: [Event] = []
            if let usage = json["usage"] as? [String: Any], let output = usage["output_tokens"] as? Int {
                events.append(.usage(input: usage["input_tokens"] as? Int ?? -1, output: output))
            }
            if let delta = json["delta"] as? [String: Any], delta["stop_reason"] as? String == "refusal" {
                let details = (json["delta"] as? [String: Any])?["stop_details"] as? [String: Any] ?? json["stop_details"] as? [String: Any]
                events.append(.declined(details?["explanation"] as? String ?? "Claude declined this request."))
            }
            return events
        case "error":
            let error = json["error"] as? [String: Any]
            throw error?["type"] as? String == "overloaded_error" ? Failure.busy : Failure.other(error?["message"] as? String ?? "unknown error")
        default:
            return []
        }
    }

    nonisolated static func failure(status: Int, body: Data) -> Failure {
        switch status {
        case 401, 403: return .badKey
        case 402: return .billing
        case 429, 500, 504, 529: return .busy
        default:
            let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any]
            let message = (json?["error"] as? [String: Any])?["message"] as? String
            return .other(message ?? "HTTP \(status)")
        }
    }
}
