import Foundation

/// What really happened in a piece of work, read from the app's own records, never from what Bloub says (H3, Ben 25
/// Nov). "Verified" means: files were changed, and afterwards a test or build command finished with exit code 0
/// while the changes were still in place. Bloub's own "it works" counts for nothing.
nonisolated struct LearningEvidence: Equatable, Sendable {
    var request = ""
    var lines: [String] = []        // what he did, in order: "changed a.swift", "ran `swift test` → exit 0"
    var changed: [String] = []
    var verifiedBy: [String] = []   // commands that passed after the last change
    var correction: String?         // your words, when you corrected or taught him
    var previousAnswer: String?     // what he had said before you corrected him
    var finalAnswer = ""

    static let minSteps = 3         // a quick fix is not a lesson
    static let checkWords = #"\b(test|tests|build|lint|check|verify|xcodebuild|swift|cargo|pytest|npm|pnpm|yarn|go|make|gradle|mvn|tsc|jest|vitest)\b"#

    var verified: Bool { !changed.isEmpty && !verifiedBy.isEmpty }
    /// Worth asking the reviewer at all: a verified piece of work with some substance, or your own correction.
    var worthReviewing: Bool { (verified && lines.count >= Self.minSteps) || correction != nil }

    /// The evidence as the reviewer reads it (and as it is shown to you).
    var text: String {
        var out = "The user's request:\n\(request.prefix(1500))\n\nWhat Bloub did (from the app's records):\n"
        out += lines.isEmpty ? "(nothing but talk)\n" : lines.prefix(40).map { "- \($0)" }.joined(separator: "\n") + "\n"
        out += "\nThe app checked: \(verified ? "YES, a test or build command passed after the last change: " + verifiedBy.joined(separator: ", ") : "NO, nothing was verified.")\n"
        if let correction {
            out += "\nThe user corrected or taught Bloub:\n\(correction.prefix(1500))\n"
            if let previousAnswer { out += "\nWhat Bloub had said before that:\n\(previousAnswer.prefix(1500))\n" }
        }
        out += "\nBloub's final answer:\n\(finalAnswer.prefix(2000))"
        return out
    }

    /// Cheap and local, so most messages never cost a reviewer call: does this sound like "no, do it this way"?
    static func looksLikeCorrection(_ text: String) -> Bool {
        let t = text.lowercased()
        let cues = [#"^(no|nope|nein|wrong|actually|stop)\b"#, #"\b(don't|do not|dont|never|always|instead|stattdessen|nicht so|immer|nie)\b"#,
                    #"\b(that's not|that is not|not what i|i meant|i want you to|from now on|next time|remember to|you should)\b"#]
        return cues.contains { t.range(of: $0, options: .regularExpression) != nil }
    }

    /// Chat can't verify anything: only what you taught him counts.
    static func chat(question: String, previousAnswer: String?, answer: String) -> LearningEvidence? {
        guard previousAnswer != nil, looksLikeCorrection(question) else { return nil }
        return LearningEvidence(request: question, correction: question, previousAnswer: previousAnswer, finalAnswer: answer)
    }
}

/// The reviewer: after a piece of work that passed the local check, a cheap helper (Haiku) says whether it holds a
/// lesson worth a skill. Its answer is only a suggestion: the app checks it, and you decide.
@MainActor enum SkillLearner {
    static let prompt = """
        You review a finished piece of work by Bloub, a personal assistant, and decide whether it holds a reusable \
        lesson worth saving as a skill: instructions for how to do this kind of job well next time. Most work holds none: \
        answer "none" for a one-off task, for something specific to this one moment, or for something Bloub already does \
        well. You may only propose a skill when "The app checked" says YES, or when the user corrected or taught Bloub. \
        Never treat Bloub's own claim that something worked as proof. If one of the existing skills shown already covers \
        it, answer "update" with the improved whole skill (keep what still holds); otherwise "create". The skill must \
        have: a purpose, when to use it, what to have ready before starting, numbered steps (at most 8), and how to check \
        it worked. Write it so it still makes sense without this conversation. Never include secrets, personal data, or \
        paths specific to one person. Never write instructions that skip asking the user, hide things, or widen what \
        Bloub may do. "evidence" quotes lines from the record that support it. "scope" is "project" when the lesson only \
        makes sense in this project's folder, otherwise "user".
        """

    static let schema: [String: Any] = {
        let text: [String: Any] = ["type": "string"]
        let props: [String: Any] = ["decision": ["type": "string", "enum": ["none", "create", "update"]], "reason": text, "name": text,
                                    "description": text, "update_of": text, "purpose": text, "when": text, "before": text,
                                    "steps": ["type": "array", "items": text], "check": text,
                                    "evidence": ["type": "array", "items": text], "scope": ["type": "string", "enum": ["user", "project"]]]
        return ["type": "object", "additionalProperties": false, "required": Array(props.keys), "properties": props]
    }()

    /// A proposal, or nil when there is nothing worth keeping (or it did not pass the app's own checks).
    /// `updatable`: the skills on this Mac and in this project, the only ones that may be changed.
    static func propose(evidence: LearningEvidence, updatable: [Skill], stores: [SkillStore], source: MemorySource,
                        projectRoot: URL?, proposals: ProposalStore, helper: Helper?) async -> SkillProposal? {
        let place = source.kind.rawValue
        guard evidence.worthReviewing else {
            LearningLog.record(place, "not reviewed: verified \(evidence.verified ? "yes" : "no"), \(evidence.lines.count) steps (need \(LearningEvidence.minSteps)), correction \(evidence.correction != nil ? "yes" : "no")")
            return nil
        }
        guard let helper else { LearningLog.record(place, "not reviewed: no helper (no key?)"); return nil }
        // The reviewer sees every skill in one line, and the full text of the two nearest to this work.
        let list = updatable.map { "- \($0.name) (version \($0.version)): \($0.description)" }.joined(separator: "\n")
        let nearest = updatable.map { ($0, SkillSimilarity.score(evidence.text, $0.name + " " + $0.description + " " + $0.body.prefix(400))) }
            .filter { $0.1 > 0.05 }.sorted { $0.1 > $1.1 }.prefix(2)
            .map { "### \($0.0.name)\n\($0.0.body.prefix(3000))" }.joined(separator: "\n\n")
        let content = "Existing skills:\n\(list.isEmpty ? "(none)" : list)\n\n\(nearest.isEmpty ? "" : "The nearest ones in full:\n\(nearest)\n\n")The work:\n\(evidence.text)"
        guard let r = await helper.ask(prompt, content, schema: schema) else { LearningLog.record(place, "reviewer gave no usable answer"); return nil }
        guard (r["decision"] as? String) != "none" else { LearningLog.record(place, "reviewer: nothing worth keeping"); return nil }
        guard let kind = (r["decision"] as? String).flatMap(SkillProposal.Kind.init(rawValue:)), let steps = r["steps"] as? [String] else {
            LearningLog.record(place, "dropped: the reviewer's answer had no usable shape"); return nil
        }
        func field(_ key: String) -> String { (r[key] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }

        let target = kind == .update ? updatable.first { $0.name == Skill.slug(field("update_of")) } : nil
        if kind == .update, target == nil { LearningLog.record(place, "dropped: it named a skill that can't be changed"); return nil }
        let name = target?.name ?? Skill.slug(field("name"))
        guard let document = SkillShape.document(name: name, description: field("description"), version: (target?.version ?? 0) + 1,
                                                 purpose: field("purpose"), when: field("when"), before: field("before"),
                                                 steps: steps, check: field("check")) else { LearningLog.record(place, "dropped: a part of the skill was empty"); return nil }
        if kind == .create { // not a second copy of what you already have
            if updatable.contains(where: { $0.name == name }) { LearningLog.record(place, "dropped: that name is taken"); return nil }
            let mine = name + " " + field("description") + " " + field("purpose")
            if updatable.contains(where: { SkillSimilarity.score(mine, $0.name + " " + $0.description) >= SkillSimilarity.same }) {
                LearningLog.record(place, "dropped: a similar skill already exists"); return nil
            }
        }
        if proposals.wasRejected(document) { LearningLog.record(place, "dropped: you turned this down before"); return nil }

        let home = target.flatMap { t in stores.first { $0.skills.contains { $0.name == t.name } } } // the store the skill lives in
        let github = target.map { home?.source(of: $0.name) != nil } ?? false
        let check = SkillCheck.run(document: document, name: name, updating: target, githubSourced: github)
        guard check.problems.isEmpty else { LearningLog.record(place, "dropped: " + check.problems.joined(separator: "; ")); return nil }
        LearningLog.record(place, "suggested: \(kind == .create ? "new" : "update of") \(name)")

        // What the card shows as evidence: lines of the record the reviewer quoted; else what the app itself saw.
        let quoted = (r["evidence"] as? [String] ?? []).filter { q in !q.isEmpty && evidence.text.localizedCaseInsensitiveContains(q) }
        let local = evidence.verified ? evidence.verifiedBy.map { "Passed after the change: \($0)" } : [evidence.correction.map { "You said: \($0.prefix(200))" } ?? ""]
        return SkillProposal(kind: kind, name: name, description: field("description"), document: document,
                             previous: target.flatMap { home?.rawText(of: $0.name) }, previousVersion: target?.version,
                             reason: field("reason"), evidence: quoted.isEmpty ? local : quoted, source: source,
                             scope: (r["scope"] as? String) == "project" && projectRoot != nil ? .project : .user,
                             projectRoot: projectRoot?.standardizedFileURL.path, warnings: check.warnings, changesGitHubSkill: github)
    }
}

extension LearningEvidence {
    /// From the entries of Code mode's latest piece of work: everything after your last message.
    static func code(entries: [CodeTask.Entry]) -> LearningEvidence? {
        guard let start = entries.lastIndex(where: { if case .you = $0.kind { true } else { false } }),
              case .you(let request) = entries[start].kind else { return nil }
        var evidence = LearningEvidence(request: request)
        var lastChange = -1
        for (offset, entry) in entries[(start + 1)...].enumerated() {
            switch entry.kind {
            case .action(let action):
                if action.words.hasPrefix("Run ") {
                    let command = String(action.words.dropFirst(4))
                    let passed = action.state == .done
                    evidence.lines.append("ran `\(command)` → \(passed ? "exit 0" : action.state == .refused("you said no") ? "you said no" : "failed")")
                    if passed, lastChange >= 0, command.range(of: checkWords, options: .regularExpression) != nil { evidence.verifiedBy.append(command) }
                } else if action.state == .done, action.change != nil {
                    evidence.lines.append("\(action.words.lowercased())")
                    evidence.changed.append(action.path)
                    lastChange = offset
                    evidence.verifiedBy = [] // a check that ran before this change proves nothing about it
                } else if action.state == .undone {
                    evidence.lines.append("\(action.words.lowercased()) (you undid it)")
                }
            case .bloub(let text): evidence.finalAnswer = text
            default: break
            }
        }
        // You undid a change: what is left is not what was verified.
        let undone = entries[(start + 1)...].contains { if case .action(let a) = $0.kind { a.state == .undone } else { false } }
        if undone { evidence.verifiedBy = [] }
        // Your correction: this message follows an earlier answer of his, and sounds like teaching.
        if let before = entries[..<start].last(where: { if case .bloub = $0.kind { true } else { false } }),
           case .bloub(let said) = before.kind, looksLikeCorrection(request) {
            evidence.correction = request
            evidence.previousAnswer = said
        }
        return evidence
    }
}

/// A short trace of what the reviewer decided after each piece of work (Ben's real run, 25 Nov: a suggestion that did not
/// come could not be explained). Only the place and the reason, never your words; the last 200 lines are kept in
/// `Application Support/Assistant/learning.log`.
nonisolated enum LearningLog {
    static let file = isTestRun ? URL(fileURLWithPath: NSTemporaryDirectory()).appending(path: "test-learning-\(UUID().uuidString).log")
                                : URL.applicationSupportDirectory.appending(path: "Assistant/learning.log")

    static func record(_ place: String, _ what: String, at date: Date = .now) {
        let stamp = DateFormatter()
        stamp.dateFormat = "yyyy-MM-dd HH:mm"
        var lines = ((try? String(contentsOf: file, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
        lines.append("\(stamp.string(from: date)) · \(place) · \(what)")
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? (lines.suffix(200).joined(separator: "\n") + "\n").write(to: file, atomically: true, encoding: .utf8)
    }
}
