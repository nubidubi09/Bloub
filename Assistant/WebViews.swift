import SwiftUI

/// What Bloub did on the web for an answer (P4a): live while he searches, folded to one line once he answered.
struct WebSteps: View {
    let steps: [Claude.Step]
    var live = false
    @State private var open = false

    /// One line per search or page; a search's result count sits at the end of its line.
    private var lines: [(icon: String, text: String, count: String?)] {
        var lines: [(icon: String, text: String, count: String?)] = []
        for step in steps {
            switch step {
            case .found:
                if let last = lines.indices.last, lines[last].icon == "search" { lines[last].count = step.line }
            case .searching: lines.append(("search", step.line, nil))
            case .reading: lines.append(("web", step.line, nil))
            }
        }
        return lines
    }

    var body: some View {
        let lines = lines
        VStack(alignment: .leading, spacing: 4) {
            if live || open {
                ForEach(lines.indices, id: \.self) { i in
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
            if !live {
                Button { withAnimation(.spring(duration: 0.3)) { open.toggle() } } label: {
                    HStack(spacing: 6) {
                        InkIcon("web", size: 13)
                        Text(summary)
                        InkIcon("chevron-right", size: 10).rotationEffect(.degrees(open ? 90 : 0))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(open ? "Hide web steps" : "Show web steps")
            }
        }
        .font(.system(size: 13.5))
        .foregroundStyle(.secondary)
        .padding(.leading, 12)
        .overlay(alignment: .leading) { Rectangle().fill(.primary.opacity(0.12)).frame(width: 2) }
    }

    private var summary: String {
        let searched = steps.filter { if case .searching = $0 { true } else { false } }.count
        let read = steps.filter { if case .reading = $0 { true } else { false } }.count
        return [searched > 0 ? "Searched the web\(searched > 1 ? " \(searched) times" : "")" : nil,
                read > 0 ? "read \(read) \(read == 1 ? "page" : "pages")" : nil].compactMap { $0 }.joined(separator: ", ")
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
