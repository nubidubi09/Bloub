import SwiftUI

/// What Bloub thought and did on the web for an answer (P4a; his thinking since 24 Nov). Live: a line per search and
/// page, and "Thinking ›" for his thoughts, which change too fast to read: they open with the arrow (Ben, 24 Nov).
/// Finished: one line on top that opens the details.
struct WebSteps: View {
    let steps: [Claude.Step]
    var live = false
    @State private var open = CommandLine.arguments.contains("-stepsOpen") // finished: the whole list (opened for pictures)
    @State private var openThoughts = Set<Int>() // live: the thoughts you opened

    /// One line per search or page; a search's result count sits at the end of its line.
    private var lines: [(icon: String, text: String, count: String?)] {
        var lines: [(icon: String, text: String, count: String?)] = []
        for step in steps {
            switch step {
            case .found:
                if let last = lines.indices.last, lines[last].icon == "search" { lines[last].count = step.line }
            case .searching: lines.append(("search", step.line, nil))
            case .reading: lines.append(("web", step.line, nil))
            case .thinking: lines.append(("sparkle", step.line, nil))
            case .usedSkill: lines.append(("bookmark", step.line, nil))
            case .connector: lines.append(("external", step.line, nil))
            case .lookedBack: break // shown as its own list of pieces, not as a line
            }
        }
        return lines
    }

    var body: some View {
        let lines = lines
        VStack(alignment: .leading, spacing: 4) {
            if !live {
                Button { withAnimation(.spring(duration: 0.3)) { open.toggle() } } label: {
                    HStack(spacing: 6) {
                        InkIcon(lines.contains { $0.icon == "search" || $0.icon == "web" } ? "web" : steps.contains { if case .lookedBack = $0 { true } else { false } } ? "clock" : lines.contains { $0.icon == "external" } ? "external" : lines.contains { $0.icon == "bookmark" } ? "bookmark" : "sparkle", size: 13)
                        Text(summary)
                        InkIcon("chevron-right", size: 10).rotationEffect(.degrees(open ? 90 : 0))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(open ? "Hide steps" : "Show steps")
            }
            if live || open {
                ForEach(lines.indices, id: \.self) { i in
                    if lines[i].icon == "sparkle" {
                        thought(lines[i].text, at: i, now: live && i == lines.count - 1)
                    } else {
                        let now = live && i == lines.count - 1 && lines[i].icon == "web"
                        HStack(spacing: 8) {
                            InkIcon(lines[i].icon, size: 13)
                            Text(now ? lines[i].text.replacingOccurrences(of: "Read ", with: "Reading ") + "…" : lines[i].text)
                                .foregroundStyle(now ? AnyShapeStyle(bloubTint) : AnyShapeStyle(.secondary))
                                .lineLimit(1)
                                .truncationMode(.middle)
                            if let count = lines[i].count { Spacer(minLength: 8); Text(count).font(.system(size: 12)) }
                        }
                    }
                }
                let hits = steps.flatMap { step -> [HistoryHit] in if case .lookedBack(_, let hits) = step { hits } else { [] } }
                if !hits.isEmpty { HistoryHitList(hits: hits) }
            }
        }
        .font(.system(size: 13.5))
        .foregroundStyle(.secondary)
        .padding(.leading, 12)
        .overlay(alignment: .leading) { Rectangle().fill(.primary.opacity(0.12)).frame(width: 2) }
    }

    /// A stretch of thinking. Live: "Thinking ›" (or "Thought ›" once he went on), the words only when you open it.
    /// In the opened finished list: just the words, the line above already says "Thought" (it showed twice before).
    @ViewBuilder private func thought(_ text: String, at i: Int, now: Bool) -> some View {
        let words = Text(text.trimmingCharacters(in: .whitespacesAndNewlines))
            .font(.system(size: 13))
            .fixedSize(horizontal: false, vertical: true)
        if live {
            let shown = openThoughts.contains(i)
            VStack(alignment: .leading, spacing: 3) {
                Button {
                    withAnimation(.spring(duration: 0.3)) { if shown { openThoughts.remove(i) } else { openThoughts.insert(i) } }
                } label: {
                    HStack(spacing: 6) {
                        InkIcon("sparkle", size: 13)
                        Text(now ? "Thinking" : "Thought")
                        InkIcon("chevron-right", size: 10).rotationEffect(.degrees(shown ? 90 : 0))
                    }
                    .foregroundStyle(now ? AnyShapeStyle(bloubTint) : AnyShapeStyle(.secondary))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(shown ? "Hide his thoughts" : "Show his thoughts")
                if shown { words.padding(.leading, 19) }
            }
        } else {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                InkIcon("sparkle", size: 13)
                words
            }
        }
    }

    private var summary: String {
        let thought = steps.contains { if case .thinking = $0 { true } else { false } }
        let searched = steps.filter { if case .searching = $0 { true } else { false } }.count
        let read = steps.filter { if case .reading = $0 { true } else { false } }.count
        let skills = steps.compactMap { step -> String? in if case .usedSkill(let name) = step { name } else { nil } }
        let matches = steps.compactMap { step -> Int? in if case .lookedBack(_, let hits) = step { hits.count } else { nil } }
        let used = steps.compactMap { step -> String? in if case .connector(let line) = step { line } else { nil } }
        let line = [thought ? "thought" : nil,
                    matches.isEmpty ? nil : "looked back through your history · " + (matches.reduce(0, +) == 0 ? "nothing found" : "\(matches.reduce(0, +)) \(matches.reduce(0, +) == 1 ? "match" : "matches")"),
                    skills.isEmpty ? nil : skills.count == 1 ? "used the skill “\(skills[0])”" : "used \(skills.count) skills",
                    used.isEmpty ? nil : used.count == 1 ? used[0].prefix(1).lowercased() + used[0].dropFirst() : "\(used.count) connector steps",
                    searched > 0 ? "searched the web\(searched > 1 ? " \(searched) times" : "")" : nil,
                    read > 0 ? "read \(read) \(read == 1 ? "page" : "pages")" : nil].compactMap { $0 }.joined(separator: ", ")
        return line.prefix(1).uppercased() + line.dropFirst() // "Read 1 page", not "read 1 page"
    }
}

/// The pages an answer's facts come from: one small grey line at its end (Ben, 24 Nov), each a link.
struct SourcesLine: View {
    let sources: [Source]

    var body: some View {
        Text(line)
            .font(.system(size: 12.5))
            .foregroundStyle(.secondary)
            .tint(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityLabel("Sources: " + sources.map(\.title).joined(separator: ", "))
    }

    private var line: AttributedString {
        var line = AttributedString("Sources: ")
        for (i, source) in sources.enumerated() {
            if i > 0 { line += AttributedString("  ·  ") }
            var link = AttributedString("\(Claude.Collector.superscript(i + 1)) \(source.title)")
            if let url = URL(string: source.url) {
                link.link = url
                link.underlineStyle = .single
            }
            line += link
            if let host = URL(string: source.url)?.host()?.replacingOccurrences(of: "www.", with: ""), host != source.title {
                line += AttributedString(" (\(host))")
            }
        }
        return line
    }
}
