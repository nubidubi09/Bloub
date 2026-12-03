import Foundation

/// Your Claude plan, through the Claude Code you installed and logged in to yourself (Ben, 3 Dec). Anthropic allows
/// running the unmodified Claude Code with your own plan (code.claude.com/docs/en/legal-and-compliance, read 3 Dec);
/// Bloub never sees, reads or stores your login. Chat only: Claude Code's own tools, your CLAUDE.md, hooks, plugins
/// and MCP servers are all switched off, so it answers exactly like Bloub's other models.
nonisolated enum ClaudeCode {
    static let models = ["sonnet", "opus", "haiku"] // Claude Code's names for the newest of each

    /// Where `claude` is: the usual install places (an app opened from the Dock doesn't get your shell's PATH).
    static var executable: URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return ["\(home)/.local/bin/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude", "\(home)/.claude/local/claude"]
            .map { URL(fileURLWithPath: $0) }.first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    static let loginHelp = "Claude Code isn't logged in. Open Terminal, type claude, then /login, and sign in with your Claude account."

    static func arguments(model: String, system: String) -> [String] {
        ["-p", "--safe-mode", "--tools", "", "--no-session-persistence", "--model", model, "--system-prompt", system,
         "--input-format", "stream-json", "--output-format", "stream-json", "--verbose", "--include-partial-messages"]
    }

    /// One message in Claude Code's input format: the earlier turns as a transcript, then your newest question with
    /// its pictures and files (in Claude's own block shape, which Claude Code takes as it is).
    static func input(_ turns: [Claude.Turn]) -> Data {
        guard let last = turns.last else { return Data() }
        let earlier = turns.dropLast().map { "\($0.role == "user" ? "User" : "You (Bloub)"): \($0.content)" }.joined(separator: "\n\n")
        var content: [[String: Any]] = earlier.isEmpty ? [] : [["type": "text", "text": "The conversation so far:\n\n\(earlier)\n\nThe user's newest message follows."]]
        let newest = Claude.message(last)["content"]
        content += (newest as? [[String: Any]]) ?? [["type": "text", "text": newest as? String ?? ""]]
        let line: [String: Any] = ["type": "user", "message": ["role": "user", "content": content]]
        return ((try? JSONSerialization.data(withJSONObject: line)) ?? Data()) + Data("\n".utf8)
    }

    /// What one line of its output means for Bloub. `streamed`: text already came in pieces, so the whole message
    /// at the end isn't shown twice.
    static func events(_ line: String, streamed: inout Bool) throws -> [Claude.Event] {
        guard let json = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any] else { return [] }
        switch json["type"] as? String {
        case "stream_event":
            let event = json["event"] as? [String: Any], delta = event?["delta"] as? [String: Any]
            guard delta?["type"] as? String == "text_delta", let text = delta?["text"] as? String else { return [] }
            streamed = true
            return [.text(text)]
        case "assistant":
            guard !streamed else { return [] }
            let blocks = (json["message"] as? [String: Any])?["content"] as? [[String: Any]] ?? []
            let text = blocks.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }.joined()
            return text.isEmpty ? [] : [.text(text)]
        case "result":
            if json["is_error"] as? Bool == true {
                let said = json["result"] as? String ?? "Claude Code stopped with an error."
                throw Claude.Failure.other(said.localizedCaseInsensitiveContains("not logged in") || said.contains("/login") ? loginHelp : said)
            }
            let usage = json["usage"] as? [String: Any] ?? [:]
            let read = usage["cache_read_input_tokens"] as? Int ?? 0, written = usage["cache_creation_input_tokens"] as? Int ?? 0
            return [.usage(input: (usage["input_tokens"] as? Int ?? 0) + read + written, output: usage["output_tokens"] as? Int ?? 0)]
        default:
            return []
        }
    }

    /// Runs Claude Code and gives its output line by line; tests bring their own.
    typealias Run = @Sendable (_ arguments: [String], _ input: Data) -> AsyncThrowingStream<String, Error>
    nonisolated(unsafe) static var run: Run = { arguments, input in
        AsyncThrowingStream { out in
            guard let executable else { out.finish(throwing: Claude.Failure.other("Claude Code isn't installed. Get it at claude.com/code, then log in.")); return }
            let process = Process(), stdin = Pipe(), stdout = Pipe()
            process.executableURL = executable
            process.arguments = arguments
            process.currentDirectoryURL = FileManager.default.temporaryDirectory // no project folder, no CLAUDE.md to find
            var environment = ProcessInfo.processInfo.environment
            environment["ANTHROPIC_API_KEY"] = nil // your plan, never a key that happens to be set
            process.environment = environment
            (process.standardInput, process.standardOutput, process.standardError) = (stdin, stdout, FileHandle.nullDevice)
            let reading = Task.detached {
                do {
                    for try await line in stdout.fileHandleForReading.bytes.lines { out.yield(line) }
                    out.finish()
                } catch { out.finish(throwing: error) }
            }
            out.onTermination = { _ in reading.cancel(); if process.isRunning { process.terminate() } }
            do {
                try process.run()
                stdin.fileHandleForWriting.write(input)
                try? stdin.fileHandleForWriting.close()
            } catch {
                out.finish(throwing: Claude.Failure.other("Claude Code couldn't start: \(error.localizedDescription)"))
            }
        }
    }

    /// An answer for Chat, as it arrives.
    static func stream(model: AIModel, system: String, turns: [Claude.Turn]) -> AsyncThrowingStream<Claude.Event, Error> {
        let feature = PlanUsage.feature // what this answer is for, for the usage block
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    var streamed = false
                    for try await line in run(arguments(model: model.modelID, system: system), input(turns)) {
                        PlanUsage.track(line, feature: feature)
                        for event in try events(line, streamed: &streamed) { continuation.yield(event) }
                    }
                    continuation.finish()
                } catch { continuation.finish(throwing: error) }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// One whole answer in Claude's shape, for the small helpers (memory, the safety check). Not for tools: Code mode
    /// and connectors need a model with a key.
    static func call(_ claude: [String: Any], model: AIModel) async throws -> Data {
        guard (claude["tools"] as? [Any] ?? []).isEmpty else {
            throw Claude.Failure.other("Your Claude plan works in Chat. For Code mode and connectors, pick a model with a key.")
        }
        var system = Compatible.text(claude["system"])
        if let schema = ((claude["output_config"] as? [String: Any])?["format"] as? [String: Any])?["schema"],
           let data = try? JSONSerialization.data(withJSONObject: schema, options: [.sortedKeys]) {
            system += "\n\nReply with only one JSON object that follows this JSON schema, with nothing before or after it:\n" + String(decoding: data, as: UTF8.self)
        }
        let turns = (claude["messages"] as? [[String: Any]] ?? []).map { Claude.Turn(role: $0["role"] as? String ?? "user", content: Compatible.text($0["content"])) }
        var text = "", used = (input: 0, output: 0)
        for try await event in stream(model: model, system: system, turns: turns) {
            switch event {
            case .text(let piece): text += piece
            case .usage(let input, let output): used = (input, output)
            default: break
            }
        }
        if claude["output_config"] != nil, let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}") { text = String(text[start...end]) }
        let answer: [String: Any] = ["content": [["type": "text", "text": text]], "stop_reason": "end_turn",
                                     "usage": ["input_tokens": used.input, "output_tokens": used.output]]
        return try JSONSerialization.data(withJSONObject: answer)
    }
}

extension ClaudeCode {
    /// A running Claude Code that keeps listening: Code mode answers its permission questions while it works.
    struct Drive: Sendable {
        let lines: AsyncThrowingStream<String, Error>
        let write: @Sendable (Data) -> Void
        let close: @Sendable () -> Void
    }
    typealias Start = @Sendable (_ arguments: [String], _ folder: URL) -> Drive
    nonisolated(unsafe) static var start: Start = { arguments, folder in
        let process = Process(), stdin = Pipe(), stdout = Pipe()
        let lines = AsyncThrowingStream<String, Error> { out in
            guard let executable else { out.finish(throwing: Claude.Failure.other("Claude Code isn't installed. Get it at claude.com/code, then log in.")); return }
            process.executableURL = executable
            process.arguments = arguments
            process.currentDirectoryURL = folder
            var environment = ProcessInfo.processInfo.environment
            environment["ANTHROPIC_API_KEY"] = nil // your plan, never a key that happens to be set
            process.environment = environment
            (process.standardInput, process.standardOutput, process.standardError) = (stdin, stdout, FileHandle.nullDevice)
            let reading = Task.detached {
                do {
                    for try await line in stdout.fileHandleForReading.bytes.lines { out.yield(line) }
                    out.finish()
                } catch { out.finish(throwing: error) }
            }
            out.onTermination = { _ in reading.cancel(); if process.isRunning { process.terminate() } }
            do { try process.run() } catch { out.finish(throwing: Claude.Failure.other("Claude Code couldn't start: \(error.localizedDescription)")) }
        }
        return Drive(lines: lines, write: { try? stdin.fileHandleForWriting.write(contentsOf: $0) },
                     close: { try? stdin.fileHandleForWriting.close() })
    }

    /// Code mode on your plan: Claude Code works in the folder with its own tools; your approval mode decides what asks.
    static func codeArguments(model: String, mode: ApprovalMode, session: String, resume: Bool, system: String) -> [String] {
        ["-p", "--safe-mode", "--model", model, "--input-format", "stream-json", "--output-format", "stream-json", "--verbose",
         "--permission-prompt-tool", "stdio", "--append-system-prompt", system]
            + (resume ? ["--resume", session] : ["--session-id", session])
            + (mode == .plan ? ["--permission-mode", "plan"] : mode == .turbo ? ["--permission-mode", "bypassPermissions"] : [])
    }

    static func line(_ object: [String: Any]) -> Data {
        ((try? JSONSerialization.data(withJSONObject: object)) ?? Data()) + Data("\n".utf8)
    }
}
