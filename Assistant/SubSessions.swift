import SwiftUI

/// What a sub-session starts with: a name, the brief it will know, and its folder. The same on Bloub's card and in your
/// own "New sub-session" box (mockup approved 26 Nov).
struct SubSessionForm: View {
    @Binding var draft: CodeTask.SubProposal
    let firstFolder: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            label("Name")
            GlassField(title: "Short name", text: $draft.name)
            label("Brief · it knows only this")
            TextField("What should it do?", text: $draft.brief, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 14))
                .lineLimit(3...10)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .solidField()
                .accessibilityLabel("Brief")
            label("Folder")
            HStack(spacing: 8) {
                InkIcon("folder", size: 14)
                Text(URL(fileURLWithPath: draft.folder).lastPathComponent).font(.system(size: 14)).lineLimit(1).help(draft.folder)
                Spacer(minLength: 8)
                Button("Change…") { if let url = CodeSessions.pickFolder() { draft.folder = url.path } }
                    .buttonStyle(PillButtonStyle())
                    .accessibilityLabel("Change folder")
            }
            if URL(fileURLWithPath: draft.folder).standardizedFileURL.path == URL(fileURLWithPath: firstFolder).standardizedFileURL.path {
                Text("Same folder as this session: if both write at once, one can overwrite the other.")
                    .font(.system(size: 12.5)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func label(_ text: String) -> some View {
        Text(text).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.secondary).padding(.top, 4)
    }
}

/// Bloub's proposal in the session: yours to edit, then Start or Don't.
struct SubProposalCard: View {
    let proposal: CodeTask.SubProposal
    let firstFolder: String
    let edit: (CodeTask.SubProposal) -> Void
    let start: () -> Void
    let decline: () -> Void
    let open: (() -> Void)? // the session it became, if it is still there

    var body: some View {
        switch proposal.state {
        case .waiting:
            VStack(alignment: .leading, spacing: 10) {
                Label("Start a sub-session?", ink: "sparkle", size: 15).font(.system(size: 16, weight: .semibold))
                SubSessionForm(draft: Binding(get: { proposal }, set: edit), firstFolder: firstFolder)
                HStack(spacing: 8) {
                    Text("Starts with this session's model and approval mode")
                        .font(.system(size: 12.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    Button("Don't", action: decline).buttonStyle(SolidButtonStyle()).fixedSize()
                    Button("Start", action: start).buttonStyle(SolidButtonStyle(prominent: true)).fixedSize()
                        .disabled(proposal.brief.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .solidCard()
        case .started, .declined:
            HStack(spacing: 8) {
                InkIcon(proposal.state == .started ? "check" : "close", size: 13)
                Text(proposal.state == .started ? "Sub-session started: \(proposal.name)" : "Sub-session not started: \(proposal.name)")
                    .lineLimit(1)
                if let open { Button("Open", action: open).buttonStyle(PillButtonStyle()) }
            }
            .font(.system(size: 13.5))
            .foregroundStyle(.secondary)
        }
    }
}

/// A sub-session's report in the session that started it.
struct SubReportCard: View {
    let report: CodeTask.SubReport
    let open: (() -> Void)?

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            InkIcon(report.ok ? "check" : "warning", size: 14)
                .foregroundStyle(report.ok ? Color.green : Color.orange).padding(.top, 3)
            VStack(alignment: .leading, spacing: 3) {
                Text("\u{201C}\(report.name)\u{201D} reported").font(.system(size: 14.5, weight: .semibold))
                Text(report.text).font(.system(size: 13.5)).foregroundStyle(.secondary).lineLimit(4)
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                if !report.read { Text("Bloub reads this with your next message.").font(.system(size: 12.5)).foregroundStyle(.tertiary) }
            }
            Spacer(minLength: 8)
            if let open { Button("Open", action: open).buttonStyle(PillButtonStyle()).accessibilityLabel("Open \(report.name)") }
        }
        .solidCard(padding: 14)
    }
}
