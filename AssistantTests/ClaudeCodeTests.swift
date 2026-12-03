import Foundation
import Testing
@testable import Assistant

/// Your Claude plan through Claude Code (Ben, 3 Dec), with a stand-in for the program: never the real one.
@Suite(.serialized) @MainActor struct ClaudeCodeTests {
    private final class Seen: @unchecked Sendable { var arguments: [String] = []; var input = Data() }

    private func fake(_ lines: [String]) -> Seen {
        let seen = Seen()
        ClaudeCode.run = { arguments, input in
            seen.arguments = arguments
            seen.input = input
            return AsyncThrowingStream { out in lines.forEach { out.yield($0) }; out.finish() }
        }
        return seen
    }

    private let delta = { (text: String) in #"{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"\#(text)"}}}"# }
    private let whole = #"{"type":"assistant","message":{"content":[{"type":"text","text":"Hi there friend"}]}}"#
    private let done = #"{"type":"result","is_error":false,"usage":{"input_tokens":10,"cache_read_input_tokens":5,"output_tokens":3}}"#

    @Test func chatStreamsThroughClaudeCodeWithEverythingOfYoursSwitchedOff() async throws {
        let seen = fake([delta("Hi "), delta("there friend"), whole, done])
        var text = "", usage: (Int, Int)?
        let model = try #require(AIModel(rawValue: "claudeCode:sonnet"))
        for try await event in AI.stream(model: model, system: "You are Bloub.", turns: [
            Claude.Turn(role: "user", content: "Hello"), Claude.Turn(role: "assistant", content: "Hey!"),
            Claude.Turn(role: "user", content: "What is this?", images: [Data([1, 2, 3])]),
        ], key: "") {
            if case .text(let piece) = event { text += piece }
            if case .usage(let input, let output) = event { usage = (input, output) }
        }
        #expect(text == "Hi there friend") // the pieces, not the whole message again
        #expect(usage.map { $0 == 15 && $1 == 3 } == true)
        for flag in ["--safe-mode", "--no-session-persistence", "stream-json"] { #expect(seen.arguments.contains(flag)) }
        #expect(seen.arguments.firstIndex(of: "--tools").map { seen.arguments[$0 + 1] } == "") // none of its tools
        #expect(seen.arguments.firstIndex(of: "--model").map { seen.arguments[$0 + 1] } == "sonnet")
        let sent = String(decoding: seen.input, as: UTF8.self)
        #expect(sent.contains("User: Hello") && sent.contains("You (Bloub): Hey!") && sent.contains("\"image\"") && sent.contains("What is this?"))
    }

    @Test func notLoggedInSaysHowToLogIn() async {
        _ = fake([#"{"type":"result","is_error":true,"result":"Not logged in · Please run /login"}"#])
        await #expect(throws: Claude.Failure.other(ClaudeCode.loginHelp)) {
            for try await _ in ClaudeCode.stream(model: AIModel.plan[0], system: "", turns: [Claude.Turn(role: "user", content: "Hi")]) {}
        }
    }

    @Test func helpersGetAClaudeShapedAnswerButToolsAreRefused() async throws {
        _ = fake([delta(#"Sure: {\"pages\":[]}"#), done])
        let body: [String: Any] = ["model": "claudeCode:haiku", "system": "Pick pages.", "messages": [["role": "user", "content": "q"]],
                                   "output_config": ["format": ["type": "json_schema", "schema": ["type": "object"]]]]
        let data = try await AI.call(body: JSONSerialization.data(withJSONObject: body), key: "")
        let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(((json["content"] as? [[String: Any]])?.first?["text"] as? String) == #"{"pages":[]}"#)
        var withTools = body
        withTools["tools"] = [["name": "write_file"]]
        await #expect(throws: Claude.Failure.self) { try await AI.call(body: JSONSerialization.data(withJSONObject: withTools), key: "") }
    }

    @Test func codeModeDoesNotOfferYourPlan() {
        let task = CodeTask(workspace: Workspace(root: FileManager.default.temporaryDirectory), mode: .ask, model: .sonnet, key: "k", caller: { _, _, _ in Data() })
        #expect(task.modelChoices.allSatisfy { $0.provider != .claudeCode })
        #expect(AIModel.plan.map(\.name) == ["Sonnet · your plan", "Opus · your plan", "Haiku · your plan"])
    }

    // MARK: Code mode on your plan: Claude Code does the work, Bloub asks for you

    private final class Drove: @unchecked Sendable { var arguments: [[String]] = []; var folder: URL?; var written: [String] = [] }

    private func driving(_ lines: [String]) -> Drove {
        let drove = Drove()
        ClaudeCode.start = { arguments, folder in
            drove.arguments.append(arguments)
            drove.folder = folder
            return ClaudeCode.Drive(lines: AsyncThrowingStream { out in lines.forEach { out.yield($0) }; out.finish() },
                                    write: { drove.written.append(String(decoding: $0, as: UTF8.self)) }, close: {})
        }
        return drove
    }

    private let writeUse = #"{"type":"assistant","message":{"content":[{"type":"tool_use","id":"tu1","name":"Write","input":{"file_path":"ROOT/notes.md","content":"hi"}}]}}"#
    private let writeAsk = #"{"type":"control_request","request_id":"r1","request":{"subtype":"can_use_tool","tool_name":"Write","tool_use_id":"tu1","input":{"file_path":"ROOT/notes.md","content":"hi"}}}"#
    private let finished = [#"{"type":"assistant","message":{"content":[{"type":"text","text":"Wrote notes.md."}]}}"#, #"{"type":"result","is_error":false}"#]

    private func task(_ mode: ApprovalMode, root: URL) -> CodeTask {
        CodeTask(workspace: Workspace(root: root), mode: mode, model: AIModel.plan[0], key: "", caller: { _, _, _ in Data() })
    }
    private func waitUntil(_ done: () -> Bool) async { for _ in 0..<300 where !done() { try? await Task.sleep(for: .milliseconds(10)) } }

    @Test func automaticOnYourPlanLetsTheSafetyCheckApprove() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "plan-\(UUID())")
        let drove = driving([writeUse.replacingOccurrences(of: "ROOT", with: root.path), writeAsk.replacingOccurrences(of: "ROOT", with: root.path)] + finished)
        let code = task(.auto, root: root)
        code.judge = { _ in nil }
        code.send("make notes")
        await waitUntil { !code.working }
        #expect(drove.folder == root && drove.arguments[0].contains("--permission-prompt-tool") && !drove.arguments[0].contains("--permission-mode"))
        #expect(drove.written.contains { $0.contains("\"behavior\":\"allow\"") && $0.contains("r1") })
        let lines = code.entries.compactMap { if case .action(let a) = $0.kind { a } else { nil } }
        #expect(lines.map(\.words) == ["Write notes.md"] && lines[0].state == .done)
        #expect(code.entries.contains { if case .bloub("Wrote notes.md.") = $0.kind { true } else { false } })
    }

    @Test func automaticOnYourPlanAsksWhenRiskyAndYourNoIsPassedOn() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "plan-\(UUID())")
        let drove = driving([writeUse.replacingOccurrences(of: "ROOT", with: root.path), writeAsk.replacingOccurrences(of: "ROOT", with: root.path)] + finished)
        let code = task(.auto, root: root)
        code.judge = { _ in "risky" }
        code.send("make notes")
        await waitUntil { code.entries.contains { if case .action(let a) = $0.kind { a.state == .asking } else { false } } }
        let asking = try #require(code.entries.first { if case .action = $0.kind { true } else { false } })
        code.answer(asking.id, yes: false)
        await waitUntil { !code.working }
        #expect(drove.written.contains { $0.contains("\"behavior\":\"deny\"") })
        #expect(code.entries.contains { if case .action(let a) = $0.kind { a.state == .refused("you said no") } else { false } })
    }

    @Test func turboOnYourPlanBypassesAndTheNextMessageCarriesOn() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "plan-\(UUID())")
        let drove = driving(finished)
        let code = task(.turbo, root: root)
        code.send("go")
        await waitUntil { !code.working }
        code.send("and more")
        await waitUntil { drove.arguments.count == 2 && !code.working }
        #expect(drove.arguments[0].contains("bypassPermissions"))
        let session = try #require(drove.arguments[0].firstIndex(of: "--session-id").map { drove.arguments[0][$0 + 1] })
        #expect(drove.arguments[1].firstIndex(of: "--resume").map { drove.arguments[1][$0 + 1] } == session)
    }

    // MARK: His own plan as a checklist (Ben, 3 Dec)

    @Test func claudeCodesToDoListBecomesOneChecklistThatUpdates() async throws {
        let todo = { (a: String, b: String) in #"{"type":"assistant","message":{"content":[{"type":"tool_use","id":"t\#(a)\#(b)","name":"TodoWrite","input":{"todos":[{"content":"Read the page","status":"\#(a)"},{"content":"Fix the typo","status":"\#(b)"}]}}]}}"# }
        _ = driving([todo("in_progress", "pending"), todo("completed", "in_progress")] + finished)
        let code = task(.turbo, root: FileManager.default.temporaryDirectory)
        code.send("fix it")
        await waitUntil { !code.working }
        let plans = code.entries.compactMap { if case .plan(let steps) = $0.kind { steps } else { nil } }
        #expect(plans.count == 1) // one card, updated
        #expect(plans.first?.map(\.state) == [.done, .working] && plans.first?.map(\.text) == ["Read the page", "Fix the typo"])
    }

    @Test func withAKeyHeKeepsHisPlanWithItsOwnTool() async throws {
        let claude = ScriptedClaude([[["type": "tool_use", "id": "p1", "name": "update_plan", "input": ["steps": [["text": "Look", "status": "done"], ["text": "Write", "status": "working"], ["text": "Check", "status": "pending"]]]]],
                                     [["type": "text", "text": "Done."]]])
        let code = CodeTask(workspace: Workspace(root: FileManager.default.temporaryDirectory), mode: .auto, model: .sonnet, key: "k", caller: claude.call)
        code.send("do it")
        await waitUntil { !code.working && claude.sent.count == 2 }
        let plan = code.entries.compactMap { if case .plan(let steps) = $0.kind { steps } else { nil } }.first
        #expect(plan?.map(\.state) == [.done, .working, .pending])
        let tools = String(describing: claude.sent.first?["tools"] as Any)
        #expect(tools.contains("update_plan"))
    }
}
