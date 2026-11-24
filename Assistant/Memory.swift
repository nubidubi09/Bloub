import Foundation
import SwiftUI
import os

/// One page of what Bloub knows about you, like a page in Ben-Brain: a topic ("dog", "school", "how-ben-likes-answers").
nonisolated struct MemoryPage: Codable, Equatable, Identifiable, Sendable {
    var slug: String
    var title: String
    var summary: String // one line, for the index
    var text: String
    var folder = "Unsorted"
    var updated = Date()
    var id: String { slug }
}

/// Bloub's brain: pages about you plus an index of one line per page, saved as Markdown files on this Mac
/// (Application Support/Assistant/Brain). Before each answer a cheap helper (Haiku) picks the pages that matter;
/// after it, the helper saves anything lasting it learned, on its own. Memory shows and deletes the pages.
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
        migrateLegacyPages()
        loadPages()
    }

    /// One line per page: what Claude gets with every question.
    var index: String { pages.map { "- \($0.slug) [\($0.folder)]: \($0.title) — \($0.summary)" }.joined(separator: "\n") }

    func page(_ slug: String) -> MemoryPage? { pages.first { $0.slug == slug } }

    func page(matching link: String) -> MemoryPage? {
        let target = link.trimmingCharacters(in: .whitespacesAndNewlines)
        return pages.first {
            $0.slug.caseInsensitiveCompare(target) == .orderedSame ||
                $0.title.caseInsensitiveCompare(target) == .orderedSame ||
                "\($0.folder)/\($0.slug)".caseInsensitiveCompare(target) == .orderedSame ||
                "\($0.folder)/\($0.title)".caseInsensitiveCompare(target) == .orderedSame
        }
    }

    func save(_ page: MemoryPage) {
        var page = page
        page.slug = Self.slug(page.slug)
        page.folder = Self.folderName(page.folder)
        guard !page.slug.isEmpty else { return }
        let previous = self.page(page.slug)
        let previousURL = previous.map(existingURL(for:))
        let destination = pageURL(for: page)
        do {
            try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(Self.markdown(page).utf8).write(to: destination, options: .atomic)
            if let previousURL, previousURL != destination, FileManager.default.fileExists(atPath: previousURL.path) {
                try FileManager.default.removeItem(at: previousURL)
            }
            let legacyURL = folder.appending(path: page.slug + ".md")
            if legacyURL != destination, FileManager.default.fileExists(atPath: legacyURL.path) {
                try FileManager.default.removeItem(at: legacyURL)
            }
        } catch {
            notchLog.error("saving a memory page failed: \(error.localizedDescription, privacy: .public)")
            return
        }
        pages.removeAll { $0.slug == page.slug }
        pages.insert(page, at: 0)
    }

    func delete(_ slug: String) {
        guard let page = page(slug) else { return }
        let urls = [existingURL(for: page), folder.appending(path: slug + ".md")]
        do {
            for url in Set(urls) where FileManager.default.fileExists(atPath: url.path) {
                try FileManager.default.removeItem(at: url)
            }
            pages.removeAll { $0.slug == slug }
        } catch {
            notchLog.error("deleting a memory page failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    func forgetAll() {
        for page in pages {
            delete(page.slug)
        }
    }

    // MARK: Using it

    /// What goes into Bloub's instructions for this question: the index, and the pages the helper picked.
    /// Empty while the brain is empty (then no helper call is made).
    func context(for question: String) async -> String {
        guard !pages.isEmpty else { return "" }
        let picked = await ask(Self.pickPrompt, "Memory index:\n\(index)\n\nThe user's new message:\n\(question)", schema: Self.pickSchema)
        let slugs = (picked?["pages"] as? [String]) ?? []
        let texts = slugs.compactMap { self.page($0) }
            .map { "## \($0.title)\n\($0.text)" }
            .joined(separator: "\n\n")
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
        let current = pages.map { "## \($0.folder)/\($0.slug)\n\($0.text)" }.joined(separator: "\n\n")
        let exchange = "User: \(question)\n\nBloub: \(answer.prefix(3000))"
        let result = await ask(Self.learnPrompt, "Memory index:\n\(index.isEmpty ? "(empty)" : index)\n\nCurrent pages:\n\(current.prefix(12000))\n\nLatest exchange:\n\(exchange)",
                               schema: Self.learnSchema)
        for update in (result?["updates"] as? [[String: Any]]) ?? [] {
            guard let slug = update["slug"] as? String, let title = update["title"] as? String,
                  let summary = update["summary"] as? String, let text = update["text"] as? String,
                  let folder = update["folder"] as? String else { continue }
            save(MemoryPage(slug: slug, title: title, summary: summary, text: text, folder: folder))
        }
    }

    /// One small Haiku request with a JSON answer that follows `schema`. Nil when it fails (memory is a bonus, never
    /// a reason for an answer to fail).
    private func ask(_ system: String, _ content: String, schema: [String: Any]) async -> [String: Any]? {
        guard let caller else { return nil }
        let body: [String: Any] = ["model": AIModel.haiku.rawValue, "max_tokens": 4000, "system": system,
                                   "messages": [["role": "user", "content": content]],
                                   "output_config": ["effort": "low", "format": ["type": "json_schema", "schema": schema]]]
        guard let data = try? JSONSerialization.data(withJSONObject: body), let answer = try? await caller(data, key(), nil),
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
        secrets. Return the pages to create or update: slug (lowercase-kebab-case), folder (a short name for a real \
        folder; reuse an existing folder from the index when it fits, otherwise create a useful one), title, a one-line \
        summary, and the page's full new text (keep what was there, add or correct facts). Use [[Page title]] to link \
        to another existing memory page when useful; do not invent links. Prefer updating an existing page over a new \
        one. Return an empty list when nothing lasting was learned.
        """

    static let pickSchema: [String: Any] = [
        "type": "object", "additionalProperties": false, "required": ["pages"],
        "properties": ["pages": ["type": "array", "items": ["type": "string"]]],
    ]

    static let learnSchema: [String: Any] = [
        "type": "object", "additionalProperties": false, "required": ["updates"],
        "properties": ["updates": ["type": "array", "items": [
            "type": "object", "additionalProperties": false, "required": ["slug", "folder", "title", "summary", "text"],
            "properties": ["slug": ["type": "string"], "folder": ["type": "string"], "title": ["type": "string"],
                           "summary": ["type": "string"], "text": ["type": "string"]],
        ]]],
    ]

    // MARK: Files

    /// lowercase-kebab-case, letters and digits only, so a page name is always a safe file name.
    static func slug(_ raw: String) -> String {
        let words = raw.lowercased().map { $0.isLetter || $0.isNumber ? String($0) : " " }.joined().split(separator: " ")
        return String(words.joined(separator: "-").prefix(60))
    }

    static func folderName(_ raw: String) -> String {
        let cleaned = raw.split(whereSeparator: \.isNewline).joined(separator: " ")
            .replacingOccurrences(of: "/", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "Unsorted" : String(cleaned.prefix(60))
    }

    static func markdown(_ page: MemoryPage) -> String {
        "---\ntitle: \(page.title)\nsummary: \(page.summary)\nfolder: \(folderName(page.folder))\nupdated: \(page.updated.ISO8601Format())\n---\n\(page.text)\n"
    }

    static func parse(_ file: String, slug: String, folder: String = "Unsorted") -> MemoryPage? {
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
                          folder: folderName(head["folder"] ?? folder),
                          updated: (try? Date(head["updated"] ?? "", strategy: .iso8601)) ?? .distantPast)
    }

    private func migrateLegacyPages() {
        let manager = FileManager.default
        guard manager.fileExists(atPath: folder.path) else { return }
        let files: [URL]
        do {
            files = try manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
                                                    options: [.skipsHiddenFiles])
        } catch {
            notchLog.error("listing memory pages for migration failed: \(error.localizedDescription, privacy: .public)")
            return
        }
        for source in files where source.pathExtension == "md" {
            do {
                let values = try source.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                guard values.isRegularFile == true, values.isSymbolicLink != true,
                      let page = Self.parse(try String(contentsOf: source, encoding: .utf8),
                                            slug: source.deletingPathExtension().lastPathComponent) else { continue }
                let directory = folderURL(for: page.folder)
                try manager.createDirectory(at: directory, withIntermediateDirectories: true)
                var name = page.slug
                var suffix = 2
                var destination = directory.appending(path: name + ".md")
                while manager.fileExists(atPath: destination.path) {
                    name = "\(page.slug)-\(suffix)"
                    suffix += 1
                    destination = directory.appending(path: name + ".md")
                }
                try manager.moveItem(at: source, to: destination)
            } catch {
                notchLog.error("migrating a memory page failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    private func loadPages() {
        let manager = FileManager.default
        guard manager.fileExists(atPath: folder.path),
              let enumerator = manager.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
                                                  options: [.skipsHiddenFiles]) else { return }
        let root = folder.standardizedFileURL
        while let url = enumerator.nextObject() as? URL {
            guard url.pathExtension == "md" else { continue }
            do {
                let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                guard values.isRegularFile == true, values.isSymbolicLink != true else { continue }
                let parent = url.deletingLastPathComponent().standardizedFileURL
                let fallbackFolder = parent == root || parent.lastPathComponent == Self.slug("Unsorted")
                    ? "Unsorted" : parent.lastPathComponent
                let contents = try String(contentsOf: url, encoding: .utf8)
                guard let page = Self.parse(contents, slug: url.deletingPathExtension().lastPathComponent,
                                            folder: fallbackFolder) else { continue }
                pages.append(page)
            } catch {
                notchLog.error("reading a memory page failed: \(error.localizedDescription, privacy: .public)")
            }
        }
        pages = Dictionary(grouping: pages, by: \.slug).compactMap { $0.value.max { $0.updated < $1.updated } }
            .sorted { $0.updated > $1.updated }
    }

    private func folderURL(for name: String) -> URL {
        let component = Self.slug(Self.folderName(name))
        return folder.appending(path: component.isEmpty ? "unsorted" : component, directoryHint: .isDirectory)
    }

    private func pageURL(for page: MemoryPage) -> URL {
        folderURL(for: page.folder).appending(path: page.slug + ".md")
    }

    private func existingURL(for page: MemoryPage) -> URL {
        let nested = pageURL(for: page)
        if FileManager.default.fileExists(atPath: nested.path) { return nested }
        return folder.appending(path: page.slug + ".md")
    }
}
