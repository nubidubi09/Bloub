import Foundation

/// Something Bloub learned that could become a skill, waiting for your answer (H3, Ben 25 Nov). Nothing here is saved
/// as a skill until you say yes.
nonisolated struct SkillProposal: Codable, Equatable, Identifiable, Sendable {
    enum Kind: String, Codable, Sendable { case create, update }
    enum Scope: String, Codable, Sendable { case user, project } // everywhere, or only that project's folder

    struct Warning: Codable, Equatable, Sendable {
        enum Level: String, Codable, Sendable { case notice, danger }
        var level: Level
        var text: String
    }

    var id = UUID()
    var kind: Kind
    var name: String
    var description: String
    var document: String          // the whole new SKILL.md
    var previous: String?         // update: the text it replaces
    var previousVersion: Int?
    var reason: String            // why it is worth keeping
    var evidence: [String]        // what really happened: the commands that passed, or your own correction
    var source: MemorySource      // the chat or session
    var scope: Scope              // what Bloub suggests; you choose when you say yes
    var projectRoot: String?
    var warnings: [Warning]
    var changesGitHubSkill = false // an update to a skill you installed from GitHub
    var date = Date()

    /// Needs a second, deliberate click: something in it touches secrets or asks to hide things, or it rewrites a
    /// skill you reviewed on GitHub.
    var needsExtraConfirm: Bool { changesGitHubSkill || warnings.contains { $0.level == .danger } }
    var newVersion: Int { (previousVersion ?? 0) + 1 }
}

/// The tests a proposal goes through before you ever see it (H4). A problem drops it; a warning is shown to you.
nonisolated enum SkillCheck {
    struct Result: Equatable, Sendable {
        var problems: [String] = []
        var warnings: [SkillProposal.Warning] = []
    }

    static func run(document: String, name: String, updating: Skill?, githubSourced: Bool) -> Result {
        var result = Result()
        guard let skill = Skill.parse(document, folderName: name) else { result.problems = ["It has no text"]; return result }
        let missing = SkillShape.missing(in: skill.body)
        if !missing.isEmpty { result.problems.append("Missing parts: " + missing.joined(separator: ", ")) }
        if SlashCommand.allNames.contains(skill.name) { result.problems.append("The name is taken by a / command") }
        if document.count > Skill.maxBody + 400 { result.problems.append("Too long") }
        if let updating {
            if skill.name != updating.name { result.problems.append("The name changed") }
            if skill.body == updating.body && skill.description == updating.description { result.problems.append("Nothing changed") }
        }
        let findings = SkillScan.findings(in: skill.body)
        for line in SkillScan.words(findings.filter { $0.kind == .hide || $0.kind == .path }) {
            result.warnings.append(.init(level: .danger, text: line))
        }
        for line in SkillScan.words(findings.filter { $0.kind == .command || $0.kind == .web }) {
            result.warnings.append(.init(level: .notice, text: line))
        }
        if githubSourced {
            result.warnings.append(.init(level: .notice, text: "This changes a skill you installed from GitHub. It will no longer match its source, and your earlier review of it no longer applies."))
        }
        return result
    }
}

/// Is this new skill really an old one under another name? Words that carry meaning, compared as sets.
nonisolated enum SkillSimilarity {
    private static let stop: Set<String> = ["the", "and", "for", "with", "that", "this", "from", "into", "when", "how", "use", "using",
                                            "your", "you", "are", "was", "will", "can", "not", "all", "any", "its", "his", "her"]

    static func words(_ text: String) -> Set<String> {
        Set(text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { $0.count >= 3 && !stop.contains($0) })
    }

    /// 0 to 1: shared words over all words.
    static func score(_ a: String, _ b: String) -> Double {
        let (x, y) = (words(a), words(b))
        guard !x.isEmpty, !y.isEmpty else { return 0 }
        return Double(x.intersection(y).count) / Double(x.union(y).count)
    }

    static let same = 0.5 // from here on it is the same skill
}

/// The suggestions waiting for you, and the ones you turned down (so Bloub doesn't ask the same thing again).
@MainActor @Observable final class ProposalStore {
    static let shared = ProposalStore(folder: isTestRun ? URL(fileURLWithPath: NSTemporaryDirectory()).appending(path: "test-proposals-\(UUID().uuidString)")
                                                        : URL.applicationSupportDirectory.appending(path: "Assistant/SkillProposals"))
    static let maxPending = 10

    let folder: URL
    private(set) var pending: [SkillProposal] = []
    private var rejected: Set<String> = [] // fingerprints of documents you said no to

    init(folder: URL) {
        self.folder = folder
        pending = (try? Self.decoder.decode([SkillProposal].self, from: Data(contentsOf: folder.appending(path: "pending.json")))) ?? []
        rejected = Set((try? JSONDecoder().decode([String].self, from: Data(contentsOf: folder.appending(path: "rejected.json")))) ?? [])
    }

    /// A stable fingerprint of the skill's words (FNV-1a), not of the exact bytes.
    static func fingerprint(_ document: String) -> String {
        var hash: UInt64 = 14695981039346656037
        for byte in SkillSimilarity.words(document).sorted().joined(separator: " ").utf8 { hash = (hash ^ UInt64(byte)) &* 1099511628211 }
        return String(hash, radix: 16)
    }

    func wasRejected(_ document: String) -> Bool { rejected.contains(Self.fingerprint(document)) }

    /// Adds it unless the same thing already waits or was turned down. At most 10 wait; the oldest goes first.
    @discardableResult func add(_ proposal: SkillProposal) -> Bool {
        let print = Self.fingerprint(proposal.document)
        guard !rejected.contains(print), !pending.contains(where: { Self.fingerprint($0.document) == print || ($0.name == proposal.name && $0.kind == proposal.kind) }) else { return false }
        pending.insert(proposal, at: 0)
        if pending.count > Self.maxPending { pending.removeLast(pending.count - Self.maxPending) }
        save()
        return true
    }

    /// You said yes: the skill is written (everywhere, or only in the project it came from). False when it could not be.
    /// A new skill goes where you choose; a changed one stays where it already is.
    @discardableResult func accept(_ id: UUID, scope: SkillProposal.Scope, into global: SkillStore) -> Bool {
        guard let proposal = pending.first(where: { $0.id == id }) else { return false }
        let project = proposal.projectRoot.map { SkillStore.project(root: URL(fileURLWithPath: $0)) }
        let done: Bool
        switch proposal.kind {
        case .create:
            let store = scope == .project ? project ?? global : global
            done = store.create(document: proposal.document, reason: proposal.reason, source: proposal.source)
        case .update:
            let store = global.skills.contains { $0.name == proposal.name } ? global : project ?? global
            done = store.update(proposal.name, document: proposal.document, reason: proposal.reason, source: proposal.source)
        }
        guard done else { return false }
        pending.removeAll { $0.id == id }
        save()
        return true
    }

    /// You said no: it goes away, and the same skill is not suggested again.
    func reject(_ id: UUID) {
        guard let proposal = pending.first(where: { $0.id == id }) else { return }
        rejected.insert(Self.fingerprint(proposal.document))
        pending.removeAll { $0.id == id }
        save()
    }

    private func save() {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? Self.encoder.encode(pending).write(to: folder.appending(path: "pending.json"), options: .atomic)
        try? JSONEncoder().encode(Array(rejected)).write(to: folder.appending(path: "rejected.json"), options: .atomic)
    }

    private static let encoder: JSONEncoder = { let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; return e }()
    private static let decoder: JSONDecoder = { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }()
}
