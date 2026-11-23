import Foundation
import SwiftUI

/// One change Bloub made to a file, with a copy of the file as it was before, so it can be undone.
nonisolated struct Change: Sendable, Equatable {
    enum Kind: Sendable { case created, changed, deleted }
    let path: String
    let kind: Kind
    let copy: URL? // the file before the change; nil when Bloub created it
}

/// The folder you picked for Code mode, and everything Bloub may do in it. Nothing outside it: every path is resolved
/// (symlinks included) and must stay inside. He can't touch `.git`, and he can't run programs.
nonisolated struct Workspace: Sendable {
    let root: URL
    let copies: URL // where the copies for undo are kept

    init(root: URL, copies: URL = URL.applicationSupportDirectory.appending(path: "Assistant/Undo/\(UUID().uuidString)")) {
        self.root = root.standardizedFileURL.resolvingSymlinksInPath()
        self.copies = copies
    }

    enum Problem: Error, CustomStringConvertible, Equatable {
        case outside(String), protected(String), missing(String), isFolder(String), notText(String), tooBig(String)
        case notOnce(String, Int)

        var description: String { // what Claude reads when a tool fails, so he can correct himself
            switch self {
            case .outside(let p): "\(p) is outside the project folder. Only paths inside it are allowed."
            case .protected(let p): "\(p) is inside .git, which Bloub may not change."
            case .missing(let p): "\(p) doesn't exist."
            case .isFolder(let p): "\(p) is a folder, not a file."
            case .notText(let p): "\(p) isn't a text file."
            case .tooBig(let p): "\(p) is too big to read (over 300 KB)."
            case .notOnce(let p, let n): "The old text appears \(n) times in \(p); it must appear exactly once. Include more of the surrounding text."
            }
        }
    }

    /// A path inside the folder, with every symlink followed. Anything that ends up outside is refused.
    func resolve(_ path: String) throws -> URL {
        let raw = path.isEmpty ? "." : path
        let url = (raw.hasPrefix("/") ? URL(fileURLWithPath: raw) : root.appending(path: raw)).standardizedFileURL
        // The parent is resolved on its own, so a new file inside a symlinked folder is caught too.
        let real = url.deletingLastPathComponent().resolvingSymlinksInPath().appending(path: url.lastPathComponent)
            .resolvingSymlinksInPath()
        guard real.path == root.path || real.path.hasPrefix(root.path + "/") else { throw Problem.outside(path) }
        return real
    }

    private func writable(_ path: String) throws -> URL {
        let url = try resolve(path)
        guard !url.path.dropFirst(root.path.count).split(separator: "/").contains(".git") else { throw Problem.protected(path) }
        if isFolder(url) { throw Problem.isFolder(path) }
        return url
    }

    private func isFolder(_ url: URL) -> Bool {
        var folder: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &folder) && folder.boolValue
    }

    func list(_ path: String) throws -> String {
        let url = try resolve(path)
        guard isFolder(url) else { throw FileManager.default.fileExists(atPath: url.path) ? Problem.isFolder(path) : Problem.missing(path) }
        let names = try FileManager.default.contentsOfDirectory(atPath: url.path).sorted()
        let shown = names.prefix(300).map { isFolder(url.appending(path: $0)) ? $0 + "/" : $0 }
        return shown.isEmpty ? "(empty)" : shown.joined(separator: "\n") + (names.count > 300 ? "\n… and \(names.count - 300) more" : "")
    }

    func read(_ path: String) throws -> String {
        let url = try resolve(path)
        guard FileManager.default.fileExists(atPath: url.path) else { throw Problem.missing(path) }
        if isFolder(url) { throw Problem.isFolder(path) }
        let size = (try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
        guard size <= 300_000 else { throw Problem.tooBig(path) }
        guard let text = String(data: try Data(contentsOf: url), encoding: .utf8) else { throw Problem.notText(path) }
        return text
    }

    func write(_ path: String, _ content: String) throws -> Change {
        let url = try writable(path)
        let copy = try keep(url)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(content.utf8).write(to: url, options: .atomic)
        return Change(path: path, kind: copy == nil ? .created : .changed, copy: copy)
    }

    func edit(_ path: String, old: String, new: String) throws -> Change {
        let url = try writable(path)
        let text = try read(path)
        let count = old.isEmpty ? 0 : text.components(separatedBy: old).count - 1
        guard count == 1 else { throw Problem.notOnce(path, count) }
        let copy = try keep(url)
        try Data(text.replacingOccurrences(of: old, with: new).utf8).write(to: url, options: .atomic)
        return Change(path: path, kind: .changed, copy: copy)
    }

    func delete(_ path: String) throws -> Change {
        let url = try writable(path)
        guard FileManager.default.fileExists(atPath: url.path) else { throw Problem.missing(path) }
        let copy = try keep(url)
        try FileManager.default.removeItem(at: url)
        return Change(path: path, kind: .deleted, copy: copy)
    }

    /// Puts the file back as it was before the change.
    func undo(_ change: Change) throws {
        let url = try writable(change.path)
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
        if let copy = change.copy {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: copy, to: url)
        }
    }

    /// A copy of the file as it is now, before Bloub changes it. Nil when there is no file yet.
    private func keep(_ url: URL) throws -> URL? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        try FileManager.default.createDirectory(at: copies, withIntermediateDirectories: true)
        let copy = copies.appending(path: UUID().uuidString)
        try FileManager.default.copyItem(at: url, to: copy)
        return copy
    }
}

/// One task in Code mode: you and Bloub talking, and what he does in the folder. The loop: Claude answers, maybe asks
/// to use tools; the app does them (asking you first where your rule says so) and sends the results back; until
/// Claude gives his final answer. Claude's own blocks (his hidden thinking included) are sent back exactly as they came.
@Observable final class CodeTask {
    struct Action: Equatable {
        enum State: Equatable { case asking, done, undone, refused(String), failed(String) }
        let words: String // "Change hello.txt"
        let path: String
        var state: State
        var change: Change?
    }

    struct Entry: Identifiable {
        enum Kind { case you(String), bloub(String), notice(String), action(Action) }
        let id = UUID()
        var kind: Kind
    }

    /// Sends one request body to Claude and returns the answer; tests pass a stand-in.
    typealias Caller = @Sendable (_ body: Data, _ key: String) async throws -> Data

    let workspace: Workspace
    let mode: ApprovalMode
    private(set) var entries: [Entry] = []
    private(set) var working = false
    private(set) var planWaiting = false // plan first: Bloub showed his plan and waits for your OK
    private(set) var planApproved = false
    private(set) var cost = 0.0
    private var messages: [[String: Any]] = []
    private var waiting: [UUID: CheckedContinuation<Bool, Never>] = [:]
    private let caller: Caller
    private let model: AIModel
    private let key: String

    init(workspace: Workspace, mode: ApprovalMode, model: AIModel, key: String, caller: @escaping Caller = Claude.call) {
        self.workspace = workspace
        self.mode = mode
        self.model = model
        self.key = key
        self.caller = caller
    }

    var system: String {
        """
        You are Bloub in Code mode, working in the folder "\(workspace.root.lastPathComponent)" that the user picked. \
        Use the tools to look at and change files; paths are relative to that folder. You can't run programs or reach \
        anything outside the folder. Make the smallest change that does the job, and say in one or two sentences what \
        you changed. Every change can be undone by the user. Before deleting a file, say why. \
        \(mode == .plan && !planApproved ? "Plan first: you may read files, but before changing anything reply with a short numbered plan and wait for the user's OK." : "")
        """
    }

    func send(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !working else { return }
        entries.append(Entry(kind: .you(text)))
        messages.append(["role": "user", "content": text])
        working = true
        planWaiting = false
        Task {
            await run()
            working = false
        }
    }

    /// Plan first: you said yes to the plan; from now on Bloub may change files (deleting still asks).
    func approvePlan() {
        planApproved = true
        send("Your plan is approved. Go ahead.")
    }

    /// Your answer to "May Bloub do this?"
    func answer(_ id: UUID, yes: Bool) {
        waiting.removeValue(forKey: id)?.resume(returning: yes)
    }

    func undo(_ id: UUID) {
        guard let i = entries.firstIndex(where: { $0.id == id }), case .action(var action) = entries[i].kind,
              let change = action.change, action.state == .done else { return }
        do {
            try workspace.undo(change)
            action.state = .undone
        } catch {
            action.state = .failed("Couldn't undo: \(error.localizedDescription)")
        }
        entries[i].kind = .action(action)
    }

    private func run() async {
        do {
            for _ in 0..<40 { // a safety stop, not a plan: a task rarely needs this many rounds
                let (content, stop) = try await ask()
                messages.append(["role": "assistant", "content": content]) // exactly as it came
                for block in content where block["type"] as? String == "text" {
                    if let text = block["text"] as? String, !text.isEmpty { entries.append(Entry(kind: .bloub(text))) }
                }
                if stop == "refusal" {
                    entries.append(Entry(kind: .notice("Claude declined this task.")))
                    return
                }
                let uses = content.filter { $0["type"] as? String == "tool_use" }
                if uses.isEmpty {
                    if mode == .plan && !planApproved { planWaiting = true }
                    if stop == "max_tokens" { entries.append(Entry(kind: .notice("Bloub's answer got too long and was cut off."))) }
                    return
                }
                var results: [[String: Any]] = []
                for use in uses { results.append(await perform(use)) }
                messages.append(["role": "user", "content": results])
            }
            entries.append(Entry(kind: .notice("Bloub stopped after 40 rounds. Tell him to go on if the task isn't done.")))
        } catch {
            entries.append(Entry(kind: .notice((error as? Claude.Failure ?? .network).message)))
        }
    }

    private func ask() async throws -> (content: [[String: Any]], stop: String?) {
        var body: [String: Any] = ["model": model.rawValue, "max_tokens": 16000, "system": system, "tools": Self.tools,
                                   "messages": messages, "output_config": ["effort": "high"]] // code work gains from more thought
        if model != .haiku { body["fallbacks"] = "default" }
        let answer = try await caller(try JSONSerialization.data(withJSONObject: body), key)
        guard let json = try JSONSerialization.jsonObject(with: answer) as? [String: Any],
              let content = json["content"] as? [[String: Any]] else { throw Claude.Failure.other("Claude's answer couldn't be read.") }
        if let usage = json["usage"] as? [String: Any] {
            cost += Double(usage["input_tokens"] as? Int ?? 0) * model.price.input / 1_000_000
                + Double(usage["output_tokens"] as? Int ?? 0) * model.price.output / 1_000_000
        }
        return (content, json["stop_reason"] as? String)
    }

    /// Does one tool Claude asked for and returns its result block.
    private func perform(_ use: [String: Any]) async -> [String: Any] {
        let id = use["id"] as? String ?? ""
        let name = use["name"] as? String ?? ""
        let input = use["input"] as? [String: Any] ?? [:]
        let path = input["path"] as? String ?? ""
        func result(_ text: String, error: Bool = false) -> [String: Any] {
            ["type": "tool_result", "tool_use_id": id, "content": text, "is_error": error]
        }
        switch name {
        case "list_files":
            do { return result(try workspace.list(path)) } catch { return result("\(error)", error: true) }
        case "read_file":
            do { return result(try workspace.read(path)) } catch { return result("\(error)", error: true) }
        case "write_file", "edit_file", "delete_file":
            let words = ["write_file": "Write", "edit_file": "Change", "delete_file": "Delete"][name]! + " " + path
            let entry = Entry(kind: .action(Action(words: words, path: path, state: .asking)))
            entries.append(entry)
            if mode == .plan && !planApproved {
                set(entry.id, .refused("waiting for your OK on the plan"))
                return result("Not allowed yet: show your plan and wait for the user's OK.", error: true)
            }
            if name == "delete_file" || mode == .ask { // deleting always asks
                let yes = await withCheckedContinuation { waiting[entry.id] = $0 }
                guard yes else {
                    set(entry.id, .refused("you said no"))
                    return result("The user said no to this change. Don't try it again unless they ask.", error: true)
                }
            }
            do {
                let change = switch name {
                case "write_file": try workspace.write(path, input["content"] as? String ?? "")
                case "edit_file": try workspace.edit(path, old: input["old_text"] as? String ?? "", new: input["new_text"] as? String ?? "")
                default: try workspace.delete(path)
                }
                set(entry.id, .done, change: change)
                return result("Done.")
            } catch {
                set(entry.id, .failed("\(error)"))
                return result("\(error)", error: true)
            }
        default:
            return result("There is no tool called \(name).", error: true)
        }
    }

    private func set(_ id: UUID, _ state: Action.State, change: Change? = nil) {
        guard let i = entries.firstIndex(where: { $0.id == id }), case .action(var action) = entries[i].kind else { return }
        action.state = state
        action.change = change ?? action.change
        entries[i].kind = .action(action)
    }

    static let tools: [[String: Any]] = [
        tool("list_files", "List what is in a folder of the project. Use \".\" for the project folder itself.", ["path"]),
        tool("read_file", "Read a text file of the project.", ["path"]),
        tool("write_file", "Create a file, or replace a file's whole content.", ["path", "content"]),
        tool("edit_file", "Replace one exact piece of text in a file. old_text must appear exactly once in the file.",
             ["path", "old_text", "new_text"]),
        tool("delete_file", "Delete a file. The user is always asked first.", ["path"]),
    ]

    private static func tool(_ name: String, _ description: String, _ fields: [String]) -> [String: Any] {
        ["name": name, "description": description, "strict": true,
         "input_schema": ["type": "object", "required": fields, "additionalProperties": false,
                          "properties": Dictionary(uniqueKeysWithValues: fields.map { ($0, ["type": "string"]) })]]
    }
}

#if DEBUG
/// A stand-in Claude for tests and the self-test: answers with the next scripted list of blocks; asks for a tool when
/// the list has one. Never calls the real API.
nonisolated final class ScriptedClaude: @unchecked Sendable {
    private let lock = NSLock()
    private var answers: [[[String: Any]]]
    private(set) var bodies: [[String: Any]] = [] // every request the app sent, for the tests to inspect

    init(_ answers: [[[String: Any]]]) { self.answers = answers }

    var sent: [[String: Any]] { lock.withLock { bodies } }

    func call(_ body: Data, _ key: String) async throws -> Data {
        let content: [[String: Any]] = lock.withLock {
            bodies.append((try? JSONSerialization.jsonObject(with: body) as? [String: Any]) ?? [:])
            return answers.isEmpty ? [["type": "text", "text": "Done."]] : answers.removeFirst()
        }
        let stop = content.contains { $0["type"] as? String == "tool_use" } ? "tool_use" : "end_turn"
        return try JSONSerialization.data(withJSONObject: ["content": content, "stop_reason": stop,
                                                           "usage": ["input_tokens": 1000, "output_tokens": 100]])
    }
}
#endif
