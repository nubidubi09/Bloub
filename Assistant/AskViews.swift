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
            (Text(review.name).fontWeight(.semibold) + Text(review.description.isEmpty ? " has no description." : " says: \(review.description)"))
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
                Text("\(review.source) · \(review.commit)").font(.system(size: 13, design: .monospaced)).foregroundStyle(.secondary).lineLimit(1)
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

/// Settings → Skills: what is installed for every chat, where it came from, and how to remove it. A skill stays exactly
/// as you reviewed it: nothing updates it by itself.
struct SkillsPage: View {
    private let store = SkillStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(store.skills) { skill in
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(skill.name).font(.system(size: 15, weight: .semibold))
                        if !skill.description.isEmpty { Text(skill.description).font(.system(size: 14)).foregroundStyle(.secondary) }
                        Text(store.source(of: skill.name).map { "From \($0.link) · \($0.commit) · installed \($0.date.formatted(.dateTime.day().month(.abbreviated)))" }
                             ?? "Made on this Mac")
                            .font(.system(size: 12.5)).foregroundStyle(.tertiary)
                    }
                    Spacer(minLength: 8)
                    Button("Remove") { store.remove(skill.name) }.buttonStyle(SolidButtonStyle()).help("Delete this skill from this Mac")
                }
                .padding(12)
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.primary.opacity(0.1)))
            }
            if store.skills.isEmpty { Text("No skills yet.").foregroundStyle(.secondary) }
            Button { SlashActions.shared.addSkill() } label: { Label("Add a skill from GitHub…", ink: "plus", size: 16) }
                .buttonStyle(.plain).padding(.top, 4)
            Button { NSWorkspace.shared.open(store.folder) } label: { Label("Show the skills folder in Finder", ink: "folder", size: 16) }
                .buttonStyle(.plain)
            Text("Skills are instructions Bloub follows. Only text is kept, and nothing in a skill can run by itself.")
                .font(.system(size: 14)).foregroundStyle(.secondary)
        }
        .font(.system(size: 15))
    }
}
