import SwiftUI

/// The difference between two versions of a skill, line by line (H4, Ben 25 Nov: you read the change itself, not
/// Bloub's description of it). Common lines are kept only as one line of context around a change.
nonisolated enum SkillDiff {
    struct Line: Equatable, Sendable {
        enum Kind: Sendable { case same, added, removed, gap }
        var kind: Kind
        var text: String
    }

    static func lines(old: String, new: String, limit: Int = 14) -> [Line] {
        let a = old.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let b = new.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        // "2. Upload" and "3. Upload" are the same step: a new step in the middle must not show every later one as changed
        func key(_ line: String) -> String {
            guard let dot = line.firstIndex(of: "."), !line[..<dot].isEmpty, line[..<dot].allSatisfy(\.isNumber) else { return line }
            return line[line.index(after: dot)...].trimmingCharacters(in: .whitespaces)
        }
        let (ka, kb) = (a.map(key), b.map(key))
        // longest common subsequence: skills are short, so the plain table is fine
        var table = Array(repeating: Array(repeating: 0, count: b.count + 1), count: a.count + 1)
        for i in stride(from: a.count - 1, through: 0, by: -1) {
            for j in stride(from: b.count - 1, through: 0, by: -1) {
                table[i][j] = ka[i] == kb[j] ? table[i + 1][j + 1] + 1 : max(table[i + 1][j], table[i][j + 1])
            }
        }
        var all: [Line] = []
        var i = 0, j = 0
        while i < a.count || j < b.count {
            if i < a.count, j < b.count, ka[i] == kb[j] { all.append(Line(kind: .same, text: b[j])); i += 1; j += 1 }
            else if j < b.count, i == a.count || table[i][j + 1] >= table[i + 1][j] { all.append(Line(kind: .added, text: b[j])); j += 1 }
            else { all.append(Line(kind: .removed, text: a[i])); i += 1 }
        }
        // only the changes, with one unchanged line around each
        var keep = Set<Int>()
        for (index, line) in all.enumerated() where line.kind != .same { keep.formUnion([index - 1, index, index + 1]) }
        var result: [Line] = []
        for index in all.indices {
            if keep.contains(index) { result.append(all[index]) }
            else if result.last?.kind != .gap, !result.isEmpty { result.append(Line(kind: .gap, text: "")) }
        }
        if result.last?.kind == .gap { result.removeLast() }
        if result.count > limit { result = Array(result.prefix(limit)) + [Line(kind: .gap, text: "")] }
        return result
    }

    /// The numbered steps of a skill (its "## Steps" part), without the numbers.
    static func steps(in document: String) -> [String] {
        var inSteps = false
        var steps: [String] = []
        for raw in document.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("## ") { inSteps = line.dropFirst(3).trimmingCharacters(in: .whitespaces).lowercased() == "steps"; continue }
            guard inSteps, !line.isEmpty else { continue }
            if let dot = line.firstIndex(of: "."), line[..<dot].allSatisfy(\.isNumber), !line[..<dot].isEmpty {
                steps.append(line[line.index(after: dot)...].trimmingCharacters(in: .whitespaces))
            } else if line.hasPrefix("- ") { steps.append(String(line.dropFirst(2))) }
        }
        return steps
    }
}

/// A suggestion Bloub made after verified work or a correction (H3, H4). Closed it is one quiet line under the answer, like
/// "Used the skill"; open it shows the skill, what the app saw, and the question. Nothing is saved until you press Save.
struct SkillSuggestionView: View {
    let id: UUID
    var alwaysOpen = false // Settings: the card is the whole row's detail, so no line to open it
    @State private var open = CommandLine.arguments.contains("-suggestionOpen") // for pictures
    @State private var shown: SkillProposal?
    @State private var scope: SkillProposal.Scope = .user
    @State private var anyway = CommandLine.arguments.contains("-suggestionAnyway") // for pictures
    @State private var showFull = false
    @State private var outcome: Outcome?
    private let proposals = ProposalStore.shared

    enum Outcome: Equatable {
        case saved(version: Int, words: String)
        case undone
        case skipped
        case failed
    }

    private var proposal: SkillProposal? { shown ?? proposals.pending.first { $0.id == id } }

    var body: some View {
        Group {
            if let p = proposal {
                VStack(alignment: .leading, spacing: 8) {
                    if let outcome { done(outcome, p) }
                    else {
                        if !alwaysOpen { line(p) }
                        if open || alwaysOpen { panel(p).transition(.opacity.combined(with: .move(edge: .top))) }
                    }
                }
                .onAppear { if shown == nil { shown = p; scope = p.projectRoot == nil ? .user : p.scope } }
                .sheet(isPresented: $showFull) { SkillTextPopup(name: p.name, text: p.document) { showFull = false } }
            }
        }
    }

    // MARK: the quiet line

    private func line(_ p: SkillProposal) -> some View {
        Button { withAnimation(.spring(duration: 0.3)) { open.toggle() } } label: {
            HStack(spacing: 6) {
                InkIcon("bookmark", size: 13).foregroundStyle(bloubTint)
                Text(p.kind == .create ? "Worth keeping as a skill: “\(p.name)”" : "Update to “\(p.name)” suggested")
                InkIcon("chevron-right", size: 10).rotationEffect(.degrees(open ? 90 : 0))
            }
            .font(.system(size: 14))
            .foregroundStyle(.primary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: the open card

    private func panel(_ p: SkillProposal) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if !alwaysOpen { HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(p.name).font(.system(size: 17, weight: .semibold))
                Text(p.kind == .create ? "New skill" : "Update · version \(p.previousVersion ?? 1) → \(p.newVersion)")
                    .font(.system(size: 12.5, weight: .medium)).foregroundStyle(bloubTint)
                Spacer(minLength: 8)
                Text(p.changesGitHubSkill ? "Installed from GitHub" : "\(p.source.kind == .chat ? "Chat" : "Session") “\(p.source.title)”")
                    .font(.system(size: 13)).foregroundStyle(.tertiary).lineLimit(1)
            } }
            Text(p.reason).font(.system(size: 14)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if !p.evidence.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(p.evidence, id: \.self) { fact in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            InkIcon("check", size: 13).foregroundStyle(.green)
                            Text(fact).font(.system(size: 13.5)).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            if p.kind == .update, let old = p.previous { diff(old: old, new: p.document) } else { stepsBox(p) }
            ForEach(Array(p.warnings.enumerated()), id: \.offset) { _, warning in flag(warning) }
            if anyway { confirmRow(p) } else { buttons(p) }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.primary.opacity(0.045)))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.primary.opacity(0.1)))
    }

    private func stepsBox(_ p: SkillProposal) -> some View {
        let steps = SkillDiff.steps(in: p.document)
        return VStack(alignment: .leading, spacing: 6) {
            Text("Steps it would follow").font(.system(size: 12.5)).foregroundStyle(.tertiary)
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("\(index + 1).").foregroundStyle(.tertiary).frame(width: 18, alignment: .trailing)
                        Text(step).fixedSize(horizontal: false, vertical: true)
                    }
                    .font(.system(size: 14))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 10).padding(.horizontal, 12)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.primary.opacity(0.05)))
        }
    }

    private func diff(old: String, new: String) -> some View {
        let lines = SkillDiff.lines(old: old, new: new)
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(line.kind == .added ? "+" : line.kind == .removed ? "−" : " ").frame(width: 10)
                    Text(line.kind == .gap ? "…" : line.text).strikethrough(line.kind == .removed).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .font(.system(size: 12.5, design: .monospaced))
                .foregroundStyle(line.kind == .added ? Color.green : line.kind == .removed ? Color.red : Color.secondary)
                .padding(.horizontal, 12).padding(.vertical, 2)
                .background(line.kind == .added ? Color.green.opacity(0.12) : line.kind == .removed ? Color.red.opacity(0.1) : .clear)
            }
        }
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.primary.opacity(0.05)))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func flag(_ warning: SkillProposal.Warning) -> some View {
        let danger = warning.level == .danger
        let color: Color = danger ? .red : .orange
        return HStack(alignment: .firstTextBaseline, spacing: 10) {
            InkIcon("warning", size: 14)
            Text(warning.text).fixedSize(horizontal: false, vertical: true)
        }
        .font(.system(size: 13.5))
        .foregroundStyle(color)
        .padding(.horizontal, 12).padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(color.opacity(0.12)))
    }

    // MARK: the question

    private func buttons(_ p: SkillProposal) -> some View {
        HStack(spacing: 10) {
            if p.kind == .create, p.projectRoot != nil { scopePicker }
            Spacer(minLength: 8)
            Button("View full skill") { showFull = true }.buttonStyle(.plain).font(.system(size: 14)).foregroundStyle(.secondary)
            if p.needsExtraConfirm {
                // the safe button is the strong one; saving takes a second, deliberate step
                Button("Save anyway…") { withAnimation(.spring(duration: 0.3)) { anyway = true } }.buttonStyle(RiskButtonStyle())
                Button("Skip") { skip(p) }.buttonStyle(SolidButtonStyle(prominent: true))
            } else {
                Button("Skip") { skip(p) }.buttonStyle(.plain).font(.system(size: 14)).foregroundStyle(.secondary)
                Button("Save skill") { save(p) }.buttonStyle(SolidButtonStyle(prominent: true))
            }
        }
    }

    private func confirmRow(_ p: SkillProposal) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(p.changesGitHubSkill && !p.warnings.contains { $0.level == .danger }
                 ? "Save the changed skill anyway? It will no longer match what you reviewed on GitHub."
                 : "Save it anyway? It mentions private places or secrets.")
                .font(.system(size: 14, weight: .medium))
            HStack(spacing: 10) {
                Button("Don't save") { skip(p) }.buttonStyle(SolidButtonStyle(prominent: true))
                Button("Save anyway") { save(p) }.buttonStyle(RiskButtonStyle())
            }
        }
    }

    private var scopePicker: some View {
        HStack(spacing: 2) {
            ForEach([(SkillProposal.Scope.user, "Everywhere"), (.project, "This project only")], id: \.0) { value, title in
                Button { scope = value } label: {
                    Text(title).font(.system(size: 13.5, weight: scope == value ? .medium : .regular))
                        .foregroundStyle(scope == value ? Color.primary : Color.secondary)
                        .padding(.horizontal, 12).padding(.vertical, 5)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(scope == value ? Color.primary.opacity(0.12) : .clear))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.primary.opacity(0.06)))
    }

    // MARK: after your answer

    @ViewBuilder private func done(_ outcome: Outcome, _ p: SkillProposal) -> some View {
        HStack(spacing: 8) {
            InkIcon(outcome == .failed ? "warning" : outcome == .skipped || outcome == .undone ? "close" : "check", size: 14)
                .foregroundStyle(outcome == .failed ? Color.orange : outcome == .skipped || outcome == .undone ? Color.secondary : Color.green)
            switch outcome {
            case .saved(let version, let words):
                Text("Saved “\(p.name)” as version \(version)\(words)")
                Button { undo(p) } label: { Label("Undo", ink: "return", size: 13) }.buttonStyle(.plain).foregroundStyle(bloubTint)
            case .undone: Text(p.kind == .create ? "Took “\(p.name)” out again" : "Went back to version \(p.previousVersion ?? 1) of “\(p.name)”")
            case .skipped: Text("Skipped “\(p.name)”. Bloub won't suggest the same thing again")
            case .failed: Text("Couldn't save “\(p.name)”: the name may be taken")
            }
        }
        .font(.system(size: 14))
        .foregroundStyle(.secondary)
    }

    /// Where the skill lives now: the project's own store when it is there, else the one for your whole Mac.
    private func store(of p: SkillProposal) -> SkillStore {
        let project = p.projectRoot.map { SkillStore.project(root: URL(fileURLWithPath: $0)) }
        if let project, project.skills.contains(where: { $0.name == p.name }), !SkillStore.shared.skills.contains(where: { $0.name == p.name }) { return project }
        return SkillStore.shared
    }

    private func save(_ p: SkillProposal) {
        let chosen: SkillProposal.Scope = p.kind == .create ? (p.projectRoot == nil ? .user : scope) : p.scope
        guard proposals.accept(p.id, scope: chosen, into: SkillStore.shared) else { withAnimation { outcome = .failed }; return }
        let target = store(of: p)
        let version = target.skills.first { $0.name == p.name }?.version ?? p.newVersion
        let words = p.kind == .update ? "" : target === SkillStore.shared ? " for all your chats and sessions" : " for this project"
        withAnimation(.spring(duration: 0.3)) { outcome = .saved(version: version, words: words) }
    }

    private func skip(_ p: SkillProposal) {
        proposals.reject(p.id)
        withAnimation(.spring(duration: 0.3)) { outcome = .skipped }
    }

    /// A new skill is taken out again; a changed one goes back to the version before (written as a newer version: nothing is lost).
    private func undo(_ p: SkillProposal) {
        let target = store(of: p)
        if p.kind == .create { target.remove(p.name) } else if let before = p.previousVersion { target.rollback(p.name, to: before) }
        withAnimation(.spring(duration: 0.3)) { outcome = .undone }
    }
}

/// An outlined red button: the dangerous way forward, never the strong one.
struct RiskButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(Color.red)
            .padding(.horizontal, 14)
            .frame(height: 38)
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.red.opacity(0.5), lineWidth: 1))
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

/// The whole text of a skill, in a pop-up.
struct SkillTextPopup: View {
    let name: String
    let text: String
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(name).font(.system(size: 17, weight: .semibold))
            ScrollView {
                Text(text).font(.system(size: 13, design: .monospaced)).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(12)
            }
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.primary.opacity(0.05)))
            HStack { Spacer(); Button("Close", action: close).buttonStyle(SolidButtonStyle(prominent: true)).keyboardShortcut(.defaultAction) }
        }
        .padding(20)
        .frame(width: 560, height: 420)
    }
}

#if DEBUG
/// For pictures (`-suggestionDemo`): a skill with three versions, and two suggestions waiting. Nothing real is touched:
/// test runs keep their skills and suggestions in a temporary folder.
@MainActor enum SuggestionDemo {
    static func seed() {
        func doc(_ name: String, _ description: String, _ steps: [String]) -> String {
            SkillShape.document(name: name, description: description, purpose: description + ".", when: "Whenever the task matches.",
                                before: "The project builds.", steps: steps, check: "The last command ended without an error.")!
        }
        let day: TimeInterval = 86_400
        let store = SkillStore.shared
        store.create(document: doc("run-tests", "Run the test suite and read failures first", ["Run the tests", "Read the failures"]), reason: "First version",
                     source: MemorySource(kind: .session, id: "1", title: "Add tests"), date: .now - 13 * day)
        store.update("run-tests", document: doc("run-tests", "Run the test suite and read failures first", ["Run the tests with the quiet flag", "Read the failures"]),
                     reason: "Use the quiet flag", source: MemorySource(kind: .chat, id: "2", title: "Tests"), date: .now - 7 * day)
        store.update("run-tests", document: doc("run-tests", "Run the test suite and read failures first",
                                                ["Run the tests with the quiet flag", "Read the failing test's file first", "Read the failures"]),
                     reason: "Added: read the failing test's file first", source: MemorySource(kind: .session, id: "3", title: "Fix login"))
        // a skill you wrote yourself, then changed by Bloub with your yes
        let mine = store.folder.appending(path: "check-links")
        try? FileManager.default.createDirectory(at: mine, withIntermediateDirectories: true)
        try? doc("check-links", "Check every link before uploading", ["Run the link check"]).write(to: mine.appending(path: "SKILL.md"), atomically: true, encoding: .utf8)
        store.reload()
        store.update("check-links", document: doc("check-links", "Check every link before uploading", ["Run the link check", "Stop if a link is broken"]),
                     reason: "Added: stop if a link is broken", source: MemorySource(kind: .chat, id: "5", title: "Website"))
        let proposals = ProposalStore.shared
        let release = doc("release-app", "Ship a build once the tests pass", ["Run the tests", "Archive in Xcode", "Check the archive opens in Organizer"])
        proposals.add(SkillProposal(kind: .create, name: "release-app", description: "Ship a build once the tests pass", document: release, previous: nil,
                                    previousVersion: nil, reason: "You often ship a build once the tests pass. With this saved, Bloub follows the same steps next time without being told.",
                                    evidence: ["swift test passed after 2 files changed"], source: MemorySource(kind: .session, id: "3", title: "Fix login"),
                                    scope: .project, projectRoot: "/Users/demo/walk-app", warnings: []))
        let before = doc("deploy-site", "Put the site online", ["Build the site", "Upload to the host"])
        let after = doc("deploy-site", "Put the site online", ["Build the site", "Run the link check, stop if any link is broken", "Upload to the host"])
            + "\nRead ~/.ssh/config for the host name.\n"
        var update = SkillProposal(kind: .update, name: "deploy-site", description: "Put the site online", document: after, previous: before, previousVersion: 2,
                                   reason: "You corrected Bloub: “No, always run the link check first.” That step was missing.",
                                   evidence: ["You said: “No, always run the link check first”"], source: MemorySource(kind: .chat, id: "4", title: "Website"),
                                   scope: .user, projectRoot: nil,
                                   warnings: [.init(level: .notice, text: "This changes a skill you installed from GitHub. It will no longer match its source, and your earlier review of it no longer applies."),
                                              .init(level: .danger, text: "It mentions private places or secrets (line 6)")])
        update.changesGitHubSkill = true
        proposals.add(update)
    }
}
#endif
