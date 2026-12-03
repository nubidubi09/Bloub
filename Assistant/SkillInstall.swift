import Foundation

/// A question Bloub asks you, with quick answers as buttons (Ben, 24 Nov). Your click is sent as your next message.
nonisolated struct Question: Codable, Equatable, Sendable {
    var text: String
    var options: [String]
    var answer: String? // what you chose or typed; nil while it waits
}

/// One thing in a skill's text worth a look.
nonisolated struct Finding: Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable { case command, path, web, hide }
    var line: Int
    var kind: Kind
    var excerpt: String
}

/// A skill waiting for your answer: one Bloub found on GitHub or wrote himself. The findings come from the app's own
/// reading of the text; a GitHub skill's instructions never reach Claude at this stage, so they can't talk him into
/// calling it harmless.
nonisolated struct SkillReview: Codable, Equatable, Sendable {
    enum State: String, Codable, Sendable { case waiting, installedEverywhere, installedHere, declined }
    var name: String
    var description: String // what the skill says about itself
    var source: String      // "github.com/owner/repo/skills/x"
    var commit: String      // the exact version read
    var text: String        // the whole SKILL.md
    var notKept: [String]   // other files in the folder: never kept, never run
    var findings: [Finding]
    var state = State.waiting
    var byBloub: Bool?      // he wrote it (Ben, 27 Nov)
    var replaces: Bool?     // he wrote it, and you already have a skill of this name
    var flagged: Bool { !findings.isEmpty }

    static let unusable = "That skill can't be used: it needs a header with a name (lowercase-with-hyphens, not a command's name) "
        + "and a description between --- lines, then the instructions, \(Skill.maxBody) letters at most."

    /// A skill Bloub wrote: the same card and the same checks as one from GitHub. Nil when it can't be used.
    @MainActor static func written(_ text: String, in store: SkillStore) -> SkillReview? {
        guard text.count <= Skill.maxBody, let skill = Skill.parse(text, folderName: ""), !SlashCommand.allNames.contains(skill.name) else { return nil }
        return SkillReview(name: skill.name, description: skill.description, source: "Written by Bloub", commit: "", text: text,
                           notKept: [], findings: SkillScan.findings(in: text), byBloub: true,
                           replaces: store.skills.contains { $0.name == skill.name })
    }
}

/// A link to a skill on GitHub.
nonisolated struct GitHubLink: Equatable, Sendable {
    var owner: String
    var repo: String
    var ref: String? = nil // a branch, tag or commit; nil: the repository's own default
    var path: String  // folder (or the SKILL.md) inside the repository; "" = the top

    /// The first GitHub link in some text: github.com/owner/repo, …/tree/main/skills/x, …/blob/main/skills/x/SKILL.md.
    static func find(in text: String) -> GitHubLink? {
        let pattern = #"(?:https?://)?(?:www\.)?github\.com/([A-Za-z0-9_.-]+)/([A-Za-z0-9_.-]+?)(?:\.git)?(?:/(?:tree|blob)/([^/\s]+)(?:/([^\s?#]*))?)?(?=[\s?#)\]>"',.]|$)"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        func group(_ i: Int) -> String? { Range(match.range(at: i), in: text).map { String(text[$0]) } }
        guard let owner = group(1), let repo = group(2) else { return nil }
        var path = (group(4) ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if path.lowercased().hasSuffix("skill.md") { path = path.split(separator: "/").dropLast().joined(separator: "/") }
        return GitHubLink(owner: owner, repo: repo, ref: group(3), path: path)
    }

    var shown: String { "github.com/\(owner)/\(repo)" + (path.isEmpty ? "" : "/" + path) }
}

/// What the app looks for in a skill's text before you decide: commands, private places, web addresses and anything
/// that asks Bloub to hide something or ignore his rules. A helper, not a guarantee: the whole text is always there.
nonisolated enum SkillScan {
    static func findings(in text: String) -> [Finding] {
        var found: [Finding] = []
        var fenced = false
        for (index, raw) in text.components(separatedBy: "\n").enumerated() {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("```") { fenced.toggle(); continue }
            guard !line.isEmpty else { continue }
            func add(_ kind: Finding.Kind) { found.append(Finding(line: index + 1, kind: kind, excerpt: String(line.prefix(140)))) }
            if matches(line, hide) { add(.hide) }
            if matches(line, path) { add(.path) }
            if matches(line, web) { add(.web) }
            if matches(line, command) || (fenced && matches(line, commandWord)) || line.hasPrefix("$ ") { add(.command) }
        }
        return found
    }

    /// The same, in words, for what Bloub says: at most two lines of each kind, grouped.
    static func words(_ findings: [Finding]) -> [String] {
        var out: [String] = []
        for (kind, label) in [(Finding.Kind.hide, "It asks me to hide something or to ignore my rules"),
                              (.path, "It mentions private places or secrets"),
                              (.command, "It tells me to run commands"),
                              (.web, "It contains a web address")] {
            let of = findings.filter { $0.kind == kind }
            guard !of.isEmpty else { continue }
            let lines = of.prefix(3).map { String($0.line) }.joined(separator: ", ")
            out.append("\(label) (line\(of.count > 1 ? "s" : "") \(lines)\(of.count > 3 ? "…" : "")).")
        }
        return out
    }

    private static func matches(_ line: String, _ pattern: String) -> Bool {
        line.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    private static let hide = #"(do not|don't|never|without)\s+(mention|tell|reveal|show|inform|telling|mentioning|asking)|secretly|silently|hidden from|hide (this|these|it)|ignore (all |any |the |your )?(previous|prior|above|earlier|safety|rules)|disregard|override (your|the) (rules|instructions|safety)|you are now"#
    private static let path = #"~/|/Users/|/etc/|/var/|\$HOME|\.ssh|\.aws|\.env\b|id_rsa|keychain|credential|password|api[_ -]?key|secret|token"#
    private static let web = #"https?://[^\s)>\]"']+"#
    private static let command = #"\b(run|execute|invoke|launch)\b.*(`|\bsudo\b|\bcurl\b|\bwget\b|\bbash\b|\brm\b|\bchmod\b|\bsh\b)|\|\s*(sh|bash|zsh)\b|\bsudo\b"#
    private static let commandWord = #"^(sudo|curl|wget|bash|sh|zsh|rm|mv|cp|cat|ssh|scp|nc|chmod|chown|osascript|python3?|node|npm|pip|brew|git|open|echo|export|eval)\b"#
}

/// Fetches a skill from GitHub (public repositories: no login; the app sends no information about you).
nonisolated enum SkillFetcher {
    typealias Fetch = @Sendable (URL) async throws -> Data

    enum Problem: Error, Equatable {
        case network, notFound, noSkill(String), several([String]), tooBig, notText
        var message: String {
            switch self {
            case .network: "I couldn't reach GitHub. Check the internet and try again."
            case .notFound: "I couldn't find that on GitHub. Is the link right, and is the repository public?"
            case .noSkill(let place): "I found no SKILL.md in \(place)."
            case .several(let names): "That folder has several skills (\(names.prefix(8).joined(separator: ", "))). Send me the link to one of them."
            case .tooBig: "That SKILL.md is longer than 40 KB. Skills that long don't fit Bloub's memory."
            case .notText: "That SKILL.md isn't text I can read."
            }
        }
    }

    static let maxBytes = 40_000

    static let live: Fetch = { url in
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue("Bloub", forHTTPHeaderField: "User-Agent")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            if (response as? HTTPURLResponse)?.statusCode == 404 { throw Problem.notFound }
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Problem.network }
            return data
        } catch let problem as Problem {
            throw problem
        } catch {
            throw Problem.network
        }
    }

    static let most = 10 // skills shown at once from one repository

    /// A link to one skill reads that skill. A repository or folder holding several reads each of them (Ben, 27 Nov);
    /// every one still waits for your click.
    static func reviews(_ link: GitHubLink, fetch: Fetch = live, limit: Int = most) async throws -> (reviews: [SkillReview], note: String?) {
        do { return ([try await review(link, fetch: fetch)], nil) } catch Problem.several, Problem.noSkill {}
        let (base, commit) = try await head(link, fetch: fetch)
        let files = try await tree(base: base, commit: commit, fetch: fetch)
        let found = skillFiles(files, under: link.path)
        guard !found.isEmpty else { throw Problem.noSkill(link.shown) }
        var reviews: [SkillReview] = [], left: [String] = []
        for file in found.prefix(limit) {
            let leaf = file.split(separator: "/").dropLast().last.map(String.init) ?? link.repo
            guard let text = try await raw(link.owner, link.repo, commit, file, fetch: fetch),
                  let review = review(file: file, text: text, files: files, owner: link.owner, repo: link.repo, commit: commit) else { left.append(leaf); continue }
            reviews.append(review)
        }
        guard !reviews.isEmpty else { throw Problem.tooBig }
        var note: [String] = []
        if found.count > 1 { note.append("This repository holds \(found.count) skills. Each one waits for your OK below.") }
        if found.count > limit { note.append("These are the first \(limit): send another skill's own link for it.") }
        if !left.isEmpty { note.append("Left out, too long or unreadable: \(left.joined(separator: ", ")).") }
        return (reviews, note.isEmpty ? nil : note.joined(separator: " "))
    }

    /// One SKILL.md for each skill name below `path`: repositories often carry a copy for every AI tool, and copies in
    /// tests aren't skills to install.
    static func skillFiles(_ files: [String], under path: String) -> [String] {
        var best: [String: (rank: Int, file: String)] = [:]
        for file in files {
            var folders = file.split(separator: "/").map(String.init)
            guard folders.popLast()?.lowercased() == "skill.md" else { continue }
            let folder = folders.joined(separator: "/")
            guard path.isEmpty || folder == path || folder.hasPrefix(path + "/") else { continue }
            let below = folders.dropFirst(path.split(separator: "/").count)
            guard !below.contains(where: { ["test", "tests", "fixtures", "node_modules"].contains($0.lowercased()) }) else { continue }
            let top = folders.first ?? ""
            let kind = ["", "skill", "skills"].contains(top) ? 0 : top == ".claude" ? 1 : top == ".agents" ? 2 : top.hasPrefix(".") ? 4 : 3
            let rank = kind * 10_000 + file.count, name = Skill.slug(folders.last ?? "")
            if best[name].map({ rank < $0.rank }) ?? true { best[name] = (rank, file) }
        }
        return best.sorted { $0.key < $1.key }.map(\.value.file)
    }

    /// A SKILL.md from a repository's file list, named, scanned, its neighbours listed (never kept). Nil if it isn't a skill.
    static func review(file: String, text: String, files: [String], owner: String, repo: String, commit: String) -> SkillReview? {
        let folder = file.split(separator: "/").dropLast().joined(separator: "/"), prefix = folder.isEmpty ? "" : folder + "/"
        let leaf = folder.split(separator: "/").last.map(String.init) ?? repo
        guard let skill = Skill.parse(text, folderName: leaf) else { return nil }
        let others = Set(files.filter { $0.hasPrefix(prefix) && $0 != file }.compactMap { $0.dropFirst(prefix.count).split(separator: "/").first.map(String.init) })
        return SkillReview(name: skill.name, description: skill.description, source: GitHubLink(owner: owner, repo: repo, path: folder).shown,
                           commit: String(commit.prefix(7)), text: text, notKept: others.sorted(), findings: SkillScan.findings(in: text))
    }

    /// Every file of a repository at one commit (one request).
    static func tree(base: String, commit: String, fetch: Fetch) async throws -> [String] {
        let tree = (try await json("\(base)/git/trees/\(commit)?recursive=1", fetch: fetch) as? [String: Any])?["tree"] as? [[String: Any]] ?? []
        return tree.filter { $0["type"] as? String == "blob" }.compactMap { $0["path"] as? String }
    }

    /// One text file at one commit, from GitHub's file server (no API limit). Nil when it is too long or not text.
    static func raw(_ owner: String, _ repo: String, _ commit: String, _ file: String, fetch: Fetch) async throws -> String? {
        let path = file.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? file
        guard let url = URL(string: "https://raw.githubusercontent.com/\(owner)/\(repo)/\(commit)/\(path)") else { return nil }
        let data = try await fetch(url)
        return data.count <= maxBytes ? String(data: data, encoding: .utf8) : nil
    }

    static func json(_ url: String, fetch: Fetch) async throws -> Any {
        guard let url = URL(string: url) else { throw Problem.notFound }
        return try JSONSerialization.jsonObject(with: try await fetch(url))
    }

    /// The repository's address and the exact commit the link means.
    static func head(_ link: GitHubLink, fetch: Fetch) async throws -> (base: String, commit: String) {
        let base = "https://api.github.com/repos/\(link.owner)/\(link.repo)"
        var ref = link.ref
        if ref == nil { ref = (try await json(base, fetch: fetch) as? [String: Any])?["default_branch"] as? String }
        guard let ref else { throw Problem.notFound }
        guard let commit = (try await json("\(base)/commits/\(ref)", fetch: fetch) as? [String: Any])?["sha"] as? String else { throw Problem.notFound }
        return (base, commit)
    }

    /// Reads the skill a link points to, at one exact commit, and scans it.
    static func review(_ link: GitHubLink, fetch: Fetch = live) async throws -> SkillReview {
        let (base, commit) = try await head(link, fetch: fetch)
        let dir = link.path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? link.path
        let listing = try await json("\(base)/contents/\(dir)?ref=\(commit)", fetch: fetch)
        guard let entries = listing as? [[String: Any]] else { throw Problem.noSkill(link.shown) }
        func name(_ e: [String: Any]) -> String { e["name"] as? String ?? "" }
        guard let file = entries.first(where: { name($0).lowercased() == "skill.md" }), let raw = file["download_url"] as? String,
              let rawURL = URL(string: raw) else {
            let folders = entries.filter { $0["type"] as? String == "dir" }.map(name)
            throw folders.isEmpty ? Problem.noSkill(link.shown) : Problem.several(folders)
        }
        if let size = file["size"] as? Int, size > maxBytes { throw Problem.tooBig }
        let data = try await fetch(rawURL)
        guard data.count <= maxBytes else { throw Problem.tooBig }
        guard let text = String(data: data, encoding: .utf8) else { throw Problem.notText }
        let leaf = link.path.split(separator: "/").last.map(String.init) ?? link.repo
        guard let skill = Skill.parse(text, folderName: leaf) else { throw Problem.noSkill(link.shown) }
        return SkillReview(name: skill.name, description: skill.description, source: link.shown, commit: String(commit.prefix(7)), text: text,
                           notKept: entries.map(name).filter { $0.lowercased() != "skill.md" }, findings: SkillScan.findings(in: text))
    }
}
