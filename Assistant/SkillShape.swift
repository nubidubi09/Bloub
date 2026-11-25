import Foundation

/// H2 (Ben, 25 Nov): the fixed shape of a skill that Bloub learns or that is written for him: five parts, always the
/// same, so a skill can't be a vague blob. Skills you wrote or installed from GitHub need not follow it ("classic").
nonisolated enum SkillShape {
    /// Purpose, trigger, prerequisites, steps and verification (Ben's list), as the headings of a SKILL.md.
    static let sections = ["Purpose", "When to use", "Before you start", "Steps", "How to check it worked"]

    /// The parts a skill's text is missing (a heading of each, as "## Purpose").
    static func missing(in body: String) -> [String] {
        let headings = Set(body.components(separatedBy: "\n").compactMap { line -> String? in
            let line = line.trimmingCharacters(in: .whitespaces)
            guard line.hasPrefix("## ") else { return nil }
            return line.dropFirst(3).trimmingCharacters(in: .whitespaces).lowercased()
        })
        return sections.filter { !headings.contains($0.lowercased()) }
    }

    static func isStructured(_ body: String) -> Bool { missing(in: body).isEmpty }

    /// A whole SKILL.md in the fixed shape. Nil when a part is empty: a skill with a missing part is not made.
    static func document(name: String, description: String, version: Int = 1, purpose: String, when: String,
                         before: String, steps: [String], check: String) -> String? {
        let parts = [purpose, when, before, check].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        let steps = steps.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        let slug = Skill.slug(name)
        guard !slug.isEmpty, !parts.contains(""), !steps.isEmpty else { return nil }
        let numbered = steps.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")
        return """
            ---
            name: \(slug)
            description: \(description.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " "))
            version: \(max(1, version))
            ---
            ## \(sections[0])
            \(parts[0])

            ## \(sections[1])
            \(parts[1])

            ## \(sections[2])
            \(parts[2])

            ## \(sections[3])
            \(numbered)

            ## \(sections[4])
            \(parts[3])

            """
    }
}
