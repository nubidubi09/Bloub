import SwiftUI

/// Bloub's question with quick answers, under his message and outside it (Ben, 24 Nov): only a light outline, no fill,
/// and a small icon on the question. "Other…" lets you type your own answer. Once answered it folds to one quiet line.
struct QuestionBox: View {
    let text: String
    var options: [String] = []
    var answer: String? = nil
    var allowOther = true
    let pick: (String) -> Void
    @State private var typing = false
    @State private var own = ""
    @FocusState private var focused: Bool

    var body: some View {
        if let answer {
            HStack(spacing: 8) {
                InkIcon("check", size: 14).foregroundStyle(.secondary)
                Text(text).foregroundStyle(.secondary).lineLimit(2)
                Text("· \(answer)").fontWeight(.medium)
            }
            .font(.system(size: 14))
            .accessibilityElement(children: .combine)
        } else {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline, spacing: 9) {
                    InkIcon("help", size: 16).foregroundStyle(.secondary)
                    Text(text).font(.system(size: 16)).fixedSize(horizontal: false, vertical: true)
                }
                FlowRow(spacing: 8) {
                    ForEach(Array(options.enumerated()), id: \.offset) { index, option in
                        Button(option) { pick(option) }.buttonStyle(SolidButtonStyle(prominent: index == 0))
                    }
                    if allowOther && !typing { Button("Other…") { typing = true; focused = true }.buttonStyle(SolidButtonStyle()) }
                }
                if typing {
                    HStack(spacing: 8) {
                        TextField("Your answer", text: $own)
                            .textFieldStyle(.plain).font(.system(size: 15))
                            .focused($focused)
                            .padding(.horizontal, 12).frame(height: 34).solidField()
                            .onSubmit { pick(own) }
                        Button("Send") { pick(own) }.buttonStyle(SolidButtonStyle(prominent: true)).disabled(own.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
            }
            .padding(14)
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.primary.opacity(0.12))) // outline only
            .accessibilityElement(children: .contain)
        }
    }
}

/// Buttons that wrap onto the next line when they don't fit.
struct FlowRow: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(proposal.width ?? .infinity, subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (index, frame) in arrange(bounds.width, subviews).frames.enumerated() {
            subviews[index].place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: .unspecified)
        }
    }

    private func arrange(_ width: CGFloat, _ subviews: Subviews) -> (size: CGSize, frames: [CGRect]) {
        var frames: [CGRect] = [], x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width { x = 0; y += row + spacing; row = 0 }
            frames.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            x += size.width + spacing
            row = max(row, size.height)
            widest = max(widest, x - spacing)
        }
        return (CGSize(width: widest, height: y + row), frames)
    }
}

/// A skill Bloub found on GitHub: what it says it is, what the app found in it, "View full text" (a pop-up), and the
/// question. The words are the app's own: Claude never saw the skill's instructions.
struct SkillReviewView: View {
    let review: SkillReview
    let resolve: (ChatStore.SkillChoice) -> Void
    @State private var showText = false
    @State private var anyway = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Group {
                if review.byBloub == true {
                    Text("I wrote ") + Text(review.name).fontWeight(.semibold) + Text(review.description.isEmpty ? "." : ": \(review.description)")
                } else {
                    Text(review.name).fontWeight(.semibold) + Text(review.description.isEmpty ? " has no description." : " says: \(review.description)")
                }
            }
                .font(.system(size: 17))
                .fixedSize(horizontal: false, vertical: true)
            if review.flagged {
                Text("I found \(review.findings.count == 1 ? "something" : "things") I don't like:").font(.system(size: 17))
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(SkillScan.words(review.findings), id: \.self) { line in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Circle().fill(Color(red: 0.92, green: 0.27, blue: 0.27)).frame(width: 5, height: 5).offset(y: -2)
                            Text(line).font(.system(size: 16))
                        }
                    }
                }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    InkIcon("check", size: 15).foregroundStyle(.green)
                    Text("I looked through it: nothing suspicious. No commands, no private places, no web addresses.").font(.system(size: 16))
                }
            }
            Button { showText = true } label: {
                Text("View full text").underline().foregroundStyle(bloubTint)
            }
            .buttonStyle(.plain)
            .font(.system(size: 15))
            .sheet(isPresented: $showText) { SkillTextSheet(review: review) { showText = false } }
            switch review.state {
            case .waiting: question
            case .installedEverywhere: done("Installed \(review.name) for all your chats and sessions")
            case .installedHere: done("Installed \(review.name) for this one only")
            case .declined: done("Didn't install \(review.name)")
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var question: some View {
        if review.flagged && !anyway {
            QuestionBox(text: "Install it anyway?", options: ["Don't install", "Install anyway…"], allowOther: false) {
                if $0 == "Install anyway…" { withAnimation(.spring(duration: 0.3)) { anyway = true } } else { resolve(.decline) }
            }
        } else if review.replaces == true {
            QuestionBox(text: "You already have /\(review.name). Replace it? The old version is kept in Settings \u{2192} Skills.",
                        options: ["Replace it", "Don't replace"], allowOther: false) { resolve($0 == "Replace it" ? .everywhere : .decline) }
        } else {
            QuestionBox(text: "Want me to install it for all your chats and sessions, or only for this one?",
                        options: ["Everywhere", "Only this session", "Don't install"], allowOther: false) {
                switch $0 {
                case "Everywhere": resolve(.everywhere)
                case "Only this session": resolve(.here)
                default: resolve(.decline)
                }
            }
        }
    }

    private func done(_ words: String) -> some View {
        HStack(spacing: 8) {
            InkIcon(review.state == .declined ? "close" : "check", size: 14).foregroundStyle(.secondary)
            Text(words).foregroundStyle(.secondary)
        }
        .font(.system(size: 14))
    }
}

/// The skill's whole text in a pop-up, the lines the app marked in red.
struct SkillTextSheet: View {
    let review: SkillReview
    let close: () -> Void

    var body: some View {
        let marked = Dictionary(grouping: review.findings, by: \.line)
        let lines = review.text.components(separatedBy: "\n")
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(review.name).font(.system(size: 18, weight: .semibold))
                Text([review.source, review.commit].filter { !$0.isEmpty }.joined(separator: " · ")).font(.system(size: 13, design: .monospaced)).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                Button(action: close) { InkIcon("close", size: 14).frame(width: 26, height: 26).contentShape(Rectangle()) }
                    .buttonStyle(.plain).foregroundStyle(.secondary).keyboardShortcut(.cancelAction).accessibilityLabel("Close")
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                        let flags = marked[index + 1]
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text("\(index + 1)").frame(width: 28, alignment: .trailing).foregroundStyle(.tertiary)
                            Text(line.isEmpty ? " " : line).frame(maxWidth: .infinity, alignment: .leading)
                            if let flags { Text(flags.map(label).joined(separator: " · ")).font(.system(size: 11.5)).foregroundStyle(.red) }
                        }
                        .font(.system(size: 12.5, design: .monospaced))
                        .padding(.horizontal, 10).padding(.vertical, 1)
                        .background(flags == nil ? Color.clear : Color.red.opacity(0.12))
                        .overlay(alignment: .leading) { if flags != nil { Rectangle().fill(.red).frame(width: 3) } }
                    }
                }
                .padding(.vertical, 8)
                .textSelection(.enabled)
            }
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.primary.opacity(0.12)))
            Text(review.notKept.isEmpty ? "Only the text is kept; nothing in it can run by itself."
                 : "Not kept, never run: \(review.notKept.prefix(6).joined(separator: ", ")). Only the text is kept; nothing in it can run by itself.")
                .font(.system(size: 12.5)).foregroundStyle(.secondary)
        }
        .padding(20)
        .frame(width: 640, height: 480)
    }

    private func label(_ finding: Finding) -> String {
        switch finding.kind {
        case .command: "runs a command"
        case .path: "private place"
        case .web: "web address"
        case .hide: "hides or overrides"
        }
    }
}

/// Settings → Skills (H3 + H4, Ben 25 Nov): the switch for suggestions, the suggestions still waiting for your answer,
/// every skill with its version and who made it, and each skill's history with "Roll back". Rolling back writes the old
/// text as a new version, so nothing is ever lost. Nothing changes a skill without your yes.
struct SkillsPage: View {
    @Bindable var settings = SettingsStore.shared
    private let store = SkillStore.shared
    private let proposals = ProposalStore.shared
    @State private var reviewing: UUID? = CommandLine.arguments.contains("-suggestionOpen") && !CommandLine.arguments.contains("-historyOnly") ? ProposalStore.shared.pending.first?.id : nil
    // (-suggestionOpen opens the first suggestion and a history, for pictures)
    @State private var historyOf: String? = CommandLine.arguments.contains("-suggestionOpen") ? SkillStore.shared.folder.lastPathComponent + "/run-tests" : nil // "<folder>/<skill>": one history open at a time
    @State private var viewing: Viewing?

    private struct Viewing: Identifiable { let id = UUID(); let name: String; let text: String }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle(isOn: $settings.learns) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Let Bloub suggest skills").font(.system(size: 15, weight: .semibold))
                    Text("After work that passed a test or build, and when you correct him. He never saves one without your yes. A small helper (Haiku) reads the record and costs a tiny amount each time.")
                        .font(.system(size: 13.5)).foregroundStyle(.secondary)
                }
            }
            .toggleStyle(.switch)
            .padding(12)
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.primary.opacity(0.1)))
            if !proposals.pending.isEmpty {
                label("Waiting for your answer · \(proposals.pending.count)")
                ForEach(proposals.pending) { waiting($0) }
            }
            label("Your skills")
            ForEach(store.skills) { skillRow($0, in: store) }
            if store.skills.isEmpty { Text("No skills yet.").foregroundStyle(.secondary) }
            ForEach(SkillStore.projectsWithSkills(), id: \.folder) { project in
                label("Only in the project “\(project.projectName)”")
                ForEach(project.skills) { skillRow($0, in: project) }
            }
            Button { SlashActions.shared.addSkill() } label: { Label("Add a skill from GitHub…", ink: "plus", size: 16) }
                .buttonStyle(.plain).padding(.top, 4)
            Button { NSWorkspace.shared.open(store.folder) } label: { Label("Show the skills folder in Finder", ink: "folder", size: 16) }
                .buttonStyle(.plain)
            Text("Skills are instructions Bloub follows. Only text is kept, and nothing in a skill can run by itself.")
                .font(.system(size: 14)).foregroundStyle(.secondary)
        }
        .font(.system(size: 15))
        .sheet(item: $viewing) { item in SkillTextPopup(name: item.name, text: item.text) { viewing = nil } }
    }

    private func label(_ words: String) -> some View {
        Text(words.uppercased()).font(.system(size: 12.5)).foregroundStyle(.tertiary).padding(.top, 8).padding(.leading, 4)
    }

    private func waiting(_ p: SkillProposal) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Circle().fill(bloubTint).frame(width: 7, height: 7)
                VStack(alignment: .leading, spacing: 2) {
                    Text(p.name).font(.system(size: 15, weight: .semibold))
                    Text((p.kind == .create ? "New skill" : "Update \(p.previousVersion ?? 1) → \(p.newVersion)")
                         + " · from \(p.source.kind == .chat ? "chat" : "session") “\(p.source.title)”, \(p.date.formatted(.relative(presentation: .named)))")
                        .font(.system(size: 13.5)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Button(reviewing == p.id ? "Close" : "Review") { withAnimation(.spring(duration: 0.3)) { reviewing = reviewing == p.id ? nil : p.id } }
                    .buttonStyle(SolidButtonStyle())
            }
            if reviewing == p.id { SkillSuggestionView(id: p.id, alwaysOpen: true) }
        }
        .padding(12)
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.primary.opacity(0.1)))
    }

    private func skillRow(_ skill: Skill, in store: SkillStore) -> some View {
        let key = store.folder.lastPathComponent + "/" + skill.name
        let revisions = store.revisions(of: skill.name)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(skill.name).font(.system(size: 15, weight: .semibold))
                    if !skill.description.isEmpty { Text(skill.description).font(.system(size: 14)).foregroundStyle(.secondary).lineLimit(3).help(skill.description) }
                    meta(skill, in: store)
                }
                Spacer(minLength: 8)
                if !revisions.isEmpty {
                    Button { withAnimation(.spring(duration: 0.3)) { historyOf = historyOf == key ? nil : key } } label: {
                        HStack(spacing: 6) { Text("History"); InkIcon("chevron-down", size: 11).rotationEffect(.degrees(historyOf == key ? 180 : 0)) }
                    }
                    .buttonStyle(SolidButtonStyle())
                }
                Button("Remove") { store.remove(skill.name) }.buttonStyle(SolidButtonStyle()).help("Delete this skill from this Mac")
            }
            if historyOf == key { history(revisions, of: skill, in: store) }
        }
        .padding(12)
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.primary.opacity(0.1)))
    }

    private func meta(_ skill: Skill, in store: SkillStore) -> some View {
        let version = " · version \(skill.version)"
        let changed = store.revisions(of: skill.name).contains { $0.actor == .learned } ? " · changed by Bloub" : "" // you made it (or GitHub did), he changed it with your yes
        let line: Text
        if store.wasLearned(skill.name) { line = Text("Learned").foregroundStyle(bloubTint) + Text(version) }
        else if let source = store.source(of: skill.name) {
            line = Text("From \(source.link) · \(source.commit) · installed \(source.date.formatted(.dateTime.day().month(.abbreviated)))\(changed)\(version)")
        } else { line = Text("Made on this Mac\(changed)\(version)") }
        return line.font(.system(size: 12.5)).foregroundStyle(.secondary)
    }

    /// Newest first: each version with why it came to be and what taught it.
    private func history(_ revisions: [SkillRevision], of skill: Skill, in store: SkillStore) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(revisions.reversed()) { revision in
                let current = revision.version == skill.version
                HStack(spacing: 12) {
                    Circle().fill(current ? AnyShapeStyle(bloubTint) : AnyShapeStyle(.background)).frame(width: 9, height: 9)
                        .overlay(Circle().strokeBorder(current ? bloubTint : Color.secondary, lineWidth: 2))
                    Text("v\(revision.version)").fontWeight(.semibold).frame(width: 30, alignment: .leading)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(revision.reason).font(.system(size: 14))
                        Text(source(of: revision) + (current ? " · current" : "")).font(.system(size: 12.5)).foregroundStyle(.tertiary)
                    }
                    Spacer(minLength: 8)
                    Text(revision.date.formatted(.dateTime.day().month(.abbreviated))).font(.system(size: 12.5)).foregroundStyle(.tertiary)
                    if !current {
                        Button("View") { viewing = store.text(of: skill.name, version: revision.version).map { Viewing(name: "\(skill.name) · version \(revision.version)", text: $0) } }
                            .buttonStyle(SolidButtonStyle())
                        Button("Roll back") { store.rollback(skill.name, to: revision.version) }.buttonStyle(SolidButtonStyle())
                            .help("Writes version \(revision.version) as a new version. Nothing is lost.")
                    }
                }
                .padding(.vertical, 7)
            }
        }
        .padding(.leading, 12)
        .background(alignment: .leading) { Rectangle().fill(.primary.opacity(0.12)).frame(width: 2).padding(.leading, 16) }
    }

    private func source(of revision: SkillRevision) -> String {
        switch revision.actor {
        case .original: "Before Bloub's first change"
        case .rollback: "You went back to an older version"
        case .learned: revision.source.map { "Learned from \($0.kind == .chat ? "chat" : "session") “\($0.title)”" } ?? "Learned"
        }
    }
}
