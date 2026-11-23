import Foundation
import SwiftUI
import os

/// One page of what Bloub knows about you, like a page in Ben-Brain: a topic ("dog", "school", "how-ben-likes-answers").
nonisolated struct MemoryPage: Codable, Equatable, Identifiable, Sendable {
    var slug: String
    var title: String
    var summary: String // one line, for the index
    var text: String
    var updated = Date()
    var id: String { slug }
}

/// Bloub's brain: pages about you plus an index of one line per page, saved as Markdown files on this Mac
/// (Application Support/Assistant/Brain). Before each answer a cheap helper (Haiku) picks the pages that matter;
/// after it, the helper saves anything lasting it learned, on its own. Settings → Memory shows and deletes the pages.
@Observable final class Brain {
    static let shared = Brain(folder: isTestRun ? URL(fileURLWithPath: NSTemporaryDirectory()).appending(path: "test-brain-\(UUID().uuidString)")
                                                 : URL.applicationSupportDirectory.appending(path: "Assistant/Brain"),
                              caller: isTestRun ? nil : Claude.call) // test runs: no memory, no real calls
    private(set) var pages: [MemoryPage] = [] // newest first
    let folder: URL
    private let caller: CodeTask.Caller?
    private let key: () -> String

    init(folder: URL, caller: CodeTask.Caller?, key: @autoclosure @escaping () -> String = SettingsStore.shared.key) {
        self.folder = folder
        self.caller = caller
        self.key = key
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        pages = files.filter { $0.pathExtension == "md" }.compactMap { Self.parse((try? String(contentsOf: $0, encoding: .utf8)) ?? "", slug: $0.deletingPathExtension().lastPathComponent) }
            .sorted { $0.updated > $1.updated }
    }

    /// One line per page: what Claude gets with every question.
    var index: String { pages.map { "- \($0.slug): \($0.title) — \($0.summary)" }.joined(separator: "\n") }

    func page(_ slug: String) -> MemoryPage? { pages.first { $0.slug == slug } }

    func save(_ page: MemoryPage) {
        var page = page
        page.slug = Self.slug(page.slug)
        guard !page.slug.isEmpty else { return }
        pages.removeAll { $0.slug == page.slug }
        pages.insert(page, at: 0)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(Self.markdown(page).utf8).write(to: folder.appending(path: page.slug + ".md"), options: .atomic)
        } catch {
            notchLog.error("saving a memory page failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    func delete(_ slug: String) {
        pages.removeAll { $0.slug == slug }
        try? FileManager.default.removeItem(at: folder.appending(path: slug + ".md"))
    }

    func forgetAll() {
        pages.forEach { try? FileManager.default.removeItem(at: folder.appending(path: $0.slug + ".md")) }
        pages = []
    }

    // MARK: Using it

    /// What goes into Bloub's instructions for this question: the index, and the pages the helper picked.
    /// Empty while the brain is empty (then no helper call is made).
    func context(for question: String) async -> String {
        guard !pages.isEmpty else { return "" }
        let picked = await ask(Self.pickPrompt, "Memory index:\n\(index)\n\nThe user's new message:\n\(question)", schema: Self.pickSchema)
        let slugs = (picked?["pages"] as? [String]) ?? []
        let texts = slugs.compactMap(page).map { "## \($0.title)\n\($0.text)" }.joined(separator: "\n\n")
        return """


        What you remember about the user from earlier conversations (your own memory; use it naturally, \
        never recite it, and say so if it seems out of date):
        \(index)
        \(texts.isEmpty ? "" : "\n" + texts)
        """
    }

    /// After an answer: saves whatever lasting it learned about you. Runs quietly; nothing changes when nothing new.
    func learn(question: String, answer: String) async {
        guard caller != nil else { return }
        let current = pages.map { "## \($0.slug)\n\($0.text)" }.joined(separator: "\n\n")
        let exchange = "User: \(question)\n\nBloub: \(answer.prefix(3000))"
        let result = await ask(Self.learnPrompt, "Memory index:\n\(index.isEmpty ? "(empty)" : index)\n\nCurrent pages:\n\(current.prefix(12000))\n\nLatest exchange:\n\(exchange)",
                               schema: Self.learnSchema)
        for update in (result?["updates"] as? [[String: Any]]) ?? [] {
            guard let slug = update["slug"] as? String, let title = update["title"] as? String,
                  let summary = update["summary"] as? String, let text = update["text"] as? String else { continue }
            save(MemoryPage(slug: slug, title: title, summary: summary, text: text))
        }
    }

    /// One small Haiku request with a JSON answer that follows `schema`. Nil when it fails (memory is a bonus, never
    /// a reason for an answer to fail).
    private func ask(_ system: String, _ content: String, schema: [String: Any]) async -> [String: Any]? {
        guard let caller else { return nil }
        let body: [String: Any] = ["model": AIModel.haiku.rawValue, "max_tokens": 4000, "system": system,
                                   "messages": [["role": "user", "content": content]],
                                   "output_config": ["effort": "low", "format": ["type": "json_schema", "schema": schema]]]
        guard let data = try? JSONSerialization.data(withJSONObject: body), let answer = try? await caller(data, key()),
              let json = try? JSONSerialization.jsonObject(with: answer) as? [String: Any],
              json["stop_reason"] as? String != "refusal",
              let text = (json["content"] as? [[String: Any]])?.first(where: { $0["type"] as? String == "text" })?["text"] as? String
        else { return nil }
        return (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any]
    }

    // MARK: The helper's instructions

    static let pickPrompt = """
        You help Bloub, a personal assistant, remember the user. Given the index of Bloub's memory pages and the \
        user's new message, return the slugs of the pages that could help answer it (at most 5). Return an empty list \
        when none do.
        """

    static let learnPrompt = """
        You keep the memory of Bloub, a personal assistant, about its user. From the latest exchange, keep only lasting \
        facts about the user: who they are, people and pets in their life, projects, goals, likes, how they want answers. \
        Not one-off requests, not what Bloub said, never passwords, keys, card or bank numbers, health details or other \
        secrets. Return the pages to create or update: slug (lowercase-kebab-case), title, a one-line summary, and the \
        page's full new text (keep what was there, add or correct facts). Prefer updating an existing page over a new \
        one. Return an empty list when nothing lasting was learned.
        """

    static let pickSchema: [String: Any] = [
        "type": "object", "additionalProperties": false, "required": ["pages"],
        "properties": ["pages": ["type": "array", "items": ["type": "string"]]],
    ]

    static let learnSchema: [String: Any] = [
        "type": "object", "additionalProperties": false, "required": ["updates"],
        "properties": ["updates": ["type": "array", "items": [
            "type": "object", "additionalProperties": false, "required": ["slug", "title", "summary", "text"],
            "properties": ["slug": ["type": "string"], "title": ["type": "string"], "summary": ["type": "string"], "text": ["type": "string"]],
        ]]],
    ]

    // MARK: Files

    /// lowercase-kebab-case, letters and digits only, so a page name is always a safe file name.
    static func slug(_ raw: String) -> String {
        let words = raw.lowercased().map { $0.isLetter || $0.isNumber ? String($0) : " " }.joined().split(separator: " ")
        return String(words.joined(separator: "-").prefix(60))
    }

    static func markdown(_ page: MemoryPage) -> String {
        "---\ntitle: \(page.title)\nsummary: \(page.summary)\nupdated: \(page.updated.ISO8601Format())\n---\n\(page.text)\n"
    }

    static func parse(_ file: String, slug: String) -> MemoryPage? {
        let parts = file.components(separatedBy: "\n---\n")
        guard file.hasPrefix("---\n"), parts.count >= 2 else { return nil }
        var head: [String: String] = [:]
        for line in parts[0].dropFirst(4).split(separator: "\n") {
            if let colon = line.firstIndex(of: ":") {
                head[String(line[..<colon])] = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            }
        }
        let text = parts.dropFirst().joined(separator: "\n---\n").trimmingCharacters(in: .newlines)
        return MemoryPage(slug: slug, title: head["title"] ?? slug, summary: head["summary"] ?? "", text: text,
                          updated: (try? Date(head["updated"] ?? "", strategy: .iso8601)) ?? .distantPast)
    }
}
