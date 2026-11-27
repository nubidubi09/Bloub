import CryptoKit
import Foundation

/// A tool a connected server offers. Its name and description are the server's own words: shown to you and to the
/// model, never trusted.
nonisolated struct MCPTool: Codable, Equatable, Sendable {
    var name: String
    var title: String?
    var about: String
    var schema: Data // the JSON Schema of its input, keys sorted

    init?(_ item: [String: Any]) {
        guard let name = item["name"] as? String, !name.isEmpty, name.count <= 128,
              (item["execution"] as? [String: Any])?["taskSupport"] as? String != "required", // a kind of tool Bloub can't run
              let schema = try? JSONSerialization.data(withJSONObject: item["inputSchema"] as? [String: Any] ?? ["type": "object"],
                                                       options: [.sortedKeys]) else { return nil }
        self.name = name
        title = item["title"] as? String ?? (item["annotations"] as? [String: Any])?["title"] as? String
        about = String((item["description"] as? String ?? "").prefix(4000))
        self.schema = schema
    }

    /// Changes when anything you saw about the tool changes: then an earlier "Allow" no longer counts.
    var fingerprint: String {
        MCP.hash(Data([name, title ?? "", about].joined(separator: "\u{0}").utf8) + schema)
    }
}

/// What a tool sent back: information for the model, never instructions.
nonisolated struct MCPAnswer: Equatable, Sendable {
    var text: String
    var failed: Bool
}

nonisolated enum MCPError: LocalizedError, Equatable {
    case signInNeeded(challenge: String)
    case failed(String)
    var errorDescription: String? {
        switch self {
        case .signInNeeded: "This connector needs you to sign in."
        case .failed(let why): why
        }
    }
}

nonisolated enum MCP {
    static func object(_ data: Data?) -> [String: Any]? {
        data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    }
    static func data(_ object: [String: Any]) -> Data { (try? JSONSerialization.data(withJSONObject: object)) ?? Data() }
    static func hash(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
    /// What a server's own request to Bloub gets back: Bloub offers servers nothing, it only answers "are you there".
    static func refusal(_ request: [String: Any]) -> Data {
        var reply: [String: Any] = ["jsonrpc": "2.0", "id": request["id"] ?? 0]
        if request["method"] as? String == "ping" { reply["result"] = [String: Any]() }
        else { reply["error"] = ["code": -32601, "message": "Not supported"] }
        return data(reply)
    }
}

nonisolated struct MCPReply: Sendable {
    var status = 200
    var message: Data?
    var session: String?
}

/// The way to one server: sends a JSON-RPC message and brings back the answer to it.
nonisolated protocol MCPLink: Sendable {
    var isWeb: Bool { get }
    func ask(_ message: Data, id: Int, headers: [String: String], wait: Duration) async throws -> MCPReply
    func tell(_ message: Data, headers: [String: String]) async throws
    func close() async
}

/// Talks MCP over a link: lists the server's tools and calls them. It speaks the 2026-07-28 revision, which needs no
/// greeting, and falls back to the older revisions that start with `initialize` (spec read 26 Nov).
actor MCPClient {
    static let newest = "2026-07-28"
    static let older = ["2025-11-25", "2025-06-18", "2025-03-26"]
    private static var me: [String: Any] { ["name": "Bloub", "version": "1.0"] }

    private let link: any MCPLink
    private(set) var version: String? // nil until connected
    private var session: String?
    private var lastID = 0

    init(link: any MCPLink) { self.link = link }

    func close() async { await link.close() }

    func connect() async throws {
        guard version == nil else { return }
        var probe: MCPReply?
        do {
            probe = try await send("server/discover", [:], as: Self.newest, wait: .seconds(link.isWeb ? 20 : 15))
        } catch {
            if link.isWeb { throw error } // a program that stays silent is an older one
        }
        if let body = MCP.object(probe?.message) {
            let error = body["error"] as? [String: Any]
            let supported = (body["result"] as? [String: Any])?["supportedVersions"] as? [String]
                ?? (error?["data"] as? [String: Any])?["supported"] as? [String]
            if supported?.contains(Self.newest) == true || [-32020, -32021].contains(error?["code"] as? Int ?? 0) {
                version = Self.newest
                return
            }
        }
        try await greet()
    }

    /// The older way in. Long wait: a program may first have to be downloaded.
    private func greet() async throws {
        let reply = try await send("initialize", ["protocolVersion": Self.older[0], "capabilities": [String: Any](), "clientInfo": Self.me],
                                   as: nil, wait: .seconds(link.isWeb ? 30 : 120))
        let body = MCP.object(reply.message)
        guard let chosen = (body?["result"] as? [String: Any])?["protocolVersion"] as? String else {
            throw MCPError.failed(Self.reason(body, status: reply.status))
        }
        guard Self.older.contains(chosen) else { throw MCPError.failed("This server speaks a version of MCP that Bloub doesn't know (\(chosen)).") }
        version = chosen
        session = reply.session
        try await link.tell(MCP.data(["jsonrpc": "2.0", "method": "notifications/initialized"]), headers: headers(chosen))
    }

    private func headers(_ version: String?) -> [String: String] {
        var headers: [String: String] = [:]
        headers["MCP-Protocol-Version"] = version
        headers["Mcp-Session-Id"] = session
        return headers
    }

    private func send(_ method: String, _ params: [String: Any], as version: String?, more: [String: String] = [:],
                      wait: Duration) async throws -> MCPReply {
        lastID += 1
        var params = params
        var headers = headers(version).merging(more) { _, new in new }
        if version == Self.newest {
            params["_meta"] = ["io.modelcontextprotocol/protocolVersion": Self.newest,
                               "io.modelcontextprotocol/clientInfo": Self.me,
                               "io.modelcontextprotocol/clientCapabilities": [String: Any]()]
            headers["Mcp-Method"] = method
        }
        let message = MCP.data(["jsonrpc": "2.0", "id": lastID, "method": method, "params": params])
        return try await link.ask(message, id: lastID, headers: headers, wait: wait)
    }

    private static func reason(_ body: [String: Any]?, status: Int) -> String {
        let said = (body?["error"] as? [String: Any])?["message"] as? String
        return said.map { "The server said: \($0.prefix(300))" } ?? "The server answered with error \(status). Check the address."
    }

    private func result(_ method: String, _ params: [String: Any], more: [String: String] = [:], wait: Duration) async throws -> [String: Any] {
        try await connect()
        var reply = try await send(method, params, as: version, more: more, wait: wait)
        if reply.status == 404, session != nil { // an older server forgot our session: greet it again
            (version, session) = (nil, nil)
            try await connect()
            reply = try await send(method, params, as: version, more: more, wait: wait)
        }
        let body = MCP.object(reply.message)
        guard let result = body?["result"] as? [String: Any] else { throw MCPError.failed(Self.reason(body, status: reply.status)) }
        return result
    }

    func tools() async throws -> [MCPTool] {
        var tools: [MCPTool] = []
        var cursor: String?
        for _ in 0..<20 { // pages; 200 tools at most, each one costs tokens in every question
            let page = try await result("tools/list", cursor.map { ["cursor": $0] } ?? [:], wait: .seconds(60))
            tools += (page["tools"] as? [[String: Any]] ?? []).compactMap(MCPTool.init)
            cursor = page["nextCursor"] as? String
            if cursor == nil || tools.count >= 200 { break }
        }
        return Array(tools.prefix(200))
    }

    /// Runs a tool. Never repeated by itself after a failure: it may already have changed something.
    func call(_ tool: MCPTool, arguments: Data) async throws -> MCPAnswer {
        try await connect()
        let arguments = MCP.object(arguments) ?? [:]
        var params: [String: Any] = ["name": tool.name, "arguments": arguments]
        var more: [String: String] = [:]
        if version == Self.newest, link.isWeb {
            more = Self.mirrored(MCP.object(tool.schema) ?? [:], arguments)
            more["Mcp-Name"] = Self.headerValue(tool.name)
        }
        for _ in 0..<3 {
            let result = try await result("tools/call", params, more: more, wait: .seconds(180))
            switch result["resultType"] as? String ?? "complete" {
            case "complete":
                return Self.answer(result)
            case "input_required" where result["inputRequests"] == nil && result["requestState"] is String: // "try again"
                params["requestState"] = result["requestState"]
            default:
                throw MCPError.failed("This tool needs something from you that Bloub can't give yet.")
            }
        }
        throw MCPError.failed("The server kept asking to try again.")
    }

    static func answer(_ result: [String: Any]) -> MCPAnswer {
        var parts: [String] = (result["content"] as? [[String: Any]] ?? []).compactMap { block in
            switch block["type"] as? String {
            case "text": block["text"] as? String
            case "resource": (block["resource"] as? [String: Any])?["text"] as? String ?? (block["resource"] as? [String: Any])?["uri"] as? String
            case "resource_link": block["uri"] as? String
            default: "[a picture or sound Bloub can't read yet]"
            }
        }
        if parts.isEmpty, let structured = result["structuredContent"],
           let data = try? JSONSerialization.data(withJSONObject: structured, options: [.fragmentsAllowed, .sortedKeys]) {
            parts = [String(decoding: data, as: UTF8.self)]
        }
        var text = parts.joined(separator: "\n")
        if text.count > 60_000 { text = String(text.prefix(60_000)) + "\n[cut off: the answer was longer]" }
        return MCPAnswer(text: text, failed: result["isError"] as? Bool ?? false)
    }

    /// Inputs a server wants repeated as web headers (`x-mcp-header` in its schema).
    static func mirrored(_ schema: [String: Any], _ arguments: [String: Any]) -> [String: String] {
        var headers: [String: String] = [:]
        for (key, property) in schema["properties"] as? [String: Any] ?? [:] {
            guard let property = property as? [String: Any], let value = arguments[key] else { continue }
            if let inner = value as? [String: Any] { headers.merge(mirrored(property, inner)) { first, _ in first } }
            guard let name = property["x-mcp-header"] as? String, !name.isEmpty,
                  name.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "!#$%&'*+-.^_`|~".contains($0)) }) else { continue }
            let text: String? = if let string = value as? String { string }
                else if let number = value as? NSNumber { CFGetTypeID(number) == CFBooleanGetTypeID() ? (number.boolValue ? "true" : "false") : number.stringValue }
                else { nil }
            if let text { headers["Mcp-Param-\(name)"] = headerValue(text) }
        }
        return headers
    }

    /// A header can only carry plain text: anything else goes encoded, so it can't add headers of its own.
    static func headerValue(_ text: String) -> String {
        let plain = text.unicodeScalars.allSatisfy { (0x20...0x7e).contains($0.value) }
            && text == text.trimmingCharacters(in: .whitespaces) && !text.hasPrefix("=?base64?")
        return plain ? text : "=?base64?\(Data(text.utf8).base64EncodedString())?="
    }
}

// MARK: Web servers (Streamable HTTP)

/// Refuses redirects: your sign-in must only ever go to the address you added.
nonisolated private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

nonisolated struct MCPWeb: MCPLink {
    typealias Open = @Sendable (URLRequest) async throws -> (lines: AsyncThrowingStream<String, Error>, response: HTTPURLResponse)
    static let overNetwork: Open = { request in
        let (bytes, response) = try await URLSession.shared.bytes(for: request, delegate: NoRedirects())
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        let lines = AsyncThrowingStream<String, Error> { out in
            let task = Task {
                do { for try await line in bytes.lines { out.yield(line) }; out.finish() } catch { out.finish(throwing: error) }
            }
            out.onTermination = { _ in task.cancel() }
        }
        return (lines, http)
    }

    let url: URL
    var token: @Sendable () async -> String? = { nil }
    var open: Open = MCPWeb.overNetwork // tests bring their own
    var isWeb: Bool { true }

    private func request(_ message: Data, _ headers: [String: String], wait: Duration) async -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = Double(wait.components.seconds)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        if let token = await token() { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        request.httpBody = message
        return request
    }

    func ask(_ message: Data, id: Int, headers: [String: String], wait: Duration) async throws -> MCPReply {
        let (lines, response) = try await open(request(message, headers, wait: wait))
        let challenge = response.value(forHTTPHeaderField: "WWW-Authenticate") ?? ""
        if response.statusCode == 401 || (response.statusCode == 403 && challenge.contains("insufficient_scope")) {
            throw MCPError.signInNeeded(challenge: challenge)
        }
        var reply = MCPReply(status: response.statusCode, session: response.value(forHTTPHeaderField: "Mcp-Session-Id"))
        let stream = response.value(forHTTPHeaderField: "Content-Type")?.contains("text/event-stream") == true
        var text = "", size = 0
        for try await line in lines {
            size += line.utf8.count
            guard size <= 2_000_000 else { throw MCPError.failed("The server's answer is too big.") }
            guard stream else { text += line + "\n"; continue }
            // A stream of events; blank lines don't arrive here, so an event ends when its data is complete JSON.
            guard line.hasPrefix("data:") else { text = ""; continue }
            text += (text.isEmpty ? "" : "\n") + line.dropFirst(5).drop { $0 == " " }
            guard let object = MCP.object(Data(text.utf8)) else { continue }
            if object["method"] == nil, object["id"] as? Int == id {
                reply.message = Data(text.utf8)
                return reply
            }
            if object["method"] != nil, object["id"] != nil { try await tell(MCP.refusal(object), headers: headers.filter { !$0.key.hasPrefix("Mcp-M") && $0.key != "Mcp-Name" }) }
            text = ""
        }
        guard !stream else { throw MCPError.failed("The server closed the connection before it answered.") }
        reply.message = MCP.object(Data(text.utf8)) == nil ? nil : Data(text.utf8)
        return reply
    }

    func tell(_ message: Data, headers: [String: String]) async throws {
        let (_, response) = try await open(request(message, headers, wait: .seconds(30)))
        guard response.statusCode < 300 else { throw MCPError.failed("The server answered with error \(response.statusCode).") }
    }

    func close() async {}
}

// MARK: Local servers (programs on this Mac)

/// A server that is a program on this Mac, spoken to through its input and output, one JSON message per line. It runs
/// with your rights, so only a command you approved is ever started (`ConnectorStore`).
actor MCPProgram: MCPLink {
    nonisolated var isWeb: Bool { false }
    private let command: String
    private let arguments: [String]
    private let environment: [String: String]
    private var process: Process?
    private var input: FileHandle?
    private var waiting: [Int: CheckedContinuation<Data, Error>] = [:]
    private var complaint = "" // the end of what it wrote to its error output

    init(command: String, arguments: [String], environment: [String: String] = [:]) {
        self.command = command
        self.arguments = arguments
        self.environment = environment
    }

    private func start() throws {
        guard process == nil else { return }
        let process = Process()
        // Through your shell, so programs like npx are found where your Terminal finds them. The command and its
        // arguments are handed over as they are: the shell does not read them as shell code.
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-ilc", "exec \"$0\" \"$@\"", command] + arguments
        process.environment = ProcessInfo.processInfo.environment.merging(environment) { _, yours in yours }
        process.currentDirectoryURL = URL.homeDirectory
        let stdin = Pipe(), stdout = Pipe(), stderr = Pipe()
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = stderr
        _ = fcntl(stdin.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1) // writing to a stopped program must not end Bloub
        let (chunks, feed) = AsyncStream.makeStream(of: Data.self)
        stdout.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil; feed.finish() } else { feed.yield(data) }
        }
        stderr.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil; return }
            Task { await self?.heard(String(decoding: data, as: UTF8.self)) }
        }
        try process.run()
        self.process = process
        input = stdin.fileHandleForWriting
        Task { [weak self] in
            var buffer = Data()
            for await chunk in chunks {
                buffer += chunk
                while let end = buffer.firstIndex(of: 0x0a) {
                    let line = Data(buffer[buffer.startIndex..<end])
                    buffer = Data(buffer[buffer.index(after: end)...])
                    await self?.received(line)
                }
                if buffer.count > 2_000_000 { break } // not a protocol message
            }
            await self?.ended(process)
        }
    }

    private func heard(_ text: String) { complaint = String((complaint + text).suffix(600)) }

    private func received(_ line: Data) {
        guard let object = MCP.object(line) else { return } // anything else a program prints is ignored
        if object["method"] != nil {
            if object["id"] != nil { try? write(MCP.refusal(object)) }
        } else if let id = object["id"] as? Int {
            waiting.removeValue(forKey: id)?.resume(returning: line)
        }
    }

    private func ended(_ finished: Process) async {
        guard finished === process else { return }
        try? await Task.sleep(for: .milliseconds(100)) // let its last words arrive
        let said = complaint.trimmingCharacters(in: .whitespacesAndNewlines)
        let error = MCPError.failed("The program stopped." + (said.isEmpty ? "" : " It said: \(said)"))
        for continuation in waiting.values { continuation.resume(throwing: error) }
        waiting = [:]
        close()
    }

    private func write(_ message: Data) throws {
        guard let input else { throw MCPError.failed("The program is not running.") }
        try input.write(contentsOf: message + Data([0x0a]))
    }

    private func give(up id: Int, _ error: Error) {
        guard let continuation = waiting.removeValue(forKey: id) else { return }
        try? write(MCP.data(["jsonrpc": "2.0", "method": "notifications/cancelled", "params": ["requestId": id]]))
        continuation.resume(throwing: error)
    }

    func ask(_ message: Data, id: Int, headers: [String: String], wait: Duration) async throws -> MCPReply {
        try start()
        let timer = Task {
            try await Task.sleep(for: wait)
            self.give(up: id, MCPError.failed("The program did not answer in time."))
        }
        defer { timer.cancel() }
        let answer = try await withTaskCancellationHandler {
            try await self.exchange(message, id: id)
        } onCancel: {
            Task { await self.give(up: id, CancellationError()) }
        }
        return MCPReply(message: answer)
    }

    private func exchange(_ message: Data, id: Int) async throws -> Data {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data, Error>) in
            if Task.isCancelled { continuation.resume(throwing: CancellationError()); return }
            waiting[id] = continuation
            do { try write(message) } catch { waiting.removeValue(forKey: id)?.resume(throwing: error) }
        }
    }

    func tell(_ message: Data, headers: [String: String]) async throws { try write(message) }

    func close() {
        guard let process else { return }
        self.process = nil
        try? input?.close() // the polite way to stop it
        input = nil
        Task.detached {
            try? await Task.sleep(for: .seconds(2))
            if process.isRunning { process.terminate() }
            try? await Task.sleep(for: .seconds(2))
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        }
    }
}
