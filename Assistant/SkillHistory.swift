import Foundation

/// One step in a skill's life (H4, Ben 25 Nov): how a version came to be.
nonisolated struct SkillRevision: Codable, Equatable, Identifiable, Sendable {
    enum Actor: String, Codable, Sendable {
        case original // the skill as it was before Bloub first changed it (written by you, or from GitHub)
        case learned  // Bloub proposed it, you said yes
        case rollback // you went back to an older version
    }
    var version: Int
    var date: Date
    var actor: Actor
    var reason: String
    var source: MemorySource? // the chat or session that taught it
    var id: Int { version }
}

/// Every change to a skill keeps the old text: `<skill>/history/vN.md` for each version that was replaced, and
/// `<skill>/history.json` saying how each version came to be. Rolling back never deletes anything: it writes the old
/// text as a new version.
extension SkillStore {
    private func dir(_ name: String) -> URL { folder.appending(path: name) }
    private func historyFile(_ name: String) -> URL { dir(name).appending(path: "history.json") }
    private func archive(_ name: String, _ version: Int) -> URL { dir(name).appending(path: "history/v\(version).md") }

    /// The whole SKILL.md as it is on disk now.
    func rawText(of name: String) -> String? { try? String(contentsOf: dir(name).appending(path: "SKILL.md"), encoding: .utf8) }

    /// Oldest first; the last one is the current version. Empty for a skill nobody has changed.
    func revisions(of name: String) -> [SkillRevision] {
        guard let data = try? Data(contentsOf: historyFile(name)) else { return [] }
        return (try? Self.decoder.decode([SkillRevision].self, from: data)) ?? []
    }

    /// The text of one version: the current one, or an archived one.
    func text(of name: String, version: Int) -> String? {
        if skills.first(where: { $0.name == name })?.version == version { return rawText(of: name) }
        return try? String(contentsOf: archive(name, version), encoding: .utf8)
    }

    /// Bloub made it (you said yes): a brand new skill at version 1. False when the name is taken or nothing was written.
    @discardableResult func create(document: String, reason: String, source: MemorySource?, date: Date = .now) -> Bool {
        guard let skill = Skill.parse(document, folderName: ""), !skills.contains(where: { $0.name == skill.name }),
              !SlashCommand.allNames.contains(skill.name) else { return false }
        do {
            try FileManager.default.createDirectory(at: dir(skill.name), withIntermediateDirectories: true)
            if let projectRoot { try projectRoot.path.write(to: folder.appending(path: ".project-root"), atomically: true, encoding: .utf8) }
            try Self.withVersion(document, 1).write(to: dir(skill.name).appending(path: "SKILL.md"), atomically: true, encoding: .utf8)
            try log([SkillRevision(version: 1, date: date, actor: .learned, reason: reason, source: source)], for: skill.name)
        } catch { return false }
        reload()
        return true
    }

    /// A changed version of a skill: the current text is kept first, then the new one is written as the next version.
    @discardableResult func update(_ name: String, document: String, reason: String, source: MemorySource?,
                                   actor: SkillRevision.Actor = .learned, date: Date = .now) -> Bool {
        guard let current = skills.first(where: { $0.name == name }), let old = rawText(of: name),
              let new = Skill.parse(document, folderName: name), new.name == name else { return false }
        let next = current.version + 1
        do {
            var log = revisions(of: name)
            if log.isEmpty { // the first change: the version before it is "the original"
                log = [SkillRevision(version: current.version, date: date, actor: .original, reason: "As it was before Bloub's first change", source: nil)]
            }
            try FileManager.default.createDirectory(at: archive(name, current.version).deletingLastPathComponent(), withIntermediateDirectories: true)
            try old.write(to: archive(name, current.version), atomically: true, encoding: .utf8)
            try Self.withVersion(document, next).write(to: dir(name).appending(path: "SKILL.md"), atomically: true, encoding: .utf8)
            try self.log(log + [SkillRevision(version: next, date: date, actor: actor, reason: reason, source: source)], for: name)
        } catch { return false }
        reload()
        return true
    }

    /// Back to an older version: its text becomes the newest version, and nothing is lost.
    @discardableResult func rollback(_ name: String, to version: Int, date: Date = .now) -> Bool {
        guard let old = text(of: name, version: version), skills.first(where: { $0.name == name })?.version != version else { return false }
        return update(name, document: old, reason: "Rolled back to version \(version)", source: nil, actor: .rollback, date: date)
    }

    /// Was this skill made by Bloub, or changed by him (so it no longer reads as you or GitHub wrote it)?
    func wasLearned(_ name: String) -> Bool { revisions(of: name).first?.actor == .learned }
    func wasChanged(_ name: String) -> Bool { revisions(of: name).contains { $0.actor == .learned || $0.actor == .rollback } }

    private func log(_ revisions: [SkillRevision], for name: String) throws {
        try Self.encoder.encode(revisions).write(to: historyFile(name), options: .atomic)
    }

    /// The text with its `version:` line set (added when there is none, and a header when there is none).
    static func withVersion(_ text: String, _ version: Int) -> String {
        var lines = text.components(separatedBy: "\n")
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "---",
              let end = lines.dropFirst().firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" }) else {
            return "---\nversion: \(version)\n---\n" + text
        }
        if let i = lines[1..<end].firstIndex(where: { $0.lowercased().hasPrefix("version:") }) { lines[i] = "version: \(version)" }
        else { lines.insert("version: \(version)", at: end) }
        return lines.joined(separator: "\n")
    }

    private static let encoder: JSONEncoder = { let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; e.outputFormatting = .prettyPrinted; return e }()
    private static let decoder: JSONDecoder = { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }()
}
