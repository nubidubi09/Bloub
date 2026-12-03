import Foundation
import PDFKit

/// Which connection a request takes: Claude's own, or the OpenAI format for every other provider (Ben, 26 Nov).
nonisolated enum AI {
    /// One whole answer for Code mode and memory. The request and the answer keep Claude's shape inside the app.
    static func call(body: Data, key: String, thinking: (@Sendable (String) -> Void)? = nil) async throws -> Data {
        let json = try JSONSerialization.jsonObject(with: body) as? [String: Any] ?? [:]
        if let model = AIModel(rawValue: json["model"] as? String ?? "").map({ $0.viaPlan(key: key) }), model.provider == .claudeCode { return try await ClaudeCode.call(json, model: model) }
        guard let model = AIModel(rawValue: json["model"] as? String ?? ""), !model.isClaude else {
            return try await Claude.call(body: body, key: key, thinking: thinking) // the Claude key goes to Claude only
        }
        return try await Compatible.call(json, model: model)
    }

    /// An answer for Chat, as it arrives.
    static func stream(model: AIModel, system: String, turns: [Claude.Turn], key: String, lookBack: Claude.LookBack? = nil,
                       connected: Connected? = nil) -> AsyncThrowingStream<Claude.Event, Error> {
        let model = model.viaPlan(key: key)
        return model.provider == .claudeCode ? ClaudeCode.stream(model: model, system: system, turns: turns)
            : model.isClaude ? Claude.stream(model: model, system: system, turns: turns, key: key, lookBack: lookBack, connected: connected)
                       : Compatible.stream(model: model, system: system, turns: turns, lookBack: lookBack, connected: connected)
    }
}

/// Turns Bloub's requests (Claude's shape) into the OpenAI chat format and the answers back. Web search and page
/// reading, shown thinking and caching are Claude's own and are left out.
nonisolated enum Compatible {
    typealias Send = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)
    nonisolated(unsafe) static var send: Send = { request in // tests bring their own
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (data, http)
    }
    typealias Lines = @Sendable (URLRequest) async throws -> (lines: AsyncThrowingStream<String, Error>, status: Int)
    nonisolated(unsafe) static var open: Lines = { request in
        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        let lines = AsyncThrowingStream<String, Error> { out in
            let task = Task {
                do { for try await line in bytes.lines { out.yield(line) }; out.finish() } catch { out.finish(throwing: error) }
            }
            out.onTermination = { _ in task.cancel() }
        }
        return (lines, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }

    // MARK: To the OpenAI format

    static func body(from claude: [String: Any], model: AIModel) -> [String: Any] {
        var messages: [[String: Any]] = []
        var system = text(claude["system"])
        if let schema = ((claude["output_config"] as? [String: Any])?["format"] as? [String: Any])?["schema"],
           let data = try? JSONSerialization.data(withJSONObject: schema, options: [.sortedKeys]) {
            system += "\n\nReply with only one JSON object that follows this JSON schema, with nothing before or after it:\n"
                + String(decoding: data, as: UTF8.self)
        }
        if !system.isEmpty { messages.append(["role": "system", "content": system]) }
        for message in claude["messages"] as? [[String: Any]] ?? [] { messages += translated(message) }
        var body: [String: Any] = ["model": model.modelID, "messages": messages]
        if let most = claude["max_tokens"] as? Int { // OpenAI's newer models only accept the second name
            body[model.provider == .openai ? "max_completion_tokens" : "max_tokens"] = most
        }
        let tools: [[String: Any]] = (claude["tools"] as? [[String: Any]] ?? []).compactMap { tool in
            guard let schema = tool["input_schema"], let name = tool["name"] as? String else { return nil } // Claude's web tools stay behind
            return ["type": "function", "function": ["name": name, "description": tool["description"] as? String ?? "", "parameters": schema]]
        }
        if !tools.isEmpty { body["tools"] = tools }
        return body
    }

    static func text(_ value: Any?) -> String {
        if let string = value as? String { return string }
        return (value as? [[String: Any]] ?? []).compactMap { $0["text"] as? String }.joined(separator: "\n")
    }

    /// One of Claude's messages as the OpenAI format's messages: tool results become messages of their own, first.
    private static func translated(_ message: [String: Any]) -> [[String: Any]] {
        let role = message["role"] as? String ?? "user"
        if let words = message["content"] as? String { return [["role": role, "content": words]] }
        let blocks = message["content"] as? [[String: Any]] ?? []
        if role == "assistant" {
            var out: [String: Any] = ["role": "assistant"]
            out["content"] = blocks.filter { $0["type"] as? String == "text" }.compactMap { $0["text"] as? String }.joined(separator: "\n")
            let calls: [[String: Any]] = blocks.filter { $0["type"] as? String == "tool_use" }.map { use in
                let input = (try? JSONSerialization.data(withJSONObject: use["input"] ?? [String: Any](), options: [.sortedKeys])) ?? Data("{}".utf8)
                var call: [String: Any] = ["id": use["id"] as? String ?? "", "type": "function",
                                           "function": ["name": use["name"] as? String ?? "", "arguments": String(decoding: input, as: UTF8.self)]]
                if let extra = use["extra_content"] { call["extra_content"] = extra } // Gemini wants its own signature back
                return call
            }
            if !calls.isEmpty { out["tool_calls"] = calls }
            if let reasoning = blocks.first(where: { $0["type"] as? String == "reasoning" })?["text"] as? String {
                out["reasoning_content"] = reasoning // Kimi's thinking models want it back with their tool calls
            }
            return [out]
        }
        var results: [[String: Any]] = [], parts: [[String: Any]] = []
        for block in blocks {
            if block["type"] as? String == "tool_result" {
                var words = text(block["content"])
                // A picture can't travel inside a tool result in this format: it follows as your message.
                let pictures = (block["content"] as? [[String: Any]] ?? []).compactMap(part).filter { $0["type"] as? String == "image_url" }
                if !pictures.isEmpty { parts.append(["type": "text", "text": "The picture from that tool:"]); parts += pictures }
                if block["is_error"] as? Bool == true { words = "Error: " + words }
                results.append(["role": "tool", "tool_call_id": block["tool_use_id"] as? String ?? "", "content": words])
            } else if let one = part(block) {
                parts.append(one)
            }
        }
        return results + (parts.isEmpty ? [] : [["role": "user", "content": parts]])
    }

    /// One block of yours (words, a picture, a document). PDFs travel as their text.
    private static func part(_ block: [String: Any]) -> [String: Any]? {
        let source = block["source"] as? [String: Any] ?? [:]
        switch block["type"] as? String {
        case "text":
            return ["type": "text", "text": block["text"] as? String ?? ""]
        case "image":
            let kind = source["media_type"] as? String ?? "image/jpeg"
            return ["type": "image_url", "image_url": ["url": "data:\(kind);base64,\(source["data"] as? String ?? "")"]]
        case "document":
            let title = block["title"] as? String ?? "Attached file"
            var words = source["data"] as? String ?? ""
            if source["type"] as? String == "base64" {
                words = Data(base64Encoded: words).flatMap { PDFDocument(data: $0)?.string } ?? ""
                if words.isEmpty { words = "(This PDF has no text that can be read. Only its text can be sent to this model.)" }
            }
            return ["type": "text", "text": "[File “\(title)”]\n\(words)\n[End of file]"]
        default:
            return nil
        }
    }

    // MARK: Back from the OpenAI format

    static func answer(from json: [String: Any]) throws -> [String: Any] {
        guard let choice = (json["choices"] as? [[String: Any]])?.first, let message = choice["message"] as? [String: Any] else {
            throw Claude.Failure.other("The answer couldn't be read.")
        }
        var content: [[String: Any]] = []
        if let reasoning = message["reasoning_content"] as? String, !reasoning.isEmpty { content.append(["type": "reasoning", "text": reasoning]) }
        var words = message["content"] as? String ?? ""
        if words.hasPrefix("```") { // a model asked for JSON often wraps it
            words = words.split(separator: "\n", omittingEmptySubsequences: false).dropFirst().joined(separator: "\n")
            if let end = words.range(of: "```", options: .backwards) { words = String(words[..<end.lowerBound]) }
            words = words.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if !words.isEmpty { content.append(["type": "text", "text": words]) }
        let calls = message["tool_calls"] as? [[String: Any]] ?? []
        for (i, call) in calls.enumerated() { content.append(use(call, number: i)) }
        let usage = json["usage"] as? [String: Any]
        return ["content": content, "stop_reason": stop(choice["finish_reason"] as? String, calls: !calls.isEmpty),
                "usage": ["input_tokens": usage?["prompt_tokens"] as? Int ?? 0, "output_tokens": usage?["completion_tokens"] as? Int ?? 0]]
    }

    private static func use(_ call: [String: Any], number: Int) -> [String: Any] {
        let function = call["function"] as? [String: Any] ?? [:]
        let input = (try? JSONSerialization.jsonObject(with: Data((function["arguments"] as? String ?? "{}").utf8))) as? [String: Any] ?? [:]
        let id = call["id"] as? String ?? ""
        var block: [String: Any] = ["type": "tool_use", "id": id.isEmpty ? "call_\(number)_\(UUID().uuidString.prefix(8))" : id,
                                    "name": function["name"] as? String ?? "", "input": input]
        if let extra = call["extra_content"] { block["extra_content"] = extra }
        return block
    }

    private static func stop(_ reason: String?, calls: Bool) -> String {
        if calls { return "tool_use" }
        return reason == "length" ? "max_tokens" : reason == "content_filter" ? "refusal" : "end_turn"
    }

    // MARK: Asking

    static func request(_ provider: Provider, path: String, body: [String: Any]? = nil) throws -> URLRequest {
        guard let base = provider.base else { throw Claude.Failure.other("Check the address for \(provider.name) in Settings → AI.") }
        let key = ProviderRegistry.keys[provider] ?? ""
        guard !key.isEmpty || provider == .own else { throw Claude.Failure.other("Add your \(provider.name) key in Settings → AI, then ask again.") }
        var request = URLRequest(url: base.appending(path: path))
        request.timeoutInterval = 600
        if !key.isEmpty { request.setValue("Bearer \(key)", forHTTPHeaderField: "authorization") }
        if let body {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "content-type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        return request
    }

    static func failure(_ provider: Provider, status: Int, body: Data) -> Claude.Failure {
        let json = try? JSONSerialization.jsonObject(with: body)
        let error = ((json as? [String: Any]) ?? (json as? [[String: Any]])?.first)?["error"] as? [String: Any] // Gemini answers with a list
        let said = (error?["message"] as? String).map { String($0.prefix(300)) } ?? "HTTP \(status)"
        switch status {
        case 401, 403: return .other("\(provider.name) didn't accept the key. Check it in Settings → AI.")
        case 429: return .other("\(provider.name) says too many requests or no credit: \(said)")
        case 500, 502, 503, 504, 529: return .other("\(provider.name) is busy. Try again in a moment.")
        default: return .other("\(provider.name): \(said)")
        }
    }

    private static func unreachable(_ provider: Provider, _ error: Error) -> Error {
        error is Claude.Failure || error is CancellationError ? error : Claude.Failure.other("No connection to \(provider.name). Check the internet and the address, then try again.")
    }

    static func call(_ claude: [String: Any], model: AIModel) async throws -> Data {
        let provider = model.provider
        let request = try request(provider, path: "chat/completions", body: body(from: claude, model: model))
        do {
            var (data, response) = try await send(request)
            for wait in [2, 5] where Claude.retryable.contains(response.statusCode) { // busy: twice more, quietly
                try await Task.sleep(for: .seconds(wait))
                (data, response) = try await send(request)
            }
            guard response.statusCode == 200 else { throw failure(provider, status: response.statusCode, body: data) }
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw Claude.Failure.other("The answer couldn't be read.") }
            return try JSONSerialization.data(withJSONObject: answer(from: json))
        } catch {
            throw unreachable(provider, error)
        }
    }

    static func stream(model: AIModel, system: String, turns: [Claude.Turn], lookBack: Claude.LookBack?, connected: Connected? = nil) -> AsyncThrowingStream<Claude.Event, Error> {
        let provider = model.provider
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    var messages = turns.map(Claude.message)
                    var used = (input: 0, output: 0)
                    let limit = connected == nil ? 3 : Claude.connectorRounds + 3
                    for round in 0..<limit {
                        let claude: [String: Any] = ["system": system, "messages": messages,
                                                     "tools": Claude.clientTools(history: lookBack != nil && round < 2) + (connected?.tools ?? [])]
                        var body = body(from: claude, model: model)
                        body["stream"] = true
                        body["stream_options"] = ["include_usage": true]
                        let request = try request(provider, path: "chat/completions", body: body)
                        let (lines, status) = try await open(request)
                        if status != 200 {
                            var text = ""
                            for try await line in lines { text += line }
                            throw failure(provider, status: status, body: Data(text.utf8))
                        }
                        var words = "", reason: String?, counted: (Int, Int)?
                        var calls: [Int: (id: String, name: String, arguments: String, extra: Any?)] = [:]
                        for try await line in lines {
                            guard line.hasPrefix("data:") else { continue }
                            let data = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                            guard data != "[DONE]", let json = try? JSONSerialization.jsonObject(with: Data(data.utf8)) as? [String: Any] else { continue }
                            if let usage = json["usage"] as? [String: Any], let input = usage["prompt_tokens"] as? Int {
                                counted = (input, usage["completion_tokens"] as? Int ?? 0)
                            }
                            guard let choice = (json["choices"] as? [[String: Any]])?.first else { continue }
                            reason = choice["finish_reason"] as? String ?? reason
                            let delta = choice["delta"] as? [String: Any] ?? [:]
                            if let piece = delta["content"] as? String, !piece.isEmpty {
                                words += piece
                                continuation.yield(.text(piece))
                            }
                            for (n, call) in (delta["tool_calls"] as? [[String: Any]] ?? []).enumerated() {
                                let i = call["index"] as? Int ?? n
                                var sofar = calls[i] ?? ("", "", "", nil)
                                let function = call["function"] as? [String: Any] ?? [:]
                                sofar.id = call["id"] as? String ?? sofar.id
                                sofar.name += function["name"] as? String ?? ""
                                sofar.arguments += function["arguments"] as? String ?? ""
                                sofar.extra = call["extra_content"] ?? sofar.extra
                                calls[i] = sofar
                            }
                        }
                        // No count from the provider: about four letters a token, so your limit still moves.
                        let counts = counted ?? ((request.httpBody?.count ?? 0) / 4, words.count / 4)
                        used = (used.input + counts.0, used.output + counts.1)
                        continuation.yield(.usage(input: used.input, output: used.output))
                        let uses = calls.keys.sorted().compactMap { i -> [String: Any]? in
                            guard let c = calls[i] else { return nil }
                            var call: [String: Any] = ["id": c.id, "function": ["name": c.name, "arguments": c.arguments]]
                            if let extra = c.extra { call["extra_content"] = extra }
                            return use(call, number: i)
                        }
                        if round < limit - 1, let results = try await Claude.results(for: uses, round: round, lookBack: lookBack, connected: connected,
                                                                                      say: { continuation.yield($0) }) {
                            if !words.isEmpty { continuation.yield(.text("\n\n")) }
                            messages.append(["role": "assistant", "content": (words.isEmpty ? [] : [["type": "text", "text": words]]) + uses])
                            messages.append(["role": "user", "content": results])
                            continue
                        }
                        for call in uses {
                            let input = call["input"] as? [String: Any] ?? [:]
                            if call["name"] as? String == "ask_user", let question = input["question"] as? String {
                                continuation.yield(.question(question, options: Array((input["options"] as? [String] ?? []).prefix(4))))
                            } else if call["name"] as? String == "install_skill", let url = input["url"] as? String {
                                continuation.yield(.installSkill(url))
                            } else if call["name"] as? String == "save_skill", let text = input["text"] as? String {
                                continuation.yield(.saveSkill(text))
                            }
                        }
                        if reason == "content_filter" { continuation.yield(.declined("\(provider.name) declined this request.")) }
                        break
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: unreachable(provider, error))
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// The provider's own list of models, for "Load list".
    static func models(_ provider: Provider) async throws -> [String] {
        let request = try request(provider, path: "models")
        do {
            let (data, response) = try await send(request)
            guard response.statusCode == 200 else { throw failure(provider, status: response.statusCode, body: data) }
            let list = (try JSONSerialization.jsonObject(with: data) as? [String: Any])?["data"] as? [[String: Any]] ?? []
            return list.compactMap { $0["id"] as? String }.map { $0.replacingOccurrences(of: "models/", with: "") }.sorted()
        } catch {
            throw unreachable(provider, error)
        }
    }
}
